import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:jentra_platform/jentra_field_sales_platform.dart';
import 'package:jentra_platform/field_confirmation.dart';
import 'package:jentra_platform/mobile_enrollment.dart';

import 'src/data/device_location.dart';
import 'src/data/sales_gateway.dart';
import 'src/data/sales_store_factory.dart';
import 'src/sales_app.dart';
import 'src/sales_configuration.dart';
import 'src/sales_controller.dart';
import 'src/field_sales_controller.dart';
import 'src/confirmation_controller.dart';
import 'src/ui/customer_confirmation.dart';
import 'src/delivery_confirmation_controller.dart';
import 'src/ui/delivery_confirmation.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Keep the browser semantics tree available for keyboards and assistive tools.
  SemanticsBinding.instance.ensureSemantics();
  const configuration = SalesConfiguration.fromEnvironment();
  final url = configuration.url;
  final key = configuration.publishableKey;
  const enableCandidate = bool.fromEnvironment('FIELD_SALES_CANDIDATE_ENABLED');
  final confirmationLink = captureFieldConfirmationLink();
  if (confirmationLink.present) {
    const enableConfirmation = bool.fromEnvironment(
      'FIELD_SALES_EMAIL_CONFIRMATION_ENABLED',
    );
    final recipientClient =
        enableCandidate &&
            enableConfirmation &&
            (!confirmationLink.delivery ||
                const bool.fromEnvironment(
                  'FIELD_SALES_DELIVERY_CONFIRMATION_ENABLED',
                )) &&
            configuration.isValid
        ? SupabaseClient(
            url,
            key,
            authOptions: const AuthClientOptions(autoRefreshToken: false),
          )
        : null;
    if (confirmationLink.delivery) {
      runApp(
        CustomerDeliveryApp(
          DeliveryConfirmationController(
            token: confirmationLink.token,
            gateway: recipientClient == null
                ? null
                : SupabaseFieldDeliveryGateway(recipientClient),
          ),
        ),
      );
      return;
    }
    runApp(
      CustomerConfirmationApp(
        ConfirmationController(
          token: confirmationLink.token,
          gateway: recipientClient == null
              ? null
              : SupabaseFieldConfirmationGateway(recipientClient),
        ),
      ),
    );
    return;
  }
  final store = createSalesStore(projectUrl: configuration.storageProjectUrl);
  final client = configuration.isValid
      ? SupabaseClient(
          url,
          key,
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        )
      : null;
  final account = client == null
      ? null
      : SupabaseSalesAccountGateway(client, enableCandidate: enableCandidate);
  final controller = SalesController(
    store: store,
    account: account,
    field: enableCandidate && client != null
        ? FieldSalesController(
            gateway: SupabaseFieldSalesGateway(client),
            store: store,
            authChanges: client.auth.onAuthStateChange.map(
              (event) => event.session?.user.id,
            ),
            // Read once, only when the rep adds a location to a visit.
            locate: deviceLocation(),
          )
        : null,
  );
  // Phone enrollment candidate: Android only, and only with Field Sales on.
  EnrollmentController? enrollment;
  if (mobileEnrollmentCandidateEnabled &&
      enableCandidate &&
      client != null &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android) {
    enrollment = EnrollmentController(
      app: EnrollmentApp.sales,
      api: HttpEnrollmentApi(
        expectedApp: EnrollmentApp.sales,
        projectUrl: url,
        publishableKey: key,
      ),
      device: AndroidEnrollmentDevice('jentra.enrollment.sales'),
      store: SecureEnrollmentRecordStore('jentra.sales.enrollment.v1'),
      establish: (session) async {
        await client.auth.setSession(session.refreshToken);
        try {
          await controller.openEnrolled();
        } on Object {
          await controller.leave();
          throw const EnrollmentFailure('WORKSPACE_UNAVAILABLE');
        }
      },
      signOut: controller.leave,
    );
    var wasOpen = false;
    controller.addListener(() {
      final open = controller.field?.isOpen == true;
      // Leave, lease expiry or revocation: a revoked phone returns to enrollment.
      if (wasOpen && !open) unawaited(enrollment?.sessionEnded());
      wasOpen = open;
    });
    unawaited(enrollment.start());
  }
  runApp(
    SalesApp(
      controller: controller,
      enrollment: enrollment == null
          ? null
          : MobileEnrollmentScreen(
              controller: enrollment,
              appName: 'Jentra Sales',
              departmentLabel: 'Sales',
            ),
    ),
  );
}
