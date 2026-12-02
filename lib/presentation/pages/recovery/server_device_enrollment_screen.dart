import 'package:flutter/material.dart';
import '../../../application/config/app_config.dart';
import '../../../application/recovery/recovery_admin_client.dart';
import 'server_administration_form_screen.dart';
import 'server_administration_session.dart';

class ServerDeviceEnrollmentScreen extends StatelessWidget {
  const ServerDeviceEnrollmentScreen({
    super.key,
    this.client,
    this.mode,
    this.initialDestination,
    this.session,
  });
  final RecoveryAdminClient? client;
  final AppMode? mode;
  final String? initialDestination;
  final ServerAdministrationSession? session;

  @override
  Widget build(BuildContext context) => ServerAdministrationFormScreen(
    client: client,
    mode: mode,
    initialDestination: initialDestination,
    session: session,
    enrollment: true,
  );
}
