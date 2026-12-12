import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jentra_sales/src/sales_configuration.dart';

String key(String role, String ref) =>
    '${base64Url.encode(utf8.encode('{"alg":"HS256"}'))}.${base64Url.encode(utf8.encode(jsonEncode({
          'role': role,
          'ref': ref
        })))}.signature';
const developmentRef = 'xpdoufauvrbdmxgngetv';
const developmentUrl = 'https://$developmentRef.supabase.co';
void main() {
  test(
    'Sales accepts the same project-bound public connection as Jentra OS',
    () {
      expect(
        SalesConfiguration(
          url: developmentUrl,
          publishableKey: key('anon', developmentRef),
        ).isValid,
        isTrue,
      );
      const config = SalesConfiguration(
        url: developmentUrl,
        publishableKey: 'sb_publishable_synthetic_public_key',
      );
      expect(config.isValid, isTrue);
      expect(config.storageProjectUrl, developmentUrl);
    },
  );
  test('Sales refuses server credentials and keys from another project', () {
    for (final secret in [
      'sb_secret_synthetic_server_key',
      key('service_role', developmentRef),
      key('anon', 'anotherproject'),
      'malformed',
      '',
    ]) {
      expect(
        SalesConfiguration(url: developmentUrl, publishableKey: secret).isValid,
        isFalse,
      );
    }
  });
  test('a key bound to another project is refused for this URL', () {
    expect(
      SalesConfiguration(
        url: 'https://anotherproject.supabase.co',
        publishableKey: key('anon', developmentRef),
      ).isValid,
      isFalse,
    );
  });
  test('a missing URL or key is invalid and never reaches a project', () {
    for (final config in [
      const SalesConfiguration(
        url: '',
        publishableKey: 'sb_publishable_synthetic_public_key',
      ),
      SalesConfiguration(url: '', publishableKey: key('anon', developmentRef)),
      const SalesConfiguration(url: developmentUrl, publishableKey: ''),
      const SalesConfiguration(url: '', publishableKey: ''),
    ]) {
      expect(config.isValid, isFalse);
      expect(
        config.storageProjectUrl,
        SalesConfiguration.unconfiguredStorageUrl,
      );
    }
  });
  test('no default falls back to the development project', () {
    // Tests run without dart-defines, as a release build with none would.
    const config = SalesConfiguration.fromEnvironment();
    expect(config.url, isEmpty);
    expect(config.publishableKey, isEmpty);
    expect(config.isValid, isFalse);
    expect(config.storageProjectUrl, SalesConfiguration.unconfiguredStorageUrl);
    expect(
      Uri.parse(SalesConfiguration.unconfiguredStorageUrl).host,
      endsWith('.invalid'),
    );
    final source = File(
      'lib/src/sales_configuration.dart',
    ).readAsStringSync();
    expect(source, isNot(contains(developmentRef)));
    expect(source, isNot(contains('defaultValue')));
  });
  test(
    'bad deployment URLs fail closed before SDK or protected storage setup',
    () {
      for (final url in [
        'http://$developmentRef.supabase.co',
        'https://user:password@company.supabase.co',
        'https://company.supabase.co/path',
        'https://company.supabase.co?token=private',
        'https://company.supabase.co#private',
        'bad url',
      ]) {
        final config = SalesConfiguration(
          url: url,
          publishableKey: 'sb_publishable_synthetic_public_key',
        );
        expect(config.isValid, isFalse);
        expect(
          config.storageProjectUrl,
          SalesConfiguration.unconfiguredStorageUrl,
        );
      }
    },
  );
  test('the checked-in development defines name only public values', () {
    final defines =
        jsonDecode(File('config/development.json').readAsStringSync())
            as Map<String, dynamic>;
    expect(defines.keys, {'SUPABASE_URL', 'SUPABASE_PUBLISHABLE_KEY'});
    expect(
      SalesConfiguration(
        url: defines['SUPABASE_URL'] as String,
        publishableKey: defines['SUPABASE_PUBLISHABLE_KEY'] as String,
      ).isValid,
      isTrue,
    );
  });
}
