import 'package:flutter/material.dart';
import 'app_shell.dart';

/// Kept for backward compatibility only.
///
/// The permissions returned for a staff account belong to the admin app's
/// sub-account access (staff_app_access). They must NOT reduce the staff app:
/// every staff member gets the full app with Homework, Analysis and all other
/// modules, whatever permissions the admin app has granted them.
class RestrictedStaffShell extends StatelessWidget {
  const RestrictedStaffShell({super.key});

  @override
  Widget build(BuildContext context) => const AppShell();
}
