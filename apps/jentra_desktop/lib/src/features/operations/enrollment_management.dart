import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef EnrollmentData = Map<String, dynamic>;

final enrollmentManagementProvider = Provider<EnrollmentManagement?>(
  (ref) => null,
);

abstract interface class EnrollmentManagement {
  Future<EnrollmentData?> loginStatus(String tenantId, String app);
  Future<void> setLogin(
    String tenantId,
    String app,
    String username,
    String password,
  );
  Future<List<EnrollmentData>> requests({
    required String tenantId,
    required String app,
    required String entityId,
    required String branchId,
    required String status,
    String? requestId,
    EnrollmentData? after,
  });
  Future<List<EnrollmentData>> roster(EnrollmentData request, String search);
  Future<void> decide(
    EnrollmentData request,
    String decision, {
    String? employeeId,
    String? reason,
    String? note,
  });
  Future<Uri> photo(String requestId);
}

final class SupabaseEnrollmentManagement implements EnrollmentManagement {
  SupabaseEnrollmentManagement(this.client);
  final SupabaseClient client;

  Future<T> _rpc<T>(String name, EnrollmentData params) =>
      client.schema('api').rpc<T>('mobile_enrollment_$name', params: params);

  @override
  Future<EnrollmentData?> loginStatus(String tenantId, String app) async {
    try {
      return await _rpc<EnrollmentData>('login_status', {
        'p_tenant_id': tenantId,
        'p_app': app,
      });
    } on PostgrestException catch (e) {
      // A capability can be branch-scoped. Only organization-wide grants
      // authorize viewing or changing the shared login.
      if (e.message == 'ENROLLMENT_FORBIDDEN') return null;
      rethrow;
    }
  }

  @override
  Future<void> setLogin(
    String tenantId,
    String app,
    String username,
    String password,
  ) async {
    await _rpc<Object?>('set_login', {
      'p_tenant_id': tenantId,
      'p_app': app,
      'p_username': username,
      'p_password': password,
    });
  }

  @override
  Future<List<EnrollmentData>> requests({
    required String tenantId,
    required String app,
    required String entityId,
    required String branchId,
    required String status,
    String? requestId,
    EnrollmentData? after,
  }) async => (await _rpc<List>('review_page', {
    'p_tenant_id': tenantId,
    'p_app': app,
    'p_legal_entity_id': entityId,
    'p_branch_id': branchId,
    'p_status': status,
    'p_request_id': requestId,
    'p_after_time': after?['submitted_at'],
    'p_after_id': after?['request_id'],
  })).cast<EnrollmentData>();

  EnrollmentData _version(EnrollmentData request) => {
    'p_request_id': request['request_id'],
    'p_expected_version': request['version'],
  };

  @override
  Future<List<EnrollmentData>> roster(
    EnrollmentData request,
    String search,
  ) async => (await _rpc<List>('roster', {
    ..._version(request),
    'p_search': search,
  })).cast<EnrollmentData>();

  @override
  Future<void> decide(
    EnrollmentData request,
    String decision, {
    String? employeeId,
    String? reason,
    String? note,
  }) async {
    await _rpc<Object?>(decision == 'revoke' ? 'revoke' : 'decide', {
      ..._version(request),
      'p_note': note,
      if (decision == 'revoke')
        'p_reason': reason
      else ...{
        'p_decision': decision,
        'p_employee_id': employeeId,
      },
    });
  }

  @override
  Future<Uri> photo(String requestId) async {
    final response = await client.functions.invoke(
      'mobile-enrollment',
      body: {'operation': 'photo_url', 'request_id': requestId},
    );
    final uri = Uri.parse(response.data['url'] as String);
    if (uri.scheme != 'https' || uri.host.isEmpty) {
      throw const FormatException();
    }
    return uri;
  }
}

String enrollmentStaffError(Object error) =>
    switch (error is PostgrestException ? error.message : '') {
      'ENROLLMENT_VERSION_CONFLICT' ||
      'ENROLLMENT_NOT_PENDING' ||
      'ENROLLMENT_NOT_APPROVED' =>
        'This request changed. Refresh the list and review it again.',
      'ENROLLMENT_FORBIDDEN' =>
        'You do not have access here. Check your assigned branch.',
      'ENROLLMENT_MFA_REQUIRED' || 'ENROLLMENT_SESSION_REQUIRED' =>
        'Sign in and complete verification again.',
      'ENROLLMENT_EMPLOYEE_NOT_CURRENT' =>
        'Choose a current employee at this branch.',
      'ENROLLMENT_PERSON_HAS_PHONE' =>
        'Revoke the existing phone before approving a replacement.',
      'ENROLLMENT_EMPLOYEE_ALREADY_LINKED' =>
        'An account is already linked. Check with HR.',
      'ENROLLMENT_SELF_APPROVAL_DENIED' =>
        'A different reviewer must approve your request.',
      'ENROLLMENT_USERNAME_TAKEN' => 'Choose a different username.',
      'ENROLLMENT_SEATS_UNAVAILABLE' =>
        'Ask the organization owner to check available seats.',
      _ => 'Could not confirm this action. Check your connection and refresh before trying again.',
    };
