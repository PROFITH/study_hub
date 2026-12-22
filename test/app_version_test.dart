import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_hub/app_version.dart';

void main() {
  test('the version on screen is that of pubspec.yaml', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    expect(line.replaceFirst('version:', '').trim().split('+').first, appVersion);
  });
}
