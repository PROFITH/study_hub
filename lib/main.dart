import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'app_version.dart';
import 'hub_controller.dart';
import 'ui/home_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = HubController();
  runApp(StudyHubApp(controller: controller));
  _selfTestIfAsked();
  await controller.init();
}

/// With STUDY_HUB_SELFTEST=1 (the release workflow), the app writes "OK" to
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
      builder: (context, child) => Stack(
        children: [
          child!,
          Positioned(
            left: 8,
            bottom: 2,
            child: IgnorePointer(
              child: Text(
                'study_hub $appVersion',
                key: const Key('app_version'),
                style: TextStyle(
                  fontSize: 10,
                  color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),
        ],
      ),
      home: HomePage(controller: controller),
    );
  }
}
