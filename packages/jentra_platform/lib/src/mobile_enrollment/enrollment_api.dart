import 'dart:convert';

import 'package:http/http.dart' as http;

/// Android builds opt into phone enrollment. Off by default.
const mobileEnrollmentCandidateEnabled = bool.fromEnvironment(
  'JENTRA_MOBILE_ENROLLMENT_CANDIDATE',
);

enum EnrollmentApp {
  employee('employee'),
  sales('sales');

  const EnrollmentApp(this.wire);
  final String wire;
}

/// A failure the edge function reported (`code` is its `ENROLLMENT_*` or
/// `INVALID_CREDENTIALS` value) or `NETWORK_UNAVAILABLE` when no answer came.
final class EnrollmentFailure implements Exception {
  const EnrollmentFailure(this.code, {this.status, this.lockedUntil});
  final String code;
  final int? status;
  final DateTime? lockedUntil;

  /// Worth sending the same submission again: nothing or a server fault came back.
  bool get retryable =>
      code == 'NETWORK_UNAVAILABLE' ||
      code == 'ENROLLMENT_UPLOAD_FAILED' ||
      (code == 'ENROLLMENT_UNAVAILABLE' && (status ?? 503) >= 500);

  @override
  String toString() => 'EnrollmentFailure($code)';
}

final class EnrollmentBranch {
  const EnrollmentBranch({
    required this.id,
    required this.name,
    required this.companyName,
  });
  final String id;
  final String name;
  final String companyName;
}

final class EnrollmentTicket {
  const EnrollmentTicket({
    required this.ticket,
    required this.organization,
    required this.expiresAt,
    required this.branches,
    required this.purposeNotice,
  });
  final String ticket;
  final String organization;
  final DateTime expiresAt;
  final List<EnrollmentBranch> branches;
  final String purposeNotice;
}

final class EnrollmentSubmitResult {
  const EnrollmentSubmitResult({
    required this.requestId,
    required this.requestSecret,
    required this.status,
    required this.replay,
  });
  final String requestId;
  final String requestSecret;
  final String status;
  final bool replay;
}

final class EnrollmentStatus {
  const EnrollmentStatus({
    required this.requestId,
    required this.status,
    required this.displayName,
    this.branchName,
    this.note,
    this.signInReady = false,
  });
  final String requestId;

  /// pending, returned, approved, rejected or revoked.
  final String status;
  final String displayName;
  final String? branchName;
  final String? note;
  final bool signInReady;
}

final class EnrollmentChallenge {
  const EnrollmentChallenge({required this.challengeId, required this.nonce});
  final String challengeId;
  final String nonce;
}

final class EnrollmentSession {
  const EnrollmentSession({
    required this.accessToken,
    required this.refreshToken,
    required this.tenantId,
    this.notAfter,
  });
  final String accessToken;
  final String refreshToken;
  final String tenantId;
  final DateTime? notAfter;
}

final class EnrollmentSubmission {
  const EnrollmentSubmission({
    required this.app,
    required this.ticket,
    required this.clientSubmissionId,
    required this.branchId,
    required this.displayName,
    required this.devicePublicKey,
    required this.photoBase64,
    required this.signature,
    this.employeeNumber,
    this.mobileNumber,
    this.deviceInfo = const {},
  });
  final EnrollmentApp app;
  final String ticket;
  final String clientSubmissionId;
  final String branchId;
  final String displayName;
  final String? employeeNumber;
  final String? mobileNumber;
  final String devicePublicKey;
  final Map<String, String> deviceInfo;
  final String photoBase64;
  final String signature;
}

/// The phone side of `supabase/functions/mobile-enrollment/handler.mjs`.
abstract interface class EnrollmentApi {
  Future<EnrollmentTicket> verify(
    EnrollmentApp app,
    String username,
    String password,
  );
  Future<EnrollmentSubmitResult> submit(EnrollmentSubmission submission);
  Future<EnrollmentStatus> status(String requestId, String requestSecret);
  Future<EnrollmentChallenge> challenge(String requestId, String requestSecret);
  Future<EnrollmentSession> signIn(String challengeId, String signature);
}

final class HttpEnrollmentApi implements EnrollmentApi {
  HttpEnrollmentApi({
    required this.expectedApp,
    required String projectUrl,
    required this.publishableKey,
    http.Client? client,
    this.timeout = const Duration(seconds: 45),
  }) : endpoint = Uri.parse(
         '${projectUrl.replaceAll(RegExp(r'/+$'), '')}/functions/v1/mobile-enrollment',
       ),
       _client = client ?? http.Client();
  final Uri endpoint;
  final EnrollmentApp expectedApp;

  void _checkApp(Map<String, dynamic> response) {
    if (response['app'] != expectedApp.wire) {
      throw const EnrollmentFailure('ENROLLMENT_UNAVAILABLE');
    }
  }

  final String publishableKey;
  final Duration timeout;
  final http.Client _client;

  Future<Map<String, dynamic>> _post(Map<String, Object?> body) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            endpoint,
            headers: {
              'content-type': 'application/json',
              'apikey': publishableKey,
            },
            body: jsonEncode(body),
          )
          .timeout(timeout);
    } on Object {
      throw const EnrollmentFailure('NETWORK_UNAVAILABLE');
    }
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } on Object {
      decoded = null;
    }
    final map = decoded is Map<String, dynamic> ? decoded : null;
    if (response.statusCode != 200 || map == null) {
      final code = map?['code'];
      throw EnrollmentFailure(
        code is String ? code : 'ENROLLMENT_UNAVAILABLE',
        status: response.statusCode,
        lockedUntil: DateTime.tryParse('${map?['locked_until']}')?.toUtc(),
      );
    }
    return map;
  }

  static String _text(Map<String, dynamic> map, String key) {
    final value = map[key];
    if (value is String && value.isNotEmpty) return value;
    throw const EnrollmentFailure('ENROLLMENT_UNAVAILABLE');
  }

  @override
  Future<EnrollmentTicket> verify(
    EnrollmentApp app,
    String username,
    String password,
  ) async {
    final map = await _post({
      'operation': 'verify',
      'app': app.wire,
      'username': username,
      'password': password,
    });
    _checkApp(map);
    final branches = map['branches'];
    return EnrollmentTicket(
      ticket: _text(map, 'ticket'),
      organization: '${map['organization'] ?? ''}',
      expiresAt:
          DateTime.tryParse('${map['expires_at']}')?.toUtc() ??
          DateTime.now().toUtc().add(const Duration(minutes: 30)),
      purposeNotice: _text(map, 'purpose_notice'),
      branches: [
        if (branches is List)
          for (final b in branches.whereType<Map<String, dynamic>>())
            EnrollmentBranch(
              id: _text(b, 'branch_id'),
              name: '${b['branch_name'] ?? ''}',
              companyName: '${b['company_name'] ?? ''}',
            ),
      ],
    );
  }

  @override
  Future<EnrollmentSubmitResult> submit(EnrollmentSubmission s) async {
    final map = await _post({
      'operation': 'submit',
      'app': s.app.wire,
      'ticket': s.ticket,
      'client_submission_id': s.clientSubmissionId,
      'branch_id': s.branchId,
      'display_name': s.displayName,
      'employee_number': s.employeeNumber,
      'mobile_number': s.mobileNumber,
      'device_public_key': s.devicePublicKey,
      'device_info': s.deviceInfo,
      'photo': s.photoBase64,
      'signature': s.signature,
    });
    return EnrollmentSubmitResult(
      requestId: _text(map, 'request_id'),
      requestSecret: _text(map, 'request_secret'),
      status: _text(map, 'status'),
      replay: map['replay'] == true,
    );
  }

  @override
  Future<EnrollmentStatus> status(String requestId, String secret) async {
    final map = await _post({
      'operation': 'status',
      'request_id': requestId,
      'request_secret': secret,
    });
    _checkApp(map);
    if (map['request_id'] != requestId) {
      throw const EnrollmentFailure('ENROLLMENT_UNAVAILABLE');
    }
    return EnrollmentStatus(
      requestId: _text(map, 'request_id'),
      status: _text(map, 'status'),
      displayName: '${map['display_name'] ?? ''}',
      branchName: map['branch_name'] as String?,
      note: map['note'] as String?,
      signInReady: map['sign_in_ready'] == true,
    );
  }

  @override
  Future<EnrollmentChallenge> challenge(String requestId, String secret) async {
    final map = await _post({
      'operation': 'challenge',
      'request_id': requestId,
      'request_secret': secret,
    });
    return EnrollmentChallenge(
      challengeId: _text(map, 'challenge_id'),
      nonce: _text(map, 'nonce'),
    );
  }

  @override
  Future<EnrollmentSession> signIn(String challengeId, String signature) async {
    final map = await _post({
      'operation': 'sign_in',
      'challenge_id': challengeId,
      'signature': signature,
    });
    _checkApp(map);
    final expiry = DateTime.tryParse('${map['not_after']}')?.toUtc();
    if (expiry == null || !expiry.isAfter(DateTime.now().toUtc())) {
      throw const EnrollmentFailure('ENROLLMENT_SIGN_IN_UNAVAILABLE');
    }
    return EnrollmentSession(
      accessToken: _text(map, 'access_token'),
      refreshToken: _text(map, 'refresh_token'),
      tenantId: _text(map, 'tenant_id'),
      notAfter: expiry,
    );
  }
}
