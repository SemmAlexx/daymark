import 'dart:convert';
import 'package:daymark/domain.dart';
import 'package:daymark/main.dart' as app;
import 'package:daymark/report_pdf.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';

Future<void> waitFor(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 80; i++) {
    await tester.pump(const Duration(milliseconds: 150));
    if (condition()) return;
  }
  fail('Expected native UI state did not arrive.');
}

Finder field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);
Future<void> tap(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    final scrollable = find.byType(Scrollable).first;
    // Visits are lazily built; return to the top before looking below the fold.
    await tester.drag(scrollable, const Offset(0, 2500));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(finder, 250, scrollable: scrollable);
  }
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> summary(WidgetTester tester, String value) async {
  final f = field('Visit summary');
  await tester.scrollUntilVisible(
    f,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.enterText(f, value);
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
}

Future<void> check(WidgetTester tester, String id, String outcome) async {
  final f = find.byKey(ValueKey('${id}_$outcome'));
  await tester.scrollUntilVisible(
    f,
    260,
    scrollable: find.byType(Scrollable).first,
  );
  await tap(tester, f);
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'actual Android offline visit, immutable report, PDF, lost acknowledgement and revision',
    (tester) async {
      const token = String.fromEnvironment('DAYMARK_TEST_TOKEN');
      const base = String.fromEnvironment(
        'DAYMARK_TEST_URL',
        defaultValue: 'http://10.0.2.2:8965',
      );
      expect(token.length, greaterThan(20));
      final checks = <String>[];
      void verified(String name, bool condition) {
        expect(condition, isTrue, reason: name);
        checks.add(name);
      }

      await app.main();
      await tester.pumpAndSettle();
      await waitFor(
        tester,
        () => find.text('Your visits').evaluate().isNotEmpty,
      );
      final repository = tester
          .widget<app.HomePage>(find.byType(app.HomePage))
          .repository;
      verified(
        'native_sqlite_workspace_starts_offline',
        await repository.offline() && (await repository.visits()).length == 3,
      );
      await tap(tester, find.text('Morrow House'));
      await check(tester, 'access', 'okay');
      await check(tester, 'workspace', 'followup');
      await tester.enterText(
        field('Follow-up note: Workspace condition'),
        'A replacement door label was requested by the site contact.',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await summary(
        tester,
        'Original synthetic handover recorded on this Android device.',
      );
      await tap(tester, find.text('Save draft'));
      await waitFor(
        tester,
        () => find.text('Draft saved on this device.').evaluate().isNotEmpty,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      final draft = (await repository.visits()).firstWhere(
        (v) => v.site == 'Morrow House',
      );
      verified(
        'ui_draft_is_committed_to_native_sqlite',
        draft.status == 'draft' && draft.answered == 2,
      );
      await tap(tester, find.text('Morrow House'));
      for (final id in ['equipment', 'supplies', 'handover', 'followup']) {
        await check(tester, id, 'okay');
      }
      await tap(tester, find.text('Complete visit'));
      await waitFor(
        tester,
        () => find.text('Completed report').evaluate().isNotEmpty,
      );
      final first = (await repository.reports()).single;
      verified(
        'ui_completion_creates_one_immutable_revision',
        first.state == 'pending' &&
            first.revision == 1 &&
            fingerprint(first.payload) == first.hash,
      );
      final pdf = await reportFile(repository, first, 'pdf');
      verified(
        'actual_android_pdf_bytes_are_generated_and_cached',
        ascii.decode(pdf.take(5).toList()) == '%PDF-' &&
            (await repository.cachedExport(first.id, 'pdf'))!.length ==
                pdf.length,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap(tester, find.text('Device').last);
      await tap(tester, find.byType(Switch));
      await waitFor(
        tester,
        () => tester.widget<Switch>(find.byType(Switch)).value == false,
      );
      await tap(tester, find.text('Pair').last);
      await tester.enterText(field('Reference URL'), base);
      await tester.enterText(field('Pairing token'), token);
      FocusManager.instance.primaryFocus?.unfocus();
      await tap(tester, find.text('Pair').last);
      await waitFor(
        tester,
        () => find.text('Reference API paired').evaluate().isNotEmpty,
      );
      verified(
        'native_ui_pairs_the_actual_owned_python_api',
        find.text('Reference API paired').evaluate().isNotEmpty,
      );
      final fault = await http.post(
        Uri.parse('$base/v1/rehearsal'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({'fault': 'lost_ack'}),
      );
      expect(fault.statusCode, 200);
      await tap(tester, find.text('Reports').last);
      await tap(tester, find.textContaining('Sync now').last);
      await waitFor(
        tester,
        () => find.textContaining('0 reports received').evaluate().isNotEmpty,
      );
      final waiting = (await repository.reports()).single;
      final committed = await http.get(
        Uri.parse('$base/v1/receipts/${first.id}'),
        headers: {'Authorization': 'Bearer $token'},
      );
      verified(
        'lost_ack_commits_remotely_but_stays_queued_on_android',
        waiting.state == 'pending' &&
            waiting.attempts == 1 &&
            committed.statusCode == 200 &&
            jsonDecode(committed.body)['sha256'] == first.hash,
      );
      await tap(tester, find.textContaining('Sync now').last);
      await waitFor(
        tester,
        () => find.textContaining('1 report received').evaluate().isNotEmpty,
      );
      final sent = (await repository.reports()).single;
      verified(
        'second_sync_reads_receipt_without_a_second_upload',
        sent.state == 'sent' &&
            sent.attempts == 1 &&
            sent.receipt!['sha256'] == first.hash,
      );
      await tap(tester, find.text('Morrow House'));
      final revisionButton = find.text('Start a new revision');
      await tester.scrollUntilVisible(
        revisionButton,
        350,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(tester, revisionButton);
      await tester.enterText(
        field('Reason for revision'),
        'Contact clarified a follow-up during the original synthetic visit.',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tap(tester, find.text('New revision').last);
      await summary(
        tester,
        'A separately corrected revision, keeping the original Android report intact.',
      );
      await tap(tester, find.text('Complete visit'));
      await waitFor(
        tester,
        () => find.textContaining('Revision 2').evaluate().isNotEmpty,
      );
      final revisions = await repository.reports();
      verified(
        'ui_revision_preserves_the_first_sealed_body_and_pdf',
        revisions.length == 2 &&
            revisions.firstWhere((r) => r.id == first.id).hash == first.hash &&
            bytesFingerprint(
                  (await repository.cachedExport(first.id, 'pdf'))!,
                ) ==
                bytesFingerprint(pdf),
      );
      await tap(tester, find.textContaining('Sync now').last);
      await waitFor(
        tester,
        () => find.textContaining('1 report received').evaluate().isNotEmpty,
      );
      verified(
        'separate_revision_has_its_own_verified_receipt',
        (await repository.reports()).every((r) => r.state == 'sent'),
      );
      await tap(tester, find.text('Visits').last);
      await tap(tester, find.text('Atelier 17'));
      await check(tester, 'access', 'okay');
      await summary(
        tester,
        'Saved before stopping Android; this draft must survive the real process restart.',
      );
      await tap(tester, find.text('Save draft'));
      await waitFor(
        tester,
        () => find.text('Draft saved on this device.').evaluate().isNotEmpty,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      verified(
        'second_visit_draft_is_committed_before_process_restart',
        (await repository.visits())
                .firstWhere((v) => v.site == 'Atelier 17')
                .status ==
            'draft',
      );
      final snapshot = await repository.snapshot();
      verified(
        'device_export_excludes_the_pairing_token',
        !jsonEncode(snapshot).contains(token),
      );
      await binding.convertFlutterSurfaceToImage();
      await tester.pumpAndSettle();
      await binding.takeScreenshot('android-visits');
      await tap(tester, find.text('Reports').last);
      await tester.pumpAndSettle();
      await binding.takeScreenshot('android-reports');
      await tap(tester, find.text('Morrow House').first);
      await tester.pumpAndSettle();
      await binding.takeScreenshot('android-completed-report');
      binding.reportData ??= {};
      binding.reportData!['native'] = {
        'actualAndroid': true,
        'actualNativeSQLite': true,
        'actualHttp': true,
        'checkCount': checks.length,
        'checks': checks,
        'firstReportId': first.id,
        'firstReportHash': first.hash,
        'firstPdfSha256': bytesFingerprint(pdf),
        'pdfBase64': base64Encode(pdf),
        'workspace': snapshot,
        'tokenExported': false,
      };
    },
  );
}
