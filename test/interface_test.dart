import 'dart:io';
import 'package:daymark/main.dart';
import 'package:daymark/repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late Directory directory;
  late DaymarkRepository repository;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('daymark-ui-');
    repository = await DaymarkRepository.open(
      factory: databaseFactoryFfiNoIsolate,
      path: '${directory.path}/ui.sqlite',
    );
    await repository.seed();
  });
  tearDown(() async {
    await repository.close();
    await directory.delete(recursive: true);
  });
  for (final width in [360.0, 390.0, 768.0]) {
    testWidgets('three navigation views fit width $width at text scale 1.3', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      await tester.pumpWidget(DaymarkApp(repository: repository));
      await tester.pumpAndSettle();
      expect(find.text('Your visits'), findsOneWidget);
      for (final label in ['Reports', 'Device', 'Visits']) {
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  }
  testWidgets('new visit form validates before creating a record', (
    tester,
  ) async {
    await tester.pumpWidget(DaymarkApp(repository: repository));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New visit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create visit'));
    await tester.pumpAndSettle();
    expect(await tester.runAsync(() => repository.visits()), hasLength(3));
    expect(find.textContaining('Site name needs'), findsOneWidget);
  });
}
