// Local demo target only. The release and development app entrypoints never
// import this file. All identities, pending commands and drafts live in memory.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:jentra_employee/src/data/employee_photo.dart';
import 'package:jentra_employee/src/data/employee_storage.dart';
import 'package:jentra_employee/src/employee_app.dart';
import 'package:jentra_employee/src/employee_controller.dart';

import 'support/employee_fixture.dart';
import 'support/employee_self_fixture.dart';

void main() => runApp(const EmployeeDemo());

class _NoPersonalPhotos implements EmployeePhotoPicker {
  @override
  Future<Uint8List?> choose() async => null;
}

class EmployeeDemo extends StatefulWidget {
  const EmployeeDemo({super.key});

  @override
  State<EmployeeDemo> createState() => _EmployeeDemoState();
}

class _EmployeeDemoState extends State<EmployeeDemo> {
  final account = FixtureGateway();
  late final EmployeeController controller;

  @override
  void initState() {
    super.initState();
    controller = EmployeeController(
      gateway: account,
      draftStore: EmployeeDraftStore(FixtureStore()),
      selfServiceGateway: SelfGateway(),
      photoPicker: _NoPersonalPhotos(),
      documentExporter: TestDocumentExporter()..cancelled = true,
    );
    unawaited(controller.start());
  }

  @override
  void dispose() {
    controller.dispose();
    unawaited(account.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: ColoredBox(
      color: const Color(0xff163c60),
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6, horizontal: 12),
              child: Text(
                'Employee demo · Synthetic data only',
                textAlign: TextAlign.center,
                style: TextStyle(
                  inherit: false,
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
            Expanded(
              child: EmployeeApp(
                controller: controller,
                enrollment: Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () => account.signIn('', ''),
                      child: const Text('Open demo employee'),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
