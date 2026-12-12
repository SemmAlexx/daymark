import 'dart:convert';
import 'package:daymark/domain.dart';
import 'package:daymark/main.dart' as app;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'actual Android process restart preserves native draft, sealed reports and cached PDF',
    (tester) async {
      const expected = String.fromEnvironment('DAYMARK_EXPECTED_REPORT_HASH');
      const pdfHash = String.fromEnvironment('DAYMARK_EXPECTED_PDF_HASH');
      expect(expected.length, 64);
      expect(pdfHash.length, 64);
      await app.main();
      await tester.pumpAndSettle();
      for (
        var i = 0;
        i < 60 && find.byType(app.HomePage).evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      final repository = tester
          .widget<app.HomePage>(find.byType(app.HomePage))
          .repository;
      final visits = await repository.visits(),
          reports = await repository.reports();
      final draft = visits.firstWhere((v) => v.site == 'Atelier 17');
      final first = reports.firstWhere((r) => r.revision == 1);
      final checks = <String>[];
      void verify(String name, bool condition) {
        expect(condition, isTrue, reason: name);
        checks.add(name);
      }

      verify(
        'draft_survives_actual_android_force_stop_and_relaunch',
        draft.status == 'draft' &&
            draft.draft['summary'] ==
                'Saved before stopping Android; this draft must survive the real process restart.',
      );
      verify(
        'original_completed_payload_matches_pre_restart_digest',
        first.hash == expected && fingerprint(first.payload) == expected,
      );
      verify(
        'cached_pdf_bytes_match_pre_restart_digest',
        bytesFingerprint((await repository.cachedExport(first.id, 'pdf'))!) ==
            pdfHash,
      );
      verify(
        'separate_revision_receipts_survive_android_restart',
        reports.length == 2 &&
            reports.every(
              (r) => r.state == 'sent' && r.receipt!['sha256'] == r.hash,
            ),
      );
      await tester.tap(find.text('Device').last);
      await tester.pumpAndSettle();
      verify(
        'pairing_token_is_not_persisted_or_implicitly_reconnected',
        find.text('Local reference API').evaluate().isNotEmpty &&
            find.text('Reference API paired').evaluate().isEmpty,
      );
      final snapshot = await repository.snapshot();
      verify(
        'restored_device_export_contains_no_pairing_credentials',
        !jsonEncode(snapshot).contains('DAYMARK_TEST_TOKEN') &&
            !snapshot.containsKey('token'),
      );
      binding.reportData ??= {};
      binding.reportData!['restart'] = {
        'actualAndroidProcessRestart': true,
        'checkCount': checks.length,
        'checks': checks,
        'firstReportHash': first.hash,
        'firstPdfSha256': pdfHash,
        'workspace': snapshot,
      };
    },
  );
}
