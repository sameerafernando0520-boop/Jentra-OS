import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The phone's own P-256 key and photo source. On Android the private key is
/// created in the Keystore and never leaves it (`MobileEnrollmentChannel.kt`).
abstract interface class EnrollmentDevice {
  /// Base64 X.509 SubjectPublicKeyInfo; creates the key on first use.
  Future<String> publicKey();

  /// Base64 DER ECDSA (SHA-256) signature of the UTF-8 [message].
  Future<String> sign(String message);
  Future<void> deleteKey();

  /// A JPEG of at most 2 MiB with metadata removed, or null when cancelled.
  Future<Uint8List?> choosePhoto();
  Future<Map<String, String>> info();
}

final class AndroidEnrollmentDevice implements EnrollmentDevice {
  AndroidEnrollmentDevice(this.alias, {this.appVersion});
  static const _channel = MethodChannel('com.jentra/mobile-enrollment');
  final String alias;
  final String? appVersion;

  Future<T> _call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      final value = await _channel.invokeMethod<T>(method, {
        'alias': alias,
        ...?args,
      });
      if (value == null && null is! T) throw StateError('empty');
      return value as T;
    } on PlatformException catch (e) {
      throw DeviceKeyFailure(e.code);
    } on MissingPluginException {
      throw const DeviceKeyFailure('DEVICE_KEY_UNAVAILABLE');
    } on StateError {
      throw const DeviceKeyFailure('DEVICE_KEY_UNAVAILABLE');
    }
  }

  @override
  Future<String> publicKey() => _call<String>('publicKey');

  @override
  Future<String> sign(String message) =>
      _call<String>('sign', {'message': message});

  @override
  Future<void> deleteKey() => _call<void>('deleteKey');

  @override
  Future<Uint8List?> choosePhoto() => _call<Uint8List?>('choosePhoto');

  @override
  Future<Map<String, String>> info() async {
    final raw = await _call<Map<Object?, Object?>?>('deviceInfo') ?? const {};
    return {
      for (final e in raw.entries)
        if (e.key is String && e.value is String)
          e.key! as String: e.value! as String,
      'app_version': ?appVersion,
    };
  }
}

final class DeviceKeyFailure implements Exception {
  const DeviceKeyFailure(this.code);
  final String code;
  @override
  String toString() => 'DeviceKeyFailure($code)';
}

/// What the phone keeps between launches: its own request and the secret
/// that reads it, plus the id of a submission that has not been answered yet.
final class EnrollmentRecord {
  const EnrollmentRecord({
    this.requestId,
    this.requestSecret,
    this.pendingSubmissionId,
  });
  final String? requestId;
  final String? requestSecret;

  /// Set before a submission is sent and cleared when its answer arrives, so
  /// an interrupted upload is sent again under the same id (no new request).
  final String? pendingSubmissionId;

  bool get hasRequest => requestId != null && requestSecret != null;

  EnrollmentRecord copyWith({
    String? requestId,
    String? requestSecret,
    String? pendingSubmissionId,
    bool clearPending = false,
  }) => EnrollmentRecord(
    requestId: requestId ?? this.requestId,
    requestSecret: requestSecret ?? this.requestSecret,
    pendingSubmissionId: clearPending
        ? null
        : pendingSubmissionId ?? this.pendingSubmissionId,
  );
}

abstract interface class EnrollmentRecordStore {
  Future<EnrollmentRecord> read();
  Future<void> write(EnrollmentRecord record);
  Future<void> clear();
}

/// Android Keystore-backed encrypted storage (flutter_secure_storage).
final class SecureEnrollmentRecordStore implements EnrollmentRecordStore {
  SecureEnrollmentRecordStore(this.key, {FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();
  final String key;
  final FlutterSecureStorage _storage;

  @override
  Future<EnrollmentRecord> read() async {
    try {
      final raw = await _storage.read(key: key);
      final map = raw == null ? null : jsonDecode(raw);
      if (map is! Map<String, dynamic>) return const EnrollmentRecord();
      return EnrollmentRecord(
        requestId: map['request_id'] as String?,
        requestSecret: map['request_secret'] as String?,
        pendingSubmissionId: map['pending_submission_id'] as String?,
      );
    } on Object {
      return const EnrollmentRecord();
    }
  }

  @override
  Future<void> write(EnrollmentRecord r) => _storage.write(
    key: key,
    value: jsonEncode({
      'request_id': r.requestId,
      'request_secret': r.requestSecret,
      'pending_submission_id': r.pendingSubmissionId,
    }),
  );

  @override
  Future<void> clear() => _storage.delete(key: key);
}

final class MemoryEnrollmentRecordStore implements EnrollmentRecordStore {
  EnrollmentRecord record = const EnrollmentRecord();
  @override
  Future<EnrollmentRecord> read() async => record;
  @override
  Future<void> write(EnrollmentRecord value) async => record = value;
  @override
  Future<void> clear() async => record = const EnrollmentRecord();
}
