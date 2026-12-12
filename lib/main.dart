import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'hub_controller.dart';
import 'ui/home_page.dart';

/// Set by the release workflow from pubspec.yaml.
const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = HubController();
  runApp(StudyHubApp(controller: controller));
  _selfTestIfAsked();
  await controller.init();
}

/// With STUDY_HUB_SELFTEST=1 (the release workflow), the app writes «OK» to
/// STUDY_HUB_SELFTEST_FILE once it has drawn for a few seconds, and closes.
void _selfTestIfAsked() {
  final env = Platform.environment;
  if (env['STUDY_HUB_SELFTEST'] != '1') return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    Timer(const Duration(seconds: 5), () {
      final file = env['STUDY_HUB_SELFTEST_FILE'];
      if (file != null && file.isNotEmpty) File(file).writeAsStringSync('OK $appVersion\n');
      exit(0);
    });
  });
}

class StudyHubApp extends StatelessWidget {
  final HubController controller;
  const StudyHubApp({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'study_hub',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1F5F8B)), useMaterial3: true),
      home: HomePage(controller: controller),
    );
  }
}
