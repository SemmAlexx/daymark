import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'domain.dart';

class DaymarkRepository {
  final Database? db;
  final bool readOnly;
  final Map<String, dynamic>? recorded;
  DaymarkRepository._(this.db, this.readOnly, this.recorded);
  static Future<DaymarkRepository> open({
    DatabaseFactory? factory,
    String? path,
    bool readOnly = false,
  }) async {
    if (readOnly) {
      final j =
          jsonDecode(await rootBundle.loadString('assets/evidence.json'))
              as Map<String, dynamic>;
      if (j['readOnly'] != true) {
        throw StateError('Recorded Android evidence is required.');
      }
      return DaymarkRepository._(null, true, j);
    }
    final f = factory ?? databaseFactory;
    final location =
        path ?? p.join(await f.getDatabasesPath(), 'daymark.sqlite');
    final db = await f.openDatabase(
      location,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (d) async {
          await d.execute('PRAGMA foreign_keys=ON');
          await d.rawQuery('PRAGMA journal_mode=WAL');
          await d.execute('PRAGMA synchronous=FULL');
        },
        onCreate: (d, _) async {
          await d.execute(
            'CREATE TABLE visits(id TEXT PRIMARY KEY,site TEXT,contact TEXT,date TEXT,status TEXT,revision INTEGER,version INTEGER,draft TEXT)',
          );
          await d.execute(
            'CREATE TABLE reports(id TEXT PRIMARY KEY,visitId TEXT NOT NULL REFERENCES visits(id),revision INTEGER,payload TEXT,hash TEXT,state TEXT,error TEXT,attempts INTEGER,receipt TEXT,UNIQUE(visitId,revision))',
          );
          await d.execute(
            'CREATE TABLE exports(reportId TEXT,format TEXT,bytes BLOB,hash TEXT,PRIMARY KEY(reportId,format),FOREIGN KEY(reportId) REFERENCES reports(id))',
          );
          await d.execute(
            'CREATE TABLE journal(id INTEGER PRIMARY KEY AUTOINCREMENT,visitId TEXT,event TEXT,detail TEXT,at TEXT)',
          );
          await d.execute(
            'CREATE TABLE settings(key TEXT PRIMARY KEY,value TEXT)',
          );
          await d.insert('settings', {'key': 'offline', 'value': 'true'});
        },
      ),
    );
    return DaymarkRepository._(db, false, null);
  }

  void writable() {
    if (readOnly) {
      throw StateError('This viewer contains recorded Android evidence.');
    }
  }

  Future<void> close() async => db?.close();
  Future<List<Visit>> visits() async {
    final rows = readOnly
        ? (recorded!['visits'] as List).cast<Map<String, dynamic>>()
        : await db!.query('visits', orderBy: 'date,site');
    return rows.map(Visit.fromJson).toList();
  }

  Future<List<VisitReport>> reports() async {
    final rows = readOnly
        ? (recorded!['reports'] as List).cast<Map<String, dynamic>>()
        : await db!.query('reports', orderBy: 'rowid DESC');
    final reports = rows.map(VisitReport.fromJson).toList();
    for (final report in reports) {
      if (fingerprint(report.payload) != report.hash ||
          report.payload['reportId'] != report.id) {
        throw StateError('Stored report failed its integrity check.');
      }
    }
    return reports;
  }

  Future<List<Map<String, dynamic>>> journal() async => readOnly
      ? (recorded!['journal'] as List).cast<Map<String, dynamic>>()
      : db!.query('journal', orderBy: 'id DESC', limit: 300);
  Future<bool> offline() async => readOnly
      ? (recorded!['offline'] as bool? ?? true)
      : (await db!.query(
              'settings',
              where: 'key=?',
              whereArgs: ['offline'],
            )).first['value'] ==
            'true';
  Future<void> setOffline(bool value) async {
    writable();
    await db!.update(
      'settings',
      {'value': '$value'},
      where: 'key=?',
      whereArgs: ['offline'],
    );
  }

  Future<void> log(
    DatabaseExecutor tx,
    String id,
    String event,
    String detail,
  ) async {
    await tx.insert('journal', {
      'visitId': id,
      'event': event,
      'detail': detail,
      'at': utcNow(),
    });
  }

  Future<Visit> create(String site, String contact, String date) async {
    writable();
    site = bounded(site, 'Site name', 3, 100);
    if (contact.length > 100) {
      throw const FormatException('Contact is limited to 100 characters.');
    }
    validDate(date);
    final id = newId();
    await db!.transaction((tx) async {
      final count = Sqflite.firstIntValue(
        await tx.rawQuery('SELECT count(*) FROM visits'),
      )!;
      if (count >= 200) {
        throw StateError('This release supports 200 local visits.');
      }
      await tx.insert('visits', {
        'id': id,
        'site': site,
        'contact': contact.trim(),
        'date': date,
        'status': 'scheduled',
        'revision': 1,
        'version': 1,
        'draft': canonical(blankDraft()),
      });
      await log(tx, id, 'created', 'Visit stored on this device.');
    });
    return (await visits()).firstWhere((v) => v.id == id);
  }

  Future<void> seed() async {
    if ((await visits()).isNotEmpty) return;
    for (final item in [
      ('Morrow House', 'Jamie Lee'),
      ('Atelier 17', 'Alex Green'),
      ('Harbour Annex', 'Taylor Quinn'),
    ]) {
      await create(item.$1, item.$2, today());
    }
  }

  Future<Visit> save(Visit expected, Map<String, dynamic> draft) async {
    writable();
    validateDraft(draft);
    await db!.transaction((tx) async {
      final updated = await tx.update(
        'visits',
        {
          'draft': canonical(draft),
          'status': 'draft',
          'version': expected.version + 1,
        },
        where: 'id=? AND version=? AND status!=?',
        whereArgs: [expected.id, expected.version, 'complete'],
      );
      if (updated != 1) {
        throw StateError('This visit changed. Reload before saving.');
      }
      await log(
        tx,
        expected.id,
        'draft_saved',
        'Revision ${expected.revision} saved on this device.',
      );
    });
    return (await visits()).firstWhere((v) => v.id == expected.id);
  }

  Future<VisitReport> complete(
    Visit expected,
    Map<String, dynamic> draft,
  ) async {
    writable();
    validateDraft(draft, complete: true);
    final id = newId();
    final payload = <String, dynamic>{
      'contract': 'daymark-visit-v1',
      'reportId': id,
      'visitId': expected.id,
      'revision': expected.revision,
      'site': expected.site,
      'contact': expected.contact,
      'date': expected.date,
      'completedAt': utcNow(),
      'summary': (draft['summary'] as String).trim(),
      'checks': cloneMap(draft)['checks'],
    };
    final body = canonical(payload);
    if (utf8.encode(body).length > 32768) {
      throw const FormatException('Report exceeds 32 KiB.');
    }
    await db!.transaction((tx) async {
      final count = Sqflite.firstIntValue(
        await tx.rawQuery('SELECT count(*) FROM reports'),
      )!;
      if (count >= 400) {
        throw StateError('This release supports 400 immutable reports.');
      }
      final updated = await tx.update(
        'visits',
        {
          'draft': canonical(draft),
          'status': 'complete',
          'version': expected.version + 1,
        },
        where: 'id=? AND version=? AND status!=?',
        whereArgs: [expected.id, expected.version, 'complete'],
      );
      if (updated != 1) {
        throw StateError(
          'This visit changed or is already complete. Reload it.',
        );
      }
      await tx.insert('reports', {
        'id': id,
        'visitId': expected.id,
        'revision': expected.revision,
        'payload': body,
        'hash': fingerprint(payload),
        'state': 'pending',
        'error': '',
        'attempts': 0,
        'receipt': null,
      });
      await log(
        tx,
        expected.id,
        'completed',
        'Immutable report revision ${expected.revision} queued locally.',
      );
    });
    return (await reports()).firstWhere((r) => r.id == id);
  }

  Future<Visit> revise(Visit expected, String reason) async {
    writable();
    reason = bounded(reason, 'Revision reason', 8, 300);
    await db!.transaction((tx) async {
      final updated = await tx.update(
        'visits',
        {
          'status': 'draft',
          'revision': expected.revision + 1,
          'version': expected.version + 1,
        },
        where: 'id=? AND version=? AND status=?',
        whereArgs: [expected.id, expected.version, 'complete'],
      );
      if (updated != 1) {
        throw StateError('Visit changed. Reload before making a new revision.');
      }
      await log(tx, expected.id, 'revision_started', reason);
    });
    return (await visits()).firstWhere((v) => v.id == expected.id);
  }

  Future<void> attempted(String id) async {
    writable();
    await db!.rawUpdate(
      'UPDATE reports SET attempts=attempts+1 WHERE id=? AND state=?',
      [id, 'pending'],
    );
  }

  Future<void> syncError(VisitReport report, String message) async {
    writable();
    await db!.transaction((tx) async {
      await tx.update(
        'reports',
        {'error': message},
        where: 'id=? AND state=?',
        whereArgs: [report.id, 'pending'],
      );
      await log(tx, report.visitId, 'sync_waiting', message);
    });
  }

  Future<void> acknowledge(
    VisitReport report,
    Map<String, dynamic> receipt,
  ) async {
    writable();
    if (receipt['reportId'] != report.id ||
        receipt['sha256'] != report.hash ||
        receipt['receivedAt'] is! String ||
        receipt['serverId'] is! String) {
      throw StateError('Receipt does not match the immutable report.');
    }
    await db!.transaction((tx) async {
      await tx.update(
        'reports',
        {'state': 'sent', 'error': '', 'receipt': canonical(receipt)},
        where: 'id=? AND hash=? AND state=?',
        whereArgs: [report.id, report.hash, 'pending'],
      );
      await log(
        tx,
        report.visitId,
        'receipt_verified',
        'Exact report ${report.id} acknowledged by the owned reference API.',
      );
    });
  }

  Future<Uint8List?> cachedExport(String id, String format) async {
    if (readOnly) return null;
    final rows = await db!.query(
      'exports',
      where: 'reportId=? AND format=?',
      whereArgs: [id, format],
    );
    if (rows.isEmpty) return null;
    final bytes = rows.first['bytes'] as Uint8List;
    if (bytesFingerprint(bytes) != rows.first['hash']) {
      throw StateError('Stored export failed its integrity check.');
    }
    return bytes;
  }

  Future<Uint8List> keepExport(
    String id,
    String format,
    Uint8List bytes,
  ) async {
    writable();
    if (bytes.length > 1000000) throw StateError('Export exceeds 1 MB.');
    await db!.insert('exports', {
      'reportId': id,
      'format': format,
      'bytes': bytes,
      'hash': bytesFingerprint(bytes),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return (await cachedExport(id, format))!;
  }

  Future<Map<String, dynamic>> snapshot() async => {
    'contract': 'daymark-device-v1',
    'capturedAt': utcNow(),
    'deviceDate': today(),
    'visits': [for (final v in await visits()) v.toJson()],
    'reports': [for (final r in await reports()) r.toJson()],
    'journal': await journal(),
    'offline': await offline(),
    'scope':
        'Local device records and bounded journal; no connection token is stored or exported.',
  };
}
