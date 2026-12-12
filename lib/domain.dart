import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';

const checkTitles = <String, String>{
  'access': 'Access & arrival',
  'workspace': 'Workspace condition',
  'equipment': 'Equipment recorded',
  'supplies': 'Supplies & materials',
  'handover': 'Handover with contact',
  'followup': 'Next steps agreed',
};
const outcomes = ['okay', 'followup', 'na'];
const outcomeNames = {'okay': 'Okay', 'followup': 'Follow up', 'na': 'N/A'};

Object? ordered(Object? value) {
  if (value is Map) {
    return SplayTreeMap<String, Object?>.from(
      value.map((k, v) => MapEntry(k as String, ordered(v))),
    );
  }
  if (value is List) return value.map(ordered).toList();
  return value;
}

String canonical(Object? value) => jsonEncode(
  ordered(value),
).replaceAll('\u2028', r'\u2028').replaceAll('\u2029', r'\u2029');
String bytesFingerprint(List<int> value) => sha256.convert(value).toString();
String fingerprint(Object? value) =>
    sha256.convert(utf8.encode(canonical(value))).toString();
String utcNow() => DateTime.now().toUtc().toIso8601String();
String today() => DateTime.now().toIso8601String().substring(0, 10);
String newId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final h = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

String bounded(String value, String name, int min, int max) {
  final trimmed = value.trim();
  if (trimmed.runes.length < min ||
      trimmed.runes.length > max ||
      trimmed.codeUnits.any((c) => c < 32 && c != 10 && c != 9)) {
    throw FormatException('$name needs $min–$max characters.');
  }
  return trimmed;
}

void validDate(String value) {
  final parsed = DateTime.tryParse(value);
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value) ||
      parsed == null ||
      parsed.toIso8601String().substring(0, 10) != value) {
    throw const FormatException('Choose a valid visit date.');
  }
}

Map<String, dynamic> blankDraft() => {
  'summary': '',
  'checks': [
    for (final id in checkTitles.keys) {'id': id, 'outcome': '', 'note': ''},
  ],
};
Map<String, dynamic> cloneMap(Map<String, dynamic> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
void validateDraft(Map<String, dynamic> draft, {bool complete = false}) {
  if (draft.keys.toSet().difference({'summary', 'checks'}).isNotEmpty ||
      draft.length != 2 ||
      draft['summary'] is! String ||
      draft['checks'] is! List) {
    throw const FormatException('Unexpected draft fields.');
  }
  final summary = draft['summary'] as String;
  if (summary.length > 1000) {
    throw const FormatException('Summary is limited to 1,000 characters.');
  }
  if (complete) bounded(summary, 'Visit summary', 10, 1000);
  final checks = draft['checks'] as List;
  if (checks.length != checkTitles.length) {
    throw const FormatException('All six checks must be present.');
  }
  final seen = <String>{};
  for (final raw in checks) {
    if (raw is! Map ||
        raw.length != 3 ||
        !raw.keys.toSet().containsAll(['id', 'outcome', 'note']) ||
        !checkTitles.containsKey(raw['id']) ||
        !seen.add(raw['id'] as String) ||
        raw['outcome'] is! String ||
        raw['note'] is! String) {
      throw const FormatException('Checklist contract is invalid.');
    }
    if (!(complete ? outcomes : ['', ...outcomes]).contains(raw['outcome'])) {
      throw FormatException('Choose an outcome for ${checkTitles[raw['id']]}.');
    }
    if ((raw['note'] as String).length > 500) {
      throw const FormatException('Check notes are limited to 500 characters.');
    }
    if (complete && raw['outcome'] == 'followup') {
      bounded(raw['note'] as String, 'Follow-up note', 8, 500);
    }
  }
}

class Visit {
  final String id, site, contact, date, status;
  final int revision, version;
  final Map<String, dynamic> draft;
  const Visit({
    required this.id,
    required this.site,
    required this.contact,
    required this.date,
    required this.status,
    required this.revision,
    required this.version,
    required this.draft,
  });
  factory Visit.fromJson(Map<String, dynamic> j) => Visit(
    id: j['id'] as String,
    site: j['site'] as String,
    contact: j['contact'] as String,
    date: j['date'] as String,
    status: j['status'] as String,
    revision: j['revision'] as int,
    version: j['version'] as int,
    draft: j['draft'] is String
        ? jsonDecode(j['draft'] as String) as Map<String, dynamic>
        : cloneMap(j['draft'] as Map<String, dynamic>),
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'site': site,
    'contact': contact,
    'date': date,
    'status': status,
    'revision': revision,
    'version': version,
    'draft': draft,
  };
  int get answered => (draft['checks'] as List)
      .where((c) => (c['outcome'] as String).isNotEmpty)
      .length;
}

class VisitReport {
  final String id, visitId, hash, state, error;
  final int revision, attempts;
  final Map<String, dynamic> payload;
  final Map<String, dynamic>? receipt;
  const VisitReport({
    required this.id,
    required this.visitId,
    required this.hash,
    required this.state,
    required this.error,
    required this.revision,
    required this.attempts,
    required this.payload,
    this.receipt,
  });
  factory VisitReport.fromJson(Map<String, dynamic> j) => VisitReport(
    id: j['id'] as String,
    visitId: j['visitId'] as String,
    hash: j['hash'] as String,
    state: j['state'] as String,
    error: j['error'] as String,
    revision: j['revision'] as int,
    attempts: j['attempts'] as int,
    payload: j['payload'] is String
        ? jsonDecode(j['payload'] as String) as Map<String, dynamic>
        : cloneMap(j['payload'] as Map<String, dynamic>),
    receipt: j['receipt'] == null
        ? null
        : j['receipt'] is String
        ? jsonDecode(j['receipt'] as String) as Map<String, dynamic>
        : cloneMap(j['receipt'] as Map<String, dynamic>),
  );
  Map<String, dynamic> toJson() => {
    'id': id,
    'visitId': visitId,
    'hash': hash,
    'state': state,
    'error': error,
    'revision': revision,
    'attempts': attempts,
    'payload': payload,
    'receipt': receipt,
  };
}
