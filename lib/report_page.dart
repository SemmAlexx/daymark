import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'domain.dart';
import 'repository.dart';
import 'theme.dart';
import 'editor.dart';
import 'report_pdf.dart';

class ReportPage extends StatefulWidget {
  final DaymarkRepository repository;
  final VisitReport report;
  const ReportPage({super.key, required this.repository, required this.report});
  @override
  State<ReportPage> createState() => _ReportState();
}

class _ReportState extends State<ReportPage> {
  bool busy = false;
  String error = '';
  Future<void> export(String format) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final bytes = await reportFile(widget.repository, widget.report, format);
      final uri = await FilePicker.saveFile(
        fileName:
            'daymark-${widget.report.id.substring(0, 8)}-r${widget.report.revision}.$format',
        bytes: bytes,
        mimeType: format == 'pdf' ? 'application/pdf' : 'application/json',
      );
      if (mounted) {
        toast(
          context,
          kIsWeb
              ? 'Download requested. Check your browser downloads.'
              : uri == null
              ? 'Saving cancelled.'
              : 'Report saved to your chosen location.',
        );
      }
    } catch (e) {
      if (mounted) setState(() => error = errorText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> revise() async {
    final note = TextEditingController();
    bool yes = false;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Start a new revision'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'The completed report stays unchanged. A new editable draft keeps this visit identity.',
              ),
              const SizedBox(height: 15),
              TextField(
                controller: note,
                maxLength: 300,
                decoration: const InputDecoration(
                  labelText: 'Reason for revision',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              yes = true;
              Navigator.pop(c);
            },
            child: const Text('New revision'),
          ),
        ],
      ),
    );
    if (yes) {
      try {
        final current = (await widget.repository.visits()).firstWhere(
          (v) => v.id == widget.report.visitId,
        );
        if (current.revision != widget.report.revision) {
          throw StateError('A newer revision exists. Open the current visit.');
        }
        final next = await widget.repository.revise(current, note.text);
        if (mounted) {
          final id = await Navigator.of(context).push<String>(
            MaterialPageRoute(
              builder: (_) =>
                  VisitEditor(repository: widget.repository, visit: next),
            ),
          );
          if (id != null && mounted) Navigator.pop(context);
        }
      } catch (e) {
        if (mounted) setState(() => error = errorText(e));
      }
    }
    note.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final report = widget.report;
    final payload = report.payload;
    final checks = payload['checks'] as List;
    final followup = checks.where((c) => c['outcome'] == 'followup').length;
    return Scaffold(
      appBar: AppBar(title: const Text('Completed report')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              children: [
                pill('SEALED · REVISION ${report.revision}'),
                const Spacer(),
                const Icon(Icons.lock_outline_rounded, color: blue, size: 20),
              ],
            ),
            const SizedBox(height: 20),
            Text(
              payload['site'] as String,
              style: const TextStyle(
                fontSize: 31,
                fontWeight: FontWeight.w700,
                letterSpacing: -1,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              '${shortDate(payload['date'] as String)} · ${payload['contact']}',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
            const SizedBox(height: 24),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    sectionLabel('VISIT SUMMARY'),
                    const SizedBox(height: 12),
                    Text(
                      payload['summary'] as String,
                      style: const TextStyle(fontSize: 15, height: 1.6),
                    ),
                    const SizedBox(height: 17),
                    pill(
                      '$followup follow-up item${followup == 1 ? '' : 's'}',
                      color: followup > 0 ? const Color(0xffb16c32) : blue,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 22),
            for (final c in checks)
              Padding(
                padding: const EdgeInsets.only(bottom: 13),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(17),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                checkTitles[c['id']]!,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            pill(
                              outcomeNames[c['outcome']]!,
                              color: c['outcome'] == 'followup'
                                  ? const Color(0xffb16c32)
                                  : blue,
                            ),
                          ],
                        ),
                        if ((c['note'] as String).isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              c['note'] as String,
                              style: const TextStyle(
                                fontSize: 13,
                                color: muted,
                                height: 1.5,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            if (error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 15),
                child: Text(error, style: const TextStyle(color: Colors.red)),
              ),
            FilledButton.icon(
              onPressed: busy ? null : () => export('pdf'),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: Text(busy ? 'Preparing…' : 'Save PDF report'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: busy ? null : () => export('json'),
              icon: const Icon(Icons.data_object_rounded),
              label: const Padding(
                padding: EdgeInsets.symmetric(vertical: 13),
                child: Text('Save JSON evidence'),
              ),
            ),
            const SizedBox(height: 20),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(17),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      report.state == 'sent'
                          ? 'Reference receipt verified'
                          : 'Kept on this device',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 9),
                    Text(
                      report.error.isNotEmpty
                          ? report.error
                          : report.state == 'sent'
                          ? 'The exact immutable report was acknowledged. This receipt records that handover.'
                          : 'Pair your owned reference API when ready. Queued reports remain available offline.',
                      style: const TextStyle(
                        fontSize: 12,
                        color: muted,
                        height: 1.6,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SelectableText(
                      'SHA-256\n${report.hash}',
                      style: const TextStyle(
                        fontSize: 10,
                        color: muted,
                        height: 1.6,
                      ),
                    ),
                    if (report.receipt != null) ...[
                      const SizedBox(height: 10),
                      SelectableText(
                        'Received ${report.receipt!['receivedAt']}',
                        style: const TextStyle(fontSize: 10, color: muted),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            OutlinedButton(
              onPressed: widget.repository.readOnly || busy ? null : revise,
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 13),
                child: Text('Start a new revision'),
              ),
            ),
            const SizedBox(height: 17),
            const Text(
              'The operator’s service record. Not an engineering, safety or compliance certificate.',
              style: TextStyle(color: muted, fontSize: 11, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}
