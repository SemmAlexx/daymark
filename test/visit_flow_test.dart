import 'dart:io';
import 'package:daymark/main.dart';
import 'package:daymark/repository.dart';
import 'package:daymark/report_pdf.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../test_support/visit_actions.dart' as flow;

void main() {
  sqfliteFfiInit();
  late Directory directory;
  late DaymarkRepository repository;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('daymark-visit-flow-');
    repository = await DaymarkRepository.open(
      factory: databaseFactoryFfiNoIsolate,
      path: '${directory.path}/flow.sqlite',
    );
    await repository.seed();
  });
  tearDown(() async {
    await repository.close();
    await directory.delete(recursive: true);
  });
  testWidgets(
    'narrow-screen visit workflow saves drafts and preserves sealed revisions',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(DaymarkApp(repository: repository));
      await tester.pumpAndSettle();
      await flow.tap(tester, find.text('Morrow House'));
      await flow.check(tester, 'access', 'okay');
      await flow.check(tester, 'workspace', 'followup');
      await tester.enterText(
        flow.field('Follow-up note: Workspace condition'),
        'A replacement door label was requested by the site contact.',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await flow.summary(
        tester,
        'Original synthetic handover recorded on this Android device.',
      );
      await flow.tap(tester, find.text('Save draft'));
      await flow.waitFor(
        tester,
        () => find.text('Draft saved on this device.').evaluate().isNotEmpty,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await flow.tap(tester, find.text('Morrow House'));
      for (final id in ['equipment', 'supplies', 'handover', 'followup']) {
        await flow.check(tester, id, 'okay');
      }
      await flow.tap(tester, find.text('Complete visit'));
      await flow.waitFor(
        tester,
        () => find.text('Completed report').evaluate().isNotEmpty,
      );
      final reports = await tester.runAsync(() => repository.reports());
      expect(reports, hasLength(1));
      await tester.runAsync(
        () => reportFile(repository, reports!.single, 'pdf'),
      );
      final revision = find.text('Start a new revision');
      await tester.scrollUntilVisible(
        revision,
        350,
        scrollable: find.byType(Scrollable).first,
      );
      await flow.tap(tester, revision);
      await tester.enterText(
        flow.field('Reason for revision'),
        'Contact clarified a follow-up during the original synthetic visit.',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await flow.tap(tester, find.text('New revision').last);
      await flow.summary(
        tester,
        'A separately corrected revision, keeping the original Android report intact.',
      );
      await flow.tap(tester, find.text('Complete visit'));
      await tester.pumpAndSettle();
      await flow.tap(tester, find.text('Reports').last);
      expect(find.textContaining('Revision 2'), findsOneWidget);
      await flow.tap(tester, find.text('Visits').last);
      await flow.tap(tester, find.text('Atelier 17'));
      await flow.check(tester, 'access', 'okay');
      await flow.summary(
        tester,
        'Saved before stopping Android; this draft must survive the real process restart.',
      );
      await flow.tap(tester, find.text('Save draft'));
      await flow.waitFor(
        tester,
        () => find.text('Draft saved on this device.').evaluate().isNotEmpty,
      );
      final finalReports = await tester.runAsync(() => repository.reports());
      expect(finalReports, hasLength(2));
      expect(
        finalReports!.firstWhere((r) => r.revision == 1).hash,
        reports!.single.hash,
      );
      final finalVisits = await tester.runAsync(() => repository.visits());
      expect(
        finalVisits!.firstWhere((v) => v.site == 'Atelier 17').status,
        'draft',
      );
      expect(tester.takeException(), isNull);
    },
  );
}
