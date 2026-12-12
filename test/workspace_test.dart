import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:daymark/domain.dart';
import 'package:daymark/repository.dart';
import 'package:daymark/report_pdf.dart';
import 'package:daymark/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Map<String, dynamic> finishedDraft() {
  final d = blankDraft();
  d['summary'] =
      'Original synthetic service visit completed. One follow-up was recorded.';
  for (final c in d['checks'] as List) {
    c['outcome'] = 'okay';
  }
  return d;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory directory;
  late DaymarkRepository repository;
  late String path;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('daymark-unit-');
    path = '${directory.path}/workspace.sqlite';
    repository = await DaymarkRepository.open(
      factory: databaseFactoryFfiNoIsolate,
      path: path,
    );
  });
  tearDown(() async {
    await repository.close();
    await directory.delete(recursive: true);
  });
  test(
    'new workspaces default to offline without any connection token',
    () async {
      expect(await repository.offline(), isTrue);
      expect((await repository.snapshot()).keys, isNot(contains('token')));
    },
  );
  test('draft and completion survive actual SQLite close and reopen', () async {
    var visit = await repository.create('Morrow House', 'Jamie', today());
    final draft = finishedDraft();
    visit = await repository.save(visit, draft);
    await repository.close();
    repository = await DaymarkRepository.open(
      factory: databaseFactoryFfiNoIsolate,
      path: path,
    );
    final restored = (await repository.visits()).single;
    expect(restored.draft, draft);
    expect(restored.status, 'draft');
    final report = await repository.complete(restored, draft);
    await repository.close();
    repository = await DaymarkRepository.open(
      factory: databaseFactoryFfiNoIsolate,
      path: path,
    );
    expect((await repository.reports()).single.hash, report.hash);
    expect((await repository.visits()).single.status, 'complete');
  });
  test('a stale editor cannot overwrite a newer saved draft', () async {
    final original = await repository.create('Atelier 17', 'Alex', today());
    final saved = await repository.save(original, finishedDraft());
    await expectLater(
      repository.save(original, blankDraft()),
      throwsStateError,
    );
    expect((await repository.visits()).single.version, saved.version);
  });
  test(
    'invalid completion creates neither a report nor a partial state',
    () async {
      final visit = await repository.create('Harbour Annex', 'Taylor', today());
      await expectLater(
        repository.complete(visit, blankDraft()),
        throwsFormatException,
      );
      expect(await repository.reports(), isEmpty);
      expect((await repository.visits()).single.status, 'scheduled');
    },
  );
  test(
    'completion is atomic and cannot be repeated with an old editor',
    () async {
      final visit = await repository.create('Morrow House', 'Jamie', today());
      final report = await repository.complete(visit, finishedDraft());
      await expectLater(
        repository.complete(visit, finishedDraft()),
        throwsStateError,
      );
      expect((await repository.reports()).single.id, report.id);
    },
  );
  test(
    'a new revision preserves the original sealed payload and bytes',
    () async {
      final visit = await repository.create('Morrow House', 'Jamie', today());
      final first = await repository.complete(visit, finishedDraft());
      final originalBytes = await reportFile(repository, first, 'json');
      final current = (await repository.visits()).single;
      final next = await repository.revise(
        current,
        'Contact clarified the original handover.',
      );
      final changed = finishedDraft();
      changed['summary'] =
          'A separate corrected revision, without overwriting the first report.';
      final second = await repository.complete(next, changed);
      final reports = await repository.reports();
      expect(reports, hasLength(2));
      expect(second.revision, 2);
      expect(reports.firstWhere((r) => r.id == first.id).hash, first.hash);
      expect(await reportFile(repository, first, 'json'), originalBytes);
    },
  );
  test(
    'a stale revision request cannot fork the same completed revision',
    () async {
      final v = await repository.create('Morrow House', 'Jamie', today());
      await repository.complete(v, finishedDraft());
      final done = (await repository.visits()).single;
      await repository.revise(done, 'Recorded an original correction reason.');
      await expectLater(
        repository.revise(done, 'A stale competing revision request.'),
        throwsStateError,
      );
    },
  );
  test('a mismatched reference receipt cannot mark a report sent', () async {
    final v = await repository.create('Morrow House', 'Jamie', today());
    final r = await repository.complete(v, finishedDraft());
    await expectLater(
      repository.acknowledge(r, {
        'reportId': r.id,
        'sha256': 'wrong',
        'receivedAt': utcNow(),
        'serverId': 'owned',
      }),
      throwsStateError,
    );
    expect((await repository.reports()).single.state, 'pending');
  });
  test('an altered sealed payload is detected on read', () async {
    final v = await repository.create('Morrow House', 'Jamie', today());
    final r = await repository.complete(v, finishedDraft());
    final p = cloneMap(r.payload);
    p['summary'] = 'An unexpected altered summary.';
    await repository.db!.update('reports', {'payload': canonical(p)});
    await expectLater(repository.reports(), throwsStateError);
  });
  test('corrupted export bytes are refused', () async {
    final v = await repository.create('Morrow House', 'Jamie', today());
    final r = await repository.complete(v, finishedDraft());
    await repository.keepExport(r.id, 'json', Uint8List.fromList([1, 2, 3]));
    await repository.db!.update('exports', {
      'bytes': Uint8List.fromList([7, 8, 9]),
    });
    await expectLater(repository.cachedExport(r.id, 'json'), throwsStateError);
  });
  test('the PDF is real, multi-page capable and cached immutably', () async {
    final v = await repository.create(
      'Morrow House — original synthetic site',
      'Jamie',
      today(),
    );
    final draft = finishedDraft();
    draft['summary'] = List.filled(
      15,
      'The original synthetic service observations are retained. ',
    ).join();
    final r = await repository.complete(v, draft);
    final bytes = await reportFile(repository, r, 'pdf');
    expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
    expect(bytes.length, greaterThan(3000));
    expect(await reportFile(repository, r, 'pdf'), bytes);
  });
  for (final invalid in ['2026-02-30', '2026-1-1', 'not-a-date']) {
    test('invalid calendar date is rejected: $invalid', () async {
      await expectLater(
        repository.create('Valid site', '', invalid),
        throwsFormatException,
      );
      expect(await repository.visits(), isEmpty);
    });
  }
  test('follow-up outcomes require useful notes', () {
    final d = finishedDraft();
    d['checks'][0]['outcome'] = 'followup';
    expect(() => validateDraft(d, complete: true), throwsFormatException);
    d['checks'][0]['note'] = 'A replacement access badge is needed.';
    expect(() => validateDraft(d, complete: true), returnsNormally);
  });
  test('duplicate or unknown checklist entries are refused', () {
    final d = finishedDraft();
    d['checks'][1]['id'] = 'access';
    expect(() => validateDraft(d, complete: true), throwsFormatException);
  });
  test('an empty visit summary cannot become a sealed report', () {
    final d = finishedDraft();
    d['summary'] = 'short';
    expect(() => validateDraft(d, complete: true), throwsFormatException);
  });
  test('canonical digests are insensitive to map insertion order', () {
    expect(
      fingerprint({
        'b': 2,
        'a': {'z': 'é', 'a': 1},
      }),
      fingerprint({
        'a': {'a': 1, 'z': 'é'},
        'b': 2,
      }),
    );
  });
  for (final url in [
    'https://remote.example',
    'http://user:pass@127.0.0.1:8960',
    'http://10.0.2.2:8960/private',
    'http://127.0.0.1:8960?token=x',
  ]) {
    test('reference endpoint refuses $url', () {
      expect(() => referenceEndpoint(url), throwsFormatException);
    });
  }
  test('offline mode makes no pairing or synchronization requests', () async {
    var calls = 0;
    final sync = ReportSync(
      repository,
      client: MockClient((_) async {
        calls++;
        return http.Response('{}', 500);
      }),
    );
    await expectLater(
      sync.connect('http://127.0.0.1:8960', 'synthetic-test-pairing-only'),
      throwsStateError,
    );
    await expectLater(sync.sync(), throwsStateError);
    expect(calls, 0);
    sync.dispose();
  });
  test(
    'lost acknowledgement is recovered by GET without a second upload',
    () async {
      final v = await repository.create('Morrow House', 'Jamie', today());
      final r = await repository.complete(v, finishedDraft());
      await repository.setOffline(false);
      var committed = false, uploads = 0;
      final receipt = {
        'reportId': r.id,
        'sha256': r.hash,
        'receivedAt': utcNow(),
        'serverId': 'unit-reference',
      };
      final sync = ReportSync(
        repository,
        client: MockClient((req) async {
          if (req.url.path == '/v1/ping') {
            return http.Response(
              jsonEncode({
                'contract': 'daymark-reference-v1',
                'serverId': 'unit-reference',
              }),
              200,
            );
          }
          if (req.method == 'PUT') {
            uploads++;
            committed = true;
            return http.Response('{}', 504);
          }
          return http.Response(
            committed ? jsonEncode(receipt) : '{}',
            committed ? 200 : 404,
          );
        }),
      );
      await sync.connect(
        'http://127.0.0.1:8960',
        'synthetic-test-pairing-only',
      );
      expect(await sync.sync(), 0);
      expect((await repository.reports()).single.state, 'pending');
      expect(await sync.sync(), 1);
      expect(uploads, 1);
      expect((await repository.reports()).single.attempts, 1);
      sync.dispose();
    },
  );
  test(
    'wrong receipt payload stays queued rather than inventing success',
    () async {
      final v = await repository.create('Morrow House', 'Jamie', today());
      final r = await repository.complete(v, finishedDraft());
      await repository.setOffline(false);
      final sync = ReportSync(
        repository,
        client: MockClient(
          (req) async => http.Response(
            jsonEncode(
              req.url.path == '/v1/ping'
                  ? {
                      'contract': 'daymark-reference-v1',
                      'serverId': 'unit-reference',
                    }
                  : {
                      'reportId': r.id,
                      'sha256': 'wrong',
                      'receivedAt': utcNow(),
                      'serverId': 'unit-reference',
                    },
            ),
            200,
          ),
        ),
      );
      await sync.connect(
        'http://127.0.0.1:8960',
        'synthetic-test-pairing-only',
      );
      expect(await sync.sync(), 0);
      expect((await repository.reports()).single.state, 'pending');
      sync.dispose();
    },
  );
}
