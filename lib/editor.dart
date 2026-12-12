import 'package:flutter/material.dart';
import 'domain.dart';
import 'repository.dart';
import 'theme.dart';

class NewVisitPage extends StatefulWidget {
  final DaymarkRepository repository;
  const NewVisitPage({super.key, required this.repository});
  @override
  State<NewVisitPage> createState() => _NewVisitState();
}

class _NewVisitState extends State<NewVisitPage> {
  final site = TextEditingController(), contact = TextEditingController();
  String date = today(), error = '';
  bool busy = false;
  @override
  void dispose() {
    site.dispose();
    contact.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('New visit')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(22),
        children: [
          const Text(
            'Make room for\nthe next job.',
            style: TextStyle(
              fontSize: 31,
              fontWeight: FontWeight.w700,
              letterSpacing: -1,
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Create a service visit on this device. You can fill it in without a connection.',
            style: TextStyle(color: muted, height: 1.5),
          ),
          const SizedBox(height: 28),
          TextField(
            controller: site,
            maxLength: 100,
            decoration: const InputDecoration(labelText: 'Site name'),
          ),
          const SizedBox(height: 15),
          TextField(
            controller: contact,
            maxLength: 100,
            decoration: const InputDecoration(
              labelText: 'Contact name (optional)',
            ),
          ),
          const SizedBox(height: 15),
          Card(
            child: ListTile(
              leading: const Icon(Icons.calendar_today_outlined, color: blue),
              title: const Text('Visit date'),
              subtitle: Text(shortDate(date)),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: DateTime.parse(date),
                  firstDate: DateTime.now().subtract(const Duration(days: 365)),
                  lastDate: DateTime.now().add(const Duration(days: 730)),
                );
                if (picked != null && mounted) {
                  setState(
                    () => date = picked.toIso8601String().substring(0, 10),
                  );
                }
              },
            ),
          ),
          if (error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 18),
              child: Text(error, style: const TextStyle(color: Colors.red)),
            ),
          const SizedBox(height: 25),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    setState(() => busy = true);
                    try {
                      final visit = await widget.repository.create(
                        site.text,
                        contact.text,
                        date,
                      );
                      if (context.mounted) Navigator.pop(context, visit);
                    } catch (e) {
                      if (mounted) setState(() => error = errorText(e));
                    } finally {
                      if (mounted) setState(() => busy = false);
                    }
                  },
            child: Text(busy ? 'Saving…' : 'Create visit'),
          ),
        ],
      ),
    ),
  );
}

class VisitEditor extends StatefulWidget {
  final DaymarkRepository repository;
  final Visit visit;
  const VisitEditor({super.key, required this.repository, required this.visit});
  @override
  State<VisitEditor> createState() => _EditorState();
}

class _EditorState extends State<VisitEditor> {
  late Visit visit;
  late Map<String, dynamic> draft;
  late TextEditingController summary;
  late Map<String, TextEditingController> notes;
  bool dirty = false, saving = false;
  String error = '';
  @override
  void initState() {
    super.initState();
    visit = widget.visit;
    draft = cloneMap(visit.draft);
    summary = TextEditingController(text: draft['summary'] as String);
    notes = {
      for (final c in draft['checks'] as List)
        c['id'] as String: TextEditingController(text: c['note'] as String),
    };
  }

  @override
  void dispose() {
    summary.dispose();
    for (final c in notes.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic> values() {
    draft['summary'] = summary.text;
    for (final c in draft['checks'] as List) {
      c['note'] = notes[c['id']]!.text;
    }
    return cloneMap(draft);
  }

  Future<void> leave() async {
    if (saving) return;
    final discard = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Unsaved visit changes'),
        content: const Text(
          'Save the draft to keep these edits. Discarding returns to the last saved version.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Keep editing'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Discard unsaved changes'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      setState(() => dirty = false);
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) Navigator.pop(context);
    }
  }

  Future<void> save(bool complete) async {
    if (saving || widget.repository.readOnly) return;
    setState(() {
      saving = true;
      error = '';
    });
    try {
      if (complete) {
        final report = await widget.repository.complete(visit, values());
        if (!mounted) return;
        setState(() {
          dirty = false;
          saving = false;
        });
        await WidgetsBinding.instance.endOfFrame;
        if (mounted) Navigator.pop(context, report.id);
      } else {
        final updated = await widget.repository.save(visit, values());
        if (mounted) {
          setState(() {
            visit = updated;
            dirty = false;
          });
          toast(context, 'Draft saved on this device.');
        }
      }
    } catch (e) {
      if (mounted) setState(() => error = errorText(e));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget checkCard(dynamic check) => Padding(
    padding: const EdgeInsets.only(bottom: 13),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(17),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              checkTitles[check['id']]!,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 13),
            Wrap(
              spacing: 7,
              runSpacing: 5,
              children: [
                for (final outcome in outcomes)
                  ChoiceChip(
                    key: ValueKey('${check['id']}_$outcome'),
                    label: Text(outcomeNames[outcome]!),
                    selected: check['outcome'] == outcome,
                    showCheckmark: false,
                    selectedColor: outcome == 'followup'
                        ? const Color(0xffffe8d9)
                        : const Color(0xffe8edff),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      color: outcome == 'followup'
                          ? const Color(0xffa8512b)
                          : blue,
                      fontWeight: FontWeight.w700,
                    ),
                    onSelected: widget.repository.readOnly || saving
                        ? null
                        : (_) => setState(() {
                            check['outcome'] = outcome;
                            dirty = true;
                          }),
                  ),
              ],
            ),
            if (check['outcome'] == 'followup')
              Padding(
                padding: const EdgeInsets.only(top: 13),
                child: TextField(
                  controller: notes[check['id']],
                  maxLength: 500,
                  minLines: 2,
                  maxLines: 4,
                  enabled: !widget.repository.readOnly && !saving,
                  onChanged: (_) => setState(() => dirty = true),
                  decoration: InputDecoration(
                    labelText: 'Follow-up note: ${checkTitles[check['id']]}',
                    hintText: 'What needs another look?',
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final checks = draft['checks'] as List;
    final answered = checks
        .where((c) => (c['outcome'] as String).isNotEmpty)
        .length;
    return PopScope(
      canPop: !dirty && !saving,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop) await leave();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Service visit')),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 15, 20, 25),
                  children: [
                    Row(
                      children: [
                        pill('REVISION ${visit.revision}'),
                        const Spacer(),
                        Flexible(
                          child: Text(
                            dirty ? 'Unsaved changes' : 'Saved on this device',
                            textAlign: TextAlign.end,
                            style: TextStyle(
                              fontSize: 11,
                              color: dirty ? const Color(0xffb36b32) : muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      visit.site,
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -1,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${shortDate(visit.date)} · ${visit.contact.isEmpty ? 'Contact not recorded' : visit.contact}',
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        sectionLabel('THE VISIT CHECKLIST'),
                        const Spacer(),
                        Text(
                          '$answered / 6',
                          style: const TextStyle(
                            color: blue,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (error.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            error,
                            style: const TextStyle(
                              color: Color(0xffb84e2c),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    for (final check in checks) checkCard(check),
                    const SizedBox(height: 12),
                    sectionLabel('LEAVE A USEFUL HANDOVER'),
                    const SizedBox(height: 14),
                    TextField(
                      controller: summary,
                      maxLength: 1000,
                      minLines: 3,
                      maxLines: 6,
                      enabled: !widget.repository.readOnly && !saving,
                      onChanged: (_) => setState(() => dirty = true),
                      decoration: const InputDecoration(
                        labelText: 'Visit summary',
                        hintText: 'What happened, and what comes next?',
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Complete after all six checks have an outcome. Follow-up items need a note. Completing seals an immutable report.',
                      style: TextStyle(color: muted, fontSize: 11, height: 1.6),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: Color(0xffe8ebf2))),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: widget.repository.readOnly || saving
                            ? null
                            : () => save(false),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 14),
                          child: Text('Save draft'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: widget.repository.readOnly || saving
                            ? null
                            : () => save(true),
                        child: Text(saving ? 'Saving…' : 'Complete visit'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
