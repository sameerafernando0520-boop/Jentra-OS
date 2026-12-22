import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jentra_platform/mobile_enrollment.dart';

// Phase 4 phone enrollment against fakes only: no hosted project is called.

final _photo = Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0, 1, 2, 3]);
const _requestId = '11111111-1111-4111-8111-111111111111';
const _branchId = '22222222-2222-4222-8222-222222222222';

EnrollmentTicket _ticket({DateTime? expiresAt}) => EnrollmentTicket(
  ticket: 't' * 43,
  organization: 'Lanka Traders',
  expiresAt:
      expiresAt ?? DateTime.now().toUtc().add(const Duration(minutes: 30)),
  branches: const [
    EnrollmentBranch(
      id: _branchId,
      name: 'Kandy',
      companyName: 'Lanka Traders',
    ),
  ],
  purposeNotice: 'Purpose notice. Personal Data Protection Act No. 9 of 2022.',
);

EnrollmentStatus _status(String status, {String? note, bool ready = false}) =>
    EnrollmentStatus(
      requestId: _requestId,
      status: status,
      displayName: 'Nimal',
      branchName: 'Kandy',
      note: note,
      signInReady: ready,
    );

class FakeApi implements EnrollmentApi {
  final verifyCalls = <String>[];
  final submissions = <EnrollmentSubmission>[];
  final statusSecrets = <String>[];
  Object? verifyError;

  /// Failures thrown by the next submit calls, in order.
  final submitErrors = <EnrollmentFailure>[];
  int secrets = 0;
  EnrollmentStatus current = _status('pending');
  Object? challengeError;
  String? signedChallenge;

  @override
  Future<EnrollmentTicket> verify(EnrollmentApp app, String u, String p) async {
    verifyCalls.add('${app.wire}:$u');
    if (verifyError != null) throw verifyError!;
    return _ticket();
  }

  @override
  Future<EnrollmentSubmitResult> submit(EnrollmentSubmission s) async {
    submissions.add(s);
    if (submitErrors.isNotEmpty) throw submitErrors.removeAt(0);
    return EnrollmentSubmitResult(
      requestId: _requestId,
      requestSecret: 'secret-${++secrets}',
      status: 'pending',
      replay: submissions.length > 1,
    );
  }

  @override
  Future<EnrollmentStatus> status(String requestId, String secret) async {
    statusSecrets.add(secret);
    if (secret != 'secret-$secrets') {
      throw const EnrollmentFailure(
        'ENROLLMENT_REQUEST_NOT_FOUND',
        status: 404,
      );
    }
    return current;
  }

  @override
  Future<EnrollmentChallenge> challenge(String requestId, String secret) async {
    if (challengeError != null) throw challengeError!;
    return const EnrollmentChallenge(
      challengeId: '33333333-3333-4333-8333-333333333333',
      nonce: 'abc123',
    );
  }

  @override
  Future<EnrollmentSession> signIn(String challengeId, String signature) async {
    signedChallenge = signature;
    return const EnrollmentSession(
      accessToken: 'access',
      refreshToken: 'refresh',
      tenantId: 'tenant',
    );
  }
}

class FakeDevice implements EnrollmentDevice {
  final signed = <String>[];
  int keysDeleted = 0;
  Uint8List? nextPhoto = _photo;

  @override
  Future<String> publicKey() async => 'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE';
  @override
  Future<String> sign(String message) async {
    signed.add(message);
    return base64Encode(utf8.encode('sig:$message'));
  }

  @override
  Future<void> deleteKey() async => keysDeleted++;
  @override
  Future<Uint8List?> choosePhoto() async => nextPhoto;
  @override
  Future<Map<String, String>> info() async => {'os': 'android'};
}

class Harness {
  Harness() {
    controller = EnrollmentController(
      app: EnrollmentApp.employee,
      api: api,
      device: device,
      store: store,
      establish: (session) async => sessions.add(session),
      signOut: () async => signOuts++,
      retryDelays: const [Duration.zero, Duration.zero],
      newId: () => 'submission-${++ids}',
    );
  }
  final api = FakeApi();
  final device = FakeDevice();
  final store = MemoryEnrollmentRecordStore();
  final sessions = <EnrollmentSession>[];
  int signOuts = 0;
  int ids = 0;
  late final EnrollmentController controller;

  Future<void> toForm() async {
    await controller.start();
    await controller.verify('hr-kandy', 'pass');
    await controller.choosePhoto();
  }

  Future<void> send() => controller.submit(
    displayName: ' Nimal ',
    branchId: _branchId,
    employeeNumber: 'E-17',
    mobileNumber: ' ',
  );
}

Widget _screen(EnrollmentController c) => MaterialApp(
  home: MobileEnrollmentScreen(
    controller: c,
    appName: 'Jentra Employee',
    departmentLabel: 'HR',
  ),
);

void main() {
  group('controller', () {
    test('starts at the shared login when nothing is stored', () async {
      final h = Harness();
      await h.controller.start();
      expect(h.controller.stage, EnrollmentStage.login);
    });

    test('submits a signed request and keeps only the new secret', () async {
      final h = Harness();
      await h.toForm();
      expect(h.controller.stage, EnrollmentStage.form);
      await h.send();
      final s = h.api.submissions.single;
      expect(s.clientSubmissionId, 'submission-1');
      expect(s.displayName, 'Nimal');
      expect(s.employeeNumber, 'E-17');
      expect(s.mobileNumber, isNull);
      expect(s.photoBase64, base64Encode(_photo));
      // The edge function's submit message: id, ticket and the photo's SHA-256.
      expect(
        h.device.signed.single,
        startsWith('jentra-enrollment:submit:submission-1:${'t' * 43}:'),
      );
      expect(h.device.signed.single.split(':').last, hasLength(64));
      expect(
        utf8.decode(base64Decode(s.signature)),
        'sig:${h.device.signed.single}',
      );
      expect(h.store.record.requestSecret, 'secret-1');
      expect(h.store.record.pendingSubmissionId, isNull);
      expect(h.controller.stage, EnrollmentStage.status);
      expect(h.controller.status?.status, 'pending');
    });

    test('an interrupted upload is resent under the same id', () async {
      final h = Harness();
      await h.toForm();
      h.api.submitErrors.addAll(const [
        EnrollmentFailure('NETWORK_UNAVAILABLE'),
        EnrollmentFailure('ENROLLMENT_UPLOAD_FAILED', status: 503),
      ]);
      await h.send();
      expect(h.api.submissions.map((s) => s.clientSubmissionId).toSet(), {
        'submission-1',
      });
      expect(h.api.submissions, hasLength(3));
      expect(h.controller.status?.status, 'pending');
      expect(h.controller.failure, isNull);
    });

    test('after retries run out, "Send again" keeps the stored id', () async {
      final h = Harness();
      await h.toForm();
      h.api.submitErrors.addAll(
        List.filled(3, const EnrollmentFailure('NETWORK_UNAVAILABLE')),
      );
      await h.send();
      expect(h.controller.failure?.code, 'NETWORK_UNAVAILABLE');
      expect(h.controller.hasUnsentSubmission, isTrue);
      expect(h.store.record.pendingSubmissionId, 'submission-1');
      await h.send();
      expect(h.api.submissions.last.clientSubmissionId, 'submission-1');
      expect(h.controller.stage, EnrollmentStage.status);
    });

    test('a lost answer after restart resubmits on the same request', () async {
      final h = Harness();
      await h.toForm();
      await h.send(); // secret-1 stored
      // The resubmission reached the server (secret rotated) but the phone
      // never got the answer.
      h.store.record = h.store.record.copyWith(
        pendingSubmissionId: 'submission-9',
      );
      h.api.secrets = 2;
      final restarted = Harness()..store.record = h.store.record;
      restarted.api.secrets = 2;
      await restarted.controller.start();
      expect(restarted.controller.stage, EnrollmentStage.login);
      expect(restarted.controller.hasUnsentSubmission, isTrue);
      await restarted.controller.verify('hr-kandy', 'pass');
      await restarted.controller.choosePhoto();
      await restarted.send();
      expect(
        restarted.api.submissions.single.clientSubmissionId,
        'submission-9',
      );
      expect(restarted.controller.status?.status, 'pending');
    });

    test('an expired department login goes back to the login', () async {
      final h = Harness();
      await h.toForm();
      h.api.submitErrors.add(
        const EnrollmentFailure('ENROLLMENT_TICKET_INVALID', status: 401),
      );
      await h.send();
      expect(h.controller.stage, EnrollmentStage.login);
      expect(h.controller.failure?.code, 'ENROLLMENT_TICKET_INVALID');
      expect(h.controller.hasUnsentSubmission, isTrue);
    });

    test('returned: correct and resubmit on the same request', () async {
      final h = Harness();
      await h.toForm();
      await h.send();
      h.api.current = _status('returned', note: 'Use a clearer photo');
      await h.controller.refresh();
      expect(h.controller.status?.note, 'Use a clearer photo');
      h.controller.resubmit();
      expect(h.controller.photo, isNull);
      await h.controller.choosePhoto();
      expect(h.controller.stage, EnrollmentStage.form);
      expect(h.controller.draftName, 'Nimal');
      h.api.current = _status('pending');
      await h.send();
      expect(h.api.submissions, hasLength(2));
      expect(h.store.record.requestSecret, 'secret-2');
      expect(h.controller.status?.status, 'pending');
    });

    test('rejected: start over clears the request', () async {
      final h = Harness();
      await h.toForm();
      await h.send();
      h.api.current = _status('rejected', note: 'Not our staff');
      await h.controller.refresh();
      await h.controller.startOver();
      expect(h.store.record.hasRequest, isFalse);
      expect(h.controller.stage, EnrollmentStage.form);
    });

    test('pending phones cannot sign in or retain a submitted photo', () async {
      final h = Harness();
      await h.toForm();
      await h.send();
      await h.controller.signIn();
      expect(h.sessions, isEmpty);
      expect(h.controller.photo, isNull);
    });

    test('approved: signs the challenge and hands over the session', () async {
      final h = Harness();
      await h.toForm();
      await h.send();
      h.api.current = _status('approved', ready: true);
      await h.controller.refresh();
      await h.controller.signIn();
      expect(
        h.device.signed.last,
        'jentra-enrollment:sign-in:33333333-3333-4333-8333-333333333333:abc123',
      );
      expect(h.sessions.single.refreshToken, 'refresh');
      expect(h.controller.stage, EnrollmentStage.signedIn);
    });

    test('an approved phone signs in on launch', () async {
      final h = Harness();
      await h.toForm();
      await h.send();
      h.api.current = _status('approved', ready: true);
      final next = Harness()..store.record = h.store.record;
      next.api
        ..secrets = 1
        ..current = _status('approved', ready: true);
      await next.controller.start();
      expect(next.sessions, hasLength(1));
      expect(next.controller.stage, EnrollmentStage.signedIn);
    });

    test(
      'revoked on launch: signs out, deletes the key, back to login',
      () async {
        final h = Harness();
        await h.toForm();
        await h.send();
        h.api.current = _status('revoked');
        final next = Harness()..store.record = h.store.record;
        next.api
          ..secrets = 1
          ..current = _status('revoked');
        await next.controller.start(sessionActive: true);
        expect(next.signOuts, 1);
        expect(next.device.keysDeleted, 1);
        expect(next.store.record.hasRequest, isFalse);
        expect(next.controller.stage, EnrollmentStage.login);
        expect(next.controller.revoked, isTrue);
      },
    );

    test(
      'revoked while signed in: the ended session returns to enrollment',
      () async {
        final h = Harness();
        await h.toForm();
        await h.send();
        h.api.current = _status('approved', ready: true);
        await h.controller.refresh();
        await h.controller.signIn();
        h.api.current = _status('revoked');
        await h.controller.sessionEnded();
        expect(h.controller.stage, EnrollmentStage.login);
        expect(h.controller.revoked, isTrue);
        expect(h.device.keysDeleted, 1);
      },
    );

    test('sign-in refused: the request is checked again', () async {
      final h = Harness();
      await h.toForm();
      await h.send();
      h.api
        ..current = _status('revoked')
        ..challengeError = const EnrollmentFailure(
          'ENROLLMENT_SIGN_IN_UNAVAILABLE',
          status: 403,
        );
      await h.controller.signIn();
      expect(h.controller.revoked, isTrue);
      expect(h.controller.stage, EnrollmentStage.login);
    });

    test(
      'an approved phone whose session expired waits for the person',
      () async {
        final h = Harness();
        await h.toForm();
        await h.send();
        h.api.current = _status('approved', ready: true);
        await h.controller.refresh();
        await h.controller.signIn();
        await h.controller.sessionEnded();
        expect(h.sessions, hasLength(1));
        expect(h.controller.stage, EnrollmentStage.status);
      },
    );
  });

  group('screens', () {
    testWidgets('wrong department login shows the error', (tester) async {
      final h = Harness();
      h.api.verifyError = const EnrollmentFailure(
        'INVALID_CREDENTIALS',
        status: 401,
      );
      await h.controller.start();
      await tester.pumpWidget(_screen(h.controller));
      await tester.enterText(
        find.byKey(const Key('enrollment.username')),
        'hr',
      );
      await tester.enterText(
        find.byKey(const Key('enrollment.password')),
        'bad',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('enrollment.continue')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('username or password is not right'),
        findsOneWidget,
      );
      expect(h.api.verifyCalls, ['employee:hr']);
    });

    testWidgets('a locked login says when to try again', (tester) async {
      final h = Harness();
      final until = DateTime.utc(2026, 12, 11, 9, 45);
      h.api.verifyError = EnrollmentFailure(
        'ENROLLMENT_LOCKED',
        status: 429,
        lockedUntil: until,
      );
      await h.controller.start();
      await tester.pumpWidget(_screen(h.controller));
      await tester.enterText(
        find.byKey(const Key('enrollment.username')),
        'hr',
      );
      await tester.enterText(find.byKey(const Key('enrollment.password')), 'x');
      await tester.pump();
      await tester.tap(find.byKey(const Key('enrollment.continue')));
      await tester.pumpAndSettle();
      final local = until.toLocal();
      final hhmm =
          '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
      expect(find.textContaining('Too many wrong attempts'), findsOneWidget);
      expect(find.textContaining(hhmm), findsOneWidget);
    });

    testWidgets('details screen shows the purpose notice and submits', (
      tester,
    ) async {
      final h = Harness();
      await h.controller.start();
      await h.controller.verify('hr', 'pass');
      await tester.pumpWidget(_screen(h.controller));
      expect(
        find.textContaining('Personal Data Protection Act No. 9 of 2022'),
        findsOneWidget,
      );
      final submit = find.byKey(const Key('enrollment.submit'));
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await tester.enterText(
        find.byKey(const Key('enrollment.displayName')),
        'Nimal',
      );
      await tester.tap(find.byKey(const Key('enrollment.photo')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(submit);
      await tester.pump();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(h.api.submissions.single.branchId, _branchId);
      expect(find.text('Waiting for approval'), findsOneWidget);
    });

    Future<Harness> atStatus(WidgetTester tester, EnrollmentStatus s) async {
      final h = Harness();
      await h.toForm();
      await h.send();
      h.api.current = s;
      await h.controller.refresh();
      await tester.pumpWidget(_screen(h.controller));
      return h;
    }

    testWidgets('pending status', (tester) async {
      await atStatus(tester, _status('pending'));
      expect(find.text('Waiting for approval'), findsOneWidget);
      expect(find.byKey(const Key('enrollment.signIn')), findsNothing);
    });

    testWidgets('returned status offers a resubmission', (tester) async {
      final h = await atStatus(
        tester,
        _status('returned', note: 'Wrong branch'),
      );
      expect(find.text('Changes needed'), findsOneWidget);
      expect(find.textContaining('Wrong branch'), findsOneWidget);
      await tester.tap(find.byKey(const Key('enrollment.resubmit')));
      await tester.pumpAndSettle();
      expect(h.controller.stage, EnrollmentStage.form);
      expect(find.byKey(const Key('enrollment.displayName')), findsOneWidget);
    });

    testWidgets('rejected status offers a new request', (tester) async {
      await atStatus(tester, _status('rejected', note: 'Unknown person'));
      expect(find.text('Not approved'), findsOneWidget);
      expect(find.byKey(const Key('enrollment.startOver')), findsOneWidget);
    });

    testWidgets('approved status opens the app', (tester) async {
      final h = await atStatus(tester, _status('approved', ready: true));
      expect(find.text('Approved'), findsOneWidget);
      await tester.tap(find.byKey(const Key('enrollment.signIn')));
      await tester.pump(); // the app replaces the spinner
      expect(h.sessions, hasLength(1));
    });

    testWidgets('a revoked phone is told and sent to the login', (
      tester,
    ) async {
      final h = await atStatus(tester, _status('approved', ready: true));
      h.api.current = _status('revoked');
      await tester.tap(find.byKey(const Key('enrollment.refresh')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('enrollment.revoked')), findsOneWidget);
      expect(find.byKey(const Key('enrollment.username')), findsOneWidget);
    });
  });

  group('HttpEnrollmentApi', () {
    test('rejects status and sign-in from another app', () async {
      final api = HttpEnrollmentApi(
        expectedApp: EnrollmentApp.employee,
        projectUrl: 'https://example.invalid',
        publishableKey: 'pk',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'app': 'sales',
              'status': 'approved',
              'request_id': 'test',
              'refresh_token': 'refresh',
              'access_token': 'access',
              'tenant_id': 'tenant',
              'not_after': DateTime.now()
                  .add(const Duration(hours: 1))
                  .toIso8601String(),
            }),
            200,
          ),
        ),
      );
      await expectLater(
        api.status('test', 'secret'),
        throwsA(isA<EnrollmentFailure>()),
      );
      await expectLater(
        api.signIn('test', 'signature'),
        throwsA(isA<EnrollmentFailure>()),
      );
    });
    test('posts the operation with the publishable key', () async {
      late http.Request seen;
      final api = HttpEnrollmentApi(
        expectedApp: EnrollmentApp.sales,
        projectUrl: 'https://example.supabase.co/',
        publishableKey: 'pk',
        client: MockClient((request) async {
          seen = request;
          return http.Response(
            jsonEncode({
              'ticket': 't' * 43,
              'app': 'sales',
              'organization': 'Org',
              'expires_at': '2026-12-11T10:00:00Z',
              'branches': [
                {
                  'branch_id': _branchId,
                  'branch_name': 'Kandy',
                  'company_name': 'Co',
                },
              ],
              'purpose_notice': 'Notice',
            }),
            200,
          );
        }),
      );
      final ticket = await api.verify(EnrollmentApp.sales, 'sales-1', 'pw');
      expect(
        seen.url.toString(),
        'https://example.supabase.co/functions/v1/mobile-enrollment',
      );
      expect(seen.headers['apikey'], 'pk');
      expect(jsonDecode(seen.body), {
        'operation': 'verify',
        'app': 'sales',
        'username': 'sales-1',
        'password': 'pw',
      });
      expect(ticket.branches.single.id, _branchId);
    });

    test('maps the lockout reply', () async {
      final api = HttpEnrollmentApi(
        expectedApp: EnrollmentApp.employee,
        projectUrl: 'https://example.supabase.co',
        publishableKey: 'pk',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'code': 'ENROLLMENT_LOCKED',
              'locked_until': '2026-12-11T09:45:00Z',
            }),
            429,
          ),
        ),
      );
      await expectLater(
        api.verify(EnrollmentApp.employee, 'hr', 'x'),
        throwsA(
          isA<EnrollmentFailure>()
              .having((f) => f.code, 'code', 'ENROLLMENT_LOCKED')
              .having(
                (f) => f.lockedUntil,
                'until',
                DateTime.utc(2026, 12, 11, 9, 45),
              ),
        ),
      );
    });

    test('a dropped connection is retryable', () async {
      final api = HttpEnrollmentApi(
        expectedApp: EnrollmentApp.employee,
        projectUrl: 'https://example.supabase.co',
        publishableKey: 'pk',
        client: MockClient((_) async => throw http.ClientException('reset')),
      );
      await expectLater(
        api.status(_requestId, 's'),
        throwsA(
          isA<EnrollmentFailure>().having(
            (f) => f.retryable,
            'retryable',
            isTrue,
          ),
        ),
      );
    });
  });
}
