import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_hub/study/study_editor.dart';

void main() {
  final original = File('assets/studies/run4health.yaml').readAsStringSync();

  test('edits keep the comments and the result still loads', () {
    final e = StudyEditor(original);
    e.set(['tools'], ['lpt', 'omgui']);
    e.set(['slots', 'ax3_wd', 'sampling_hz'], 50);
    e.set(['sensor_log', 'initialized'], 'sl_initialized');
    e.set(
      ['links'],
      [
        {'label': 'SENS web app', 'url': 'https://app.sens.dk'},
        {'label': 'Protocol', 'url': 'https://example.org/p'},
      ],
    );
    final (cfg, error) = e.validate();
    expect(error, isNull);
    expect(cfg!.tools, ['lpt', 'omgui']);
    expect(cfg.slots['ax3_wd']!.samplingHz, 50);
    expect(cfg.sensorLog!.initializedField, 'sl_initialized');
    expect(cfg.links, hasLength(2));
    expect(e.toString(), contains('# Free-living units are handed out on Day 0'));
    expect(e.toString(), contains('# RUN4HEALTH configuration for study_hub.'));
  });

  test('slots and visits are added, moved and removed', () {
    final e = StudyEditor(original);
    e.addSlot('gt3x_hip', device: 'ActiGraph GT3X', site: 'hip');
    e.set(['slots', 'gt3x_hip', 'redcap'], {'sl_device': 10, 'sl_location': 7});
    e.addVisit(code: 'D15', label: 'Day 15', kind: 'lab');
    e.set(['visits', 3, 'slots'], ['gt3x_hip', 'ax3_wd']);
    e.moveVisit(3, 0);
    e.removeSlot('ax3_wd');
    final (cfg, error) = e.validate();
    expect(error, isNull);
    expect(cfg!.visits.map((v) => v.code), ['D15', 'D0', 'FL', 'D8']);
    expect(cfg.visits.first.slots, ['gt3x_hip']);
    expect(cfg.visits[1].slots.contains('ax3_wd'), isFalse);
    expect(cfg.slots['gt3x_hip']!.redcapValues, {'sl_device': '10', 'sl_location': '7'});
    e.removeVisit(0);
    expect(e.validate().$1!.visits, hasLength(3));
  });

  test('an empty value removes the key; a broken file says why', () {
    final e = StudyEditor(original);
    e.set(['server_root'], '');
    expect(e.validate().$1!.serverRoot, isNull);
    e.set(['visits', 0, 'slots'], ['nope']);
    expect(e.validate().$2, contains('nope'));
  });

  test('administrator PIN', () {
    final e = StudyEditor(original);
    expect(e.hasAdminPin, isFalse);
    expect(e.checkPin('anything'), isTrue);
    e.setAdminPin('2468');
    expect(e.hasAdminPin, isTrue);
    expect(e.checkPin('2468'), isTrue);
    expect(e.checkPin('1357'), isFalse);
    expect(e.toString(), isNot(contains('2468')));
    expect(e.validate().$2, isNull);
  });

  test('numbers typed by hand', () {
    expect(StudyEditor.parseNumber('12,5'), 12.5);
    expect(StudyEditor.parseNumber('100'), 100);
    expect(StudyEditor.parseNumber('100') is int, isTrue);
    expect(StudyEditor.parseNumber(''), isNull);
    expect(StudyEditor.parseNumber('x'), isNull);
  });

  test('a new study starts from a template that loads', () {
    final e = StudyEditor(newStudyTemplate(study: 'WEARGAP', prefix: 'WG'));
    final (cfg, error) = e.validate();
    expect(error, isNull);
    expect(cfg!.formatId(1), 'WG001');
    expect(cfg.sessionsRoot, contains(r'\Desktop\WEARGAP\data'));
  });
}
