import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:jentra_platform/mobile_enrollment.dart';

import 'src/data/employee_gateway.dart';
import 'src/data/employee_storage.dart';
import 'src/data/employee_storage_factory.dart';
import 'src/data/employee_photo_factory.dart';
import 'src/data/employee_push.dart';
import 'src/data/employee_mfa.dart';
import 'src/data/employee_account_actions.dart';
import 'src/data/employee_document_export.dart';
import 'src/data/employee_self_service.dart';
import 'src/ui/employee_mfa_panel.dart';
import 'src/employee_app.dart';
import 'src/employee_configuration.dart';
import 'src/employee_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const config = EmployeeConfiguration.fromEnvironment();
  final phoneEnrollment =
      mobileEnrollmentCandidateEnabled &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;
  final secureStore = config.isValid
      ? createEmployeeKeyValueStore(projectUrl: config.url)
      : NativeEmployeeKeyValueStore();
  final authStorage = EmployeeAuthStorage(secureStore);
  EmployeeGateway? gateway;
  EmployeeAccountActions? accountActions;
  EmployeeFailure? setupError;
  if (config.isValid) {
    try {
      await secureStore.read('jentra.employee.storage.check.v1');
      final callbacks = kIsWeb
          ? EmployeeAuthCallbackPolicy.browser(Uri.base)
          : EmployeeAuthCallbackPolicy.native(
              development:
                  !kReleaseMode ||
                  const bool.fromEnvironment('JENTRA_EMPLOYEE_DEVELOPMENT'),
            );
      await Supabase.initialize(
        url: config.url,
        publishableKey: config.publishableKey,
        authOptions: FlutterAuthClientOptions(
          authFlowType: AuthFlowType.pkce,
          // Each launch must verify this phone and the current request.
          // A password session from another build must never open this gate.
          localStorage: phoneEnrollment
              ? const EmptyLocalStorage()
              : authStorage,
          pkceAsyncStorage: EmployeePkceStorage(secureStore),
          detectSessionInUri: !phoneEnrollment,
          detectSessionInUriPredicate: callbacks.allows,
        ),
      );
      gateway = SupabaseEmployeeGateway(
        Supabase.instance.client,
        authStorage: phoneEnrollment ? null : authStorage,
      );
      accountActions = EmployeeAccountActions(
        gateway: SupabaseEmployeeAccountGateway(
          Supabase.instance.client,
          authStorage,
        ),
        policy: callbacks,
        authEvents: Supabase.instance.client.auth.onAuthStateChange,
      );
    } on EmployeeFailure catch (failure) {
      setupError = failure;
    } on Object {
      setupError = const EmployeeFailure(
        'APP_SETUP_UNAVAILABLE',
        'The app could not open protected account storage. Check this browser or device and restart the app.',
      );
    }
  }
  SharedPreferences? preferences;
  try {
    preferences = await SharedPreferences.getInstance();
  } on Object {
    /* Session still works without appearance preferences. */
  }
  final savedLanguage = preferences?.getString('employee.language');
  final locale = Locale(
    {'en', 'si', 'ta'}.contains(savedLanguage) ? savedLanguage! : 'en',
  );
  final theme = switch (preferences?.getString('employee.theme')) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };
  EmployeePushCoordinator? push;
  final controller = EmployeeController(
    gateway: gateway,
    draftStore: EmployeeDraftStore(secureStore),
    photoPicker: createEmployeePhotoPicker(),
    selfServiceGateway: gateway is SupabaseEmployeeGateway
        ? SupabaseEmployeeSelfServiceGateway(gateway.client)
        : null,
    documentExporter: createEmployeeDocumentExporter(),
    beforeIdentityChange: () async {
      await push?.disconnect();
    },
  );
  if (gateway is SupabaseEmployeeGateway) {
    try {
      final transport = await AndroidEmployeePushTransport.initialize();
      if (transport != null) {
        push = EmployeePushCoordinator(
          transport: transport,
          repository: SupabaseEmployeePushRepository(gateway.client),
          store: secureStore,
          currentIdentity: () => controller.phase == EmployeePhase.ready
              ? controller.identity
              : null,
        );
        controller.addListener(() {
          unawaited(push?.reconcile());
        });
        var previousActor = gateway.actorId;
        gateway.actorChanges.listen((actor) {
          if (actor != previousActor) {
            previousActor = actor;
            unawaited(push?.disconnect().catchError((Object _) {}));
          }
        });
      }
    } on Object {
      /* Messaging setup cannot prevent protected employee sign-in. */
    }
  }
  // Phone enrollment candidate: Android only, off unless the build opts in.
  EnrollmentController? enrollment;
  if (phoneEnrollment && gateway is SupabaseEmployeeGateway) {
    final client = gateway.client;
    enrollment = EnrollmentController(
      app: EnrollmentApp.employee,
      api: HttpEnrollmentApi(
        expectedApp: EnrollmentApp.employee,
        projectUrl: config.url,
        publishableKey: config.publishableKey,
      ),
      device: AndroidEnrollmentDevice('jentra.enrollment.employee'),
      store: SecureEnrollmentRecordStore('jentra.employee.enrollment.v1'),
      establish: (session) async {
        await client.auth.setSession(session.refreshToken);
        await controller.start();
      },
      signOut: controller.signOut,
    );
    var previousPhase = controller.phase;
    controller.addListener(() {
      final phase = controller.phase;
      if (phase == EmployeePhase.signedOut &&
          previousPhase != EmployeePhase.signedOut) {
        // Sign-out, expiry or revocation: a revoked phone returns to enrollment.
        unawaited(enrollment?.sessionEnded());
      }
      previousPhase = phase;
    });
  }
  controller.error = setupError;
  runApp(
    EmployeeApp(
      controller: controller,
      push: push,
      accountActions: accountActions,
      enrollment: enrollment == null
          ? null
          : MobileEnrollmentScreen(
              controller: enrollment,
              appName: 'Jentra Employee',
              departmentLabel: 'HR',
            ),
      mfaPanel: gateway is SupabaseEmployeeGateway
          ? EmployeeMfaPanel(
              gateway: SupabaseEmployeeMfaGateway(gateway.client),
              onVerified: controller.start,
            )
          : null,
      initialThemeMode: theme,
      initialLocale: locale,
      onPreferencesChanged: (theme, locale) async {
        await preferences?.setString('employee.theme', theme.name);
        await preferences?.setString('employee.language', locale.languageCode);
      },
    ),
  );
  if (gateway != null && enrollment == null) unawaited(controller.start());
  if (enrollment != null) {
    unawaited(enrollment.start());
  }
}
