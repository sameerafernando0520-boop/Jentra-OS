import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'enrollment_api.dart';
import 'enrollment_device.dart';

enum EnrollmentStage {
  /// Reading the stored request or talking to the server.
  working,

  /// Shared department login (the enrollment key).
  login,

  /// Name, photo and optional numbers, under the purpose notice.
  form,

  /// The phone's own request: pending, returned, rejected or approved.
  status,

  /// The app's existing workspace is open on the enrolled session.
  signedIn,
}

/// Drives one phone through the Phase 4 flow: shared login → submission →
/// own status → signed-challenge sign-in. The [establish] callback hands the
/// short session to the app's existing Supabase client; [signOut] ends it.
class EnrollmentController extends ChangeNotifier {
  EnrollmentController({
    required this.app,
    required this.api,
    required this.device,
    required this.store,
    required this.establish,
    required this.signOut,
    this.retryDelays = const [Duration(seconds: 2), Duration(seconds: 5)],
    String Function()? newId,
  }) : _newId = newId ?? (() => const Uuid().v4());

  final EnrollmentApp app;
  final EnrollmentApi api;
  final EnrollmentDevice device;
  final EnrollmentRecordStore store;
  final Future<void> Function(EnrollmentSession session) establish;
  final Future<void> Function() signOut;

  /// Waits between automatic resends of an interrupted submission.
  final List<Duration> retryDelays;
  final String Function() _newId;

  EnrollmentStage stage = EnrollmentStage.working;
  bool busy = false;
  EnrollmentFailure? failure;

  /// Set after the server reported this phone revoked; shown on the login.
  bool revoked = false;
  EnrollmentTicket? ticket;
  EnrollmentStatus? status;
  Uint8List? photo;
  String? draftName;
  EnrollmentRecord _record = const EnrollmentRecord();
  bool _disposed = false;

  bool get hasUnsentSubmission => _record.pendingSubmissionId != null;

  void _emit() {
    if (!_disposed) notifyListeners();
  }

  Future<T?> _guard<T>(Future<T> Function() action) async {
    if (busy) return null;
    busy = true;
    failure = null;
    _emit();
    try {
      return await action();
    } on EnrollmentFailure catch (e) {
      failure = e;
    } on DeviceKeyFailure catch (e) {
      failure = EnrollmentFailure(e.code);
    } on Object {
      failure = const EnrollmentFailure('ENROLLMENT_UNAVAILABLE');
    } finally {
      busy = false;
      _emit();
    }
    return null;
  }

  /// On launch: read the stored request and check it with the server (a
  /// revoked phone is signed out here). [sessionActive] means the app already
  /// holds a session; otherwise an approved phone signs in when [autoSignIn].
  Future<void> start({
    bool sessionActive = false,
    bool autoSignIn = true,
  }) async {
    if (busy || _disposed) return;
    final stored = await _guard(store.read);
    if (stored == null || _disposed) return;
    _record = stored;
    if (!_record.hasRequest) {
      stage = EnrollmentStage.login;
      _emit();
      return;
    }
    await refresh();
    if (failure != null ||
        status?.status != 'approved' ||
        !status!.signInReady) {
      return;
    }
    if (sessionActive) {
      stage = EnrollmentStage.signedIn;
      _emit();
    } else if (autoSignIn) {
      await signIn();
    }
  }

  Future<void> verify(String username, String password) => _guard(() async {
    final next = await api.verify(app, username.trim(), password);
    // Never carry identity data across a department login boundary.
    draftName = null;
    photo = null;
    ticket = next;
    revoked = false;
    stage = EnrollmentStage.form;
  });

  Future<void> choosePhoto() => _guard(() async {
    final chosen = await device.choosePhoto();
    if (chosen != null) photo = chosen;
  });

  bool _ticketValid() =>
      ticket != null &&
      ticket!.expiresAt.isAfter(
        DateTime.now().toUtc().add(const Duration(seconds: 30)),
      );

  /// Sends the request. The id is stored before sending, so if the answer is
  /// lost the next attempt (now or after a restart) updates the same request.
  Future<void> submit({
    required String displayName,
    required String branchId,
    String? employeeNumber,
    String? mobileNumber,
  }) => _guard(() async {
    draftName = displayName.trim();
    if (!_ticketValid()) {
      ticket = null;
      stage = EnrollmentStage.login;
      throw const EnrollmentFailure('ENROLLMENT_TICKET_INVALID');
    }
    final image = photo;
    if (image == null) {
      throw const EnrollmentFailure('ENROLLMENT_PHOTO_REQUIRED');
    }
    final submissionId = _record.pendingSubmissionId ?? _newId();
    if (_record.pendingSubmissionId == null) {
      _record = _record.copyWith(pendingSubmissionId: submissionId);
      await store.write(_record);
    }
    final key = await device.publicKey();
    final digest = await Sha256().hash(image);
    final photoHash = digest.bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final current = ticket!;
    final signature = await device.sign(
      'jentra-enrollment:submit:$submissionId:${current.ticket}:$photoHash',
    );
    final submission = EnrollmentSubmission(
      app: app,
      ticket: current.ticket,
      clientSubmissionId: submissionId,
      branchId: branchId,
      displayName: draftName!,
      employeeNumber: _blank(employeeNumber),
      mobileNumber: _blank(mobileNumber),
      devicePublicKey: key,
      deviceInfo: await device.info().catchError(
        (Object _) => <String, String>{},
      ),
      photoBase64: base64Encode(image),
      signature: signature,
    );
    EnrollmentSubmitResult result;
    for (var attempt = 0; ; attempt++) {
      try {
        result = await api.submit(submission);
        break;
      } on EnrollmentFailure catch (e) {
        if (e.code == 'ENROLLMENT_TICKET_INVALID') {
          ticket = null;
          stage = EnrollmentStage.login;
          rethrow;
        }
        if (!e.retryable || attempt >= retryDelays.length) rethrow;
        await Future<void>.delayed(retryDelays[attempt]);
      }
    }
    // The server rotates the secret on every submission; keep only the newest.
    _record = EnrollmentRecord(
      requestId: result.requestId,
      requestSecret: result.requestSecret,
    );
    await store.write(_record);
    photo = null;
    draftName = null;
    status = EnrollmentStatus(
      requestId: result.requestId,
      status: result.status,
      displayName: submission.displayName,
    );
    stage = EnrollmentStage.status;
    try {
      status = await api.status(result.requestId, result.requestSecret);
    } on EnrollmentFailure {
      /* The submission is stored; the status screen can refresh. */
    }
  });

  static String? _blank(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim();

  /// Reads this phone's own request with its secret.
  Future<void> refresh() async {
    await _guard(() async {
      try {
        status = await api.status(_record.requestId!, _record.requestSecret!);
      } on EnrollmentFailure catch (e) {
        if (e.code != 'ENROLLMENT_REQUEST_NOT_FOUND') rethrow;
        // An unanswered resubmission rotated the secret: send it again under
        // the same id after a fresh department login.
        _record = EnrollmentRecord(
          pendingSubmissionId: _record.pendingSubmissionId,
        );
        if (_record.pendingSubmissionId == null) {
          await store.clear();
        } else {
          await store.write(_record);
        }
        status = null;
        stage = EnrollmentStage.login;
        rethrow;
      }
      stage = EnrollmentStage.status;
    });
    if (status?.status == 'revoked') await _revoke();
  }

  /// After "returned": correct the details and send them on the same request.
  void resubmit() {
    failure = null;
    draftName = status?.displayName;
    stage = _ticketValid() ? EnrollmentStage.form : EnrollmentStage.login;
    _emit();
  }

  /// After "rejected": the old request is closed; begin a new one.
  Future<void> startOver() async {
    await store.clear();
    draftName = null;
    _record = const EnrollmentRecord();
    status = null;
    photo = null;
    failure = null;
    stage = _ticketValid() ? EnrollmentStage.form : EnrollmentStage.login;
    _emit();
  }

  /// Signed challenge → short session on the app's existing client.
  Future<void> signIn() async {
    if (stage != EnrollmentStage.status || !_record.hasRequest) return;
    if (status?.status != 'approved' || status?.signInReady != true) {
      await refresh();
      return;
    }
    var unavailable = false;
    await _guard(() async {
      try {
        final challenge = await api.challenge(
          _record.requestId!,
          _record.requestSecret!,
        );
        final signature = await device.sign(
          'jentra-enrollment:sign-in:${challenge.challengeId}:${challenge.nonce}',
        );
        final session = await api.signIn(challenge.challengeId, signature);
        if (_disposed) return;
        await establish(session);
        stage = EnrollmentStage.signedIn;
      } on EnrollmentFailure catch (e) {
        unavailable =
            e.code == 'ENROLLMENT_SIGN_IN_UNAVAILABLE' ||
            e.code == 'ENROLLMENT_REQUEST_NOT_FOUND';
        rethrow;
      }
    });
    // The request may have been revoked or the person may have left.
    if (unavailable) {
      final reason = failure;
      await refresh();
      if (stage != EnrollmentStage.login) failure ??= reason;
    }
  }

  /// The app's session ended (sign-out, expiry or revocation): check the
  /// request again so a revoked phone goes back to enrollment. An approved
  /// phone waits on its status screen until the person opens the app again.
  Future<void> sessionEnded() async {
    if (busy || stage != EnrollmentStage.signedIn) return;
    stage = EnrollmentStage.working;
    _emit();
    await start(autoSignIn: false);
  }

  Future<void> _revoke() async {
    try {
      await signOut();
    } on Object {
      /* Local session removal is best effort; the server already ended it. */
    }
    try {
      await device.deleteKey();
    } on Object {
      /* A new key is created for the next request either way. */
    }
    await store.clear();
    _record = const EnrollmentRecord();
    status = null;
    ticket = null;
    draftName = null;
    photo = null;
    revoked = true;
    stage = EnrollmentStage.login;
    _emit();
  }

  @override
  void dispose() {
    _disposed = true;
    ticket = null;
    photo = null;
    draftName = null;
    status = null;
    super.dispose();
  }
}
