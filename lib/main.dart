import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'domain.dart';
import 'repository.dart';
import 'sync.dart';
import 'theme.dart';
import 'editor.dart';
import 'report_page.dart';
import 'font_licence.dart';

const showcase = bool.fromEnvironment('DAYMARK_SHOWCASE');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicence();
  try {
    final repository = await DaymarkRepository.open(readOnly: showcase);
    if (!showcase) await repository.seed();
    runApp(DaymarkApp(repository: repository));
  } catch (_) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Text(
                  'Your local workspace could not be opened. No records were reset. Close and reopen Daymark, or inspect the database using the source instructions.',
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class DaymarkApp extends StatelessWidget {
  final DaymarkRepository repository;
  const DaymarkApp({super.key, required this.repository});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Daymark',
    builder: (context, child) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: child!,
      ),
    ),
    debugShowCheckedModeBanner: false,
    theme: daymarkTheme(),
    home: HomePage(repository: repository),
  );
}

class HomePage extends StatefulWidget {
  final DaymarkRepository repository;
  const HomePage({super.key, required this.repository});
  @override
  State<HomePage> createState() => _HomeState();
}

class _HomeState extends State<HomePage> {
  late final ReportSync sync;
  List<Visit> visits = [];
  List<VisitReport> reports = [];
  bool offline = true, busy = false, loading = true;
  String filter = 'All', error = '';
  int tab = 0;
  DaymarkRepository get repository => widget.repository;
  @override
  void initState() {
    super.initState();
    sync = ReportSync(repository);
    refresh();
  }

  @override
  void dispose() {
    sync.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    try {
      final v = await repository.visits();
      final r = await repository.reports();
      final o = await repository.offline();
      if (mounted) {
        setState(() {
          visits = v;
          reports = r;
          offline = o;
          loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = errorText(e);
          loading = false;
        });
      }
    }
  }

  Future<void> perform(Future<String> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final message = await action();
      await refresh();
      if (mounted) toast(context, message);
    } catch (e) {
      if (mounted) setState(() => error = errorText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openReport(VisitReport report) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReportPage(repository: repository, report: report),
      ),
    );
    await refresh();
  }

  Future<void> openVisit(Visit visit) async {
    if (visit.status == 'complete') {
      final matches = reports.where(
        (r) => r.visitId == visit.id && r.revision == visit.revision,
      );
      if (matches.isNotEmpty) await openReport(matches.first);
      return;
    }
    final id = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => VisitEditor(repository: repository, visit: visit),
      ),
    );
    await refresh();
    if (id != null && mounted) {
      await openReport(reports.firstWhere((r) => r.id == id));
    }
  }

  Future<void> newVisit() async {
    final created = await Navigator.of(context).push<Visit>(
      MaterialPageRoute(builder: (_) => NewVisitPage(repository: repository)),
    );
    await refresh();
    if (created != null && mounted) await openVisit(created);
  }

  Future<void> pair() async {
    final url = TextEditingController(text: 'http://10.0.2.2:8960'),
        token = TextEditingController();
    bool yes = false;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Pair local reference API'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Only the owned local service is supported. The token stays in this app session and is never exported.',
              ),
              const SizedBox(height: 18),
              TextField(
                controller: url,
                decoration: const InputDecoration(labelText: 'Reference URL'),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: token,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(labelText: 'Pairing token'),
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
            child: const Text('Pair'),
          ),
        ],
      ),
    );
    if (yes) {
      await perform(() async {
        await sync.connect(url.text, token.text);
        return 'Paired with your owned reference API.';
      });
    }
    url.dispose();
    token.dispose();
  }

  Widget visitCard(Visit visit) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => openVisit(visit),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: (visit.status == 'complete' ? blue : orange)
                          .withValues(alpha: .1),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      visit.status == 'complete'
                          ? Icons.task_alt_rounded
                          : Icons.place_outlined,
                      color: visit.status == 'complete' ? blue : orange,
                      size: 23,
                    ),
                  ),
                  const Spacer(),
                  pill(
                    visit.status == 'complete'
                        ? 'Complete'
                        : visit.status == 'draft'
                        ? 'Draft'
                        : 'Scheduled',
                    color: visit.status == 'complete'
                        ? blue
                        : visit.status == 'draft'
                        ? const Color(0xffad632c)
                        : muted,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                visit.site,
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.5,
                ),
              ),
              const SizedBox(height: 7),
              Text(
                'Service visit · ${shortDate(visit.date)}',
                style: const TextStyle(fontSize: 12, color: muted),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${visit.answered}/6 checks · revision ${visit.revision}',
                      style: const TextStyle(fontSize: 12, color: muted),
                    ),
                  ),
                  Icon(
                    visit.status == 'complete'
                        ? Icons.description_outlined
                        : Icons.arrow_forward_rounded,
                    size: 19,
                    color: blue,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
  Widget visitsView() {
    final completed = visits.where((v) => v.status == 'complete').length;
    final visible = visits.where(
      (v) =>
          filter == 'All' ||
          (filter == 'Drafts'
              ? v.status == 'draft'
              : filter == 'Completed'
              ? v.status == 'complete'
              : v.status == 'scheduled'),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 100),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  sectionLabel('OUT THERE. ALL TAKEN CARE OF.'),
                  const SizedBox(height: 12),
                  const Text(
                    'Your visits',
                    style: TextStyle(
                      fontSize: 36,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -1.5,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    shortDate(
                      repository.readOnly
                          ? (repository.recorded!['deviceDate'] as String? ??
                                repository.recorded!['capturedAt']
                                    .toString()
                                    .substring(0, 10))
                          : today(),
                    ),
                    style: const TextStyle(color: muted, fontSize: 13),
                  ),
                ],
              ),
            ),
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: const Color(0xffe8edff),
                borderRadius: BorderRadius.circular(17),
              ),
              child: const Icon(Icons.wb_sunny_outlined, color: blue, size: 26),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$completed of ${visits.length} visits complete',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 15),
                ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: LinearProgressIndicator(
                    value: visits.isEmpty ? 0 : completed / visits.length,
                    minHeight: 7,
                    color: blue,
                    backgroundColor: const Color(0xffedf0f7),
                  ),
                ),
                const SizedBox(height: 15),
                Row(
                  children: [
                    const Icon(
                      Icons.phone_android_rounded,
                      size: 16,
                      color: muted,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        offline
                            ? 'Work offline is on · saved on device'
                            : 'Sync runs only when you choose it',
                        style: const TextStyle(color: muted, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final value in ['All', 'Scheduled', 'Drafts', 'Completed'])
                Padding(
                  padding: const EdgeInsets.only(right: 7),
                  child: ChoiceChip(
                    label: Text(value),
                    selected: filter == value,
                    onSelected: (_) => setState(() => filter = value),
                    showCheckmark: false,
                    selectedColor: ink,
                    labelStyle: TextStyle(
                      color: filter == value ? Colors.white : muted,
                      fontSize: 12,
                    ),
                    side: BorderSide.none,
                    backgroundColor: Colors.white,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        for (final visit in visible) visitCard(visit),
        if (visible.isEmpty)
          const Padding(
            padding: EdgeInsets.all(25),
            child: Text(
              'No visits in this view. Add a visit to start the next record.',
              style: TextStyle(color: muted),
            ),
          ),
      ],
    );
  }

  Widget reportsView() {
    final pending = reports.where((r) => r.state == 'pending').length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 30),
      children: [
        sectionLabel('COMPLETED. KEPT AS RECORDED.'),
        const SizedBox(height: 12),
        const Text(
          'Visit reports',
          style: TextStyle(
            fontSize: 34,
            fontWeight: FontWeight.w700,
            letterSpacing: -1,
          ),
        ),
        const SizedBox(height: 10),
        const Text(
          'Each completed revision stays unchanged. Export it or check its delivery receipt.',
          style: TextStyle(color: muted, height: 1.5),
        ),
        const SizedBox(height: 22),
        for (final report in reports)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Card(
              child: ListTile(
                contentPadding: const EdgeInsets.all(18),
                leading: const Icon(
                  Icons.description_outlined,
                  color: blue,
                  size: 30,
                ),
                title: Text(
                  report.payload['site'] as String,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Revision ${report.revision} · ${report.state == 'sent' ? 'Receipt verified' : 'On this device'}',
                    style: const TextStyle(fontSize: 12, color: muted),
                  ),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => openReport(report),
              ),
            ),
          ),
        if (reports.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 45),
            child: Column(
              children: [
                Icon(Icons.article_outlined, size: 48, color: muted),
                SizedBox(height: 15),
                Text(
                  'Your first report starts with a visit.',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                SizedBox(height: 8),
                Text(
                  'Complete six checks and a summary.\nThe sealed report will appear here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted, height: 1.5),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed:
              repository.readOnly ||
                  offline ||
                  !sync.connected ||
                  pending == 0 ||
                  busy
              ? null
              : () => perform(() async {
                  final n = await sync.sync();
                  return '$n report${n == 1 ? '' : 's'} received. Queued items stay on this device.';
                }),
          icon: const Icon(Icons.sync_rounded),
          label: Text(
            busy ? 'Checking receipts…' : 'Sync now · $pending queued',
          ),
        ),
      ],
    );
  }

  Widget deviceView() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 30),
    children: [
      sectionLabel('YOUR DEVICE. YOUR WORKSPACE.'),
      const SizedBox(height: 12),
      const Text(
        'Ready anywhere.',
        style: TextStyle(
          fontSize: 32,
          fontWeight: FontWeight.w700,
          letterSpacing: -1,
        ),
      ),
      const SizedBox(height: 22),
      Card(
        child: Column(
          children: [
            SwitchListTile(
              title: const Text(
                'Work offline',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'No pairing or sync requests while this is on.',
                style: TextStyle(fontSize: 12, color: muted),
              ),
              value: offline,
              onChanged: repository.readOnly || busy
                  ? null
                  : (value) => perform(() async {
                      await repository.setOffline(value);
                      return value
                          ? 'Work offline is on.'
                          : 'Offline mode is off. Sync still requires an explicit action.';
                    }),
            ),
            const Divider(height: 1),
            ListTile(
              leading: Icon(
                sync.connected ? Icons.link_rounded : Icons.link_off_rounded,
                color: blue,
              ),
              title: Text(
                sync.connected ? 'Reference API paired' : 'Local reference API',
              ),
              subtitle: Text(
                sync.connected
                    ? 'Token kept only in this app session'
                    : 'Optional handover to your own Python receiver',
                style: const TextStyle(fontSize: 12, color: muted),
              ),
              trailing: TextButton(
                onPressed: repository.readOnly || offline || busy ? null : pair,
                child: const Text('Pair'),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      Card(
        child: Column(
          children: [
            ListTile(
              leading: const Icon(Icons.save_alt_rounded, color: blue),
              title: const Text('Export local workspace'),
              subtitle: const Text(
                'JSON with visits, reports and notes. No pairing token.',
                style: TextStyle(fontSize: 12, color: muted),
              ),
              onTap: repository.readOnly || busy
                  ? null
                  : () => perform(() async {
                      final bytes = Uint8List.fromList(
                        utf8.encode(
                          const JsonEncoder.withIndent(
                            '  ',
                          ).convert(await repository.snapshot()),
                        ),
                      );
                      final uri = await FilePicker.saveFile(
                        fileName: 'daymark-workspace.json',
                        bytes: bytes,
                        mimeType: 'application/json',
                      );
                      return uri == null
                          ? 'Export cancelled.'
                          : 'Workspace export saved to your chosen location.';
                    }),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.history_rounded, color: blue),
              title: const Text('Local activity'),
              subtitle: const Text(
                'Actual saves, revisions and receipt checks',
                style: TextStyle(fontSize: 12, color: muted),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () async {
                final rows = await repository.journal();
                if (mounted) {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => JournalPage(rows: rows),
                    ),
                  );
                }
              },
            ),
          ],
        ),
      ),
      const SizedBox(height: 26),
      const Text(
        'DAYMARK 1.0 · ANDROID',
        style: TextStyle(
          fontSize: 11,
          color: muted,
          fontWeight: FontWeight.w700,
          letterSpacing: 1,
        ),
      ),
      const SizedBox(height: 10),
      const Text(
        'SQLite stores this workspace in the app’s private data. Exports contain the fields you recorded. The optional API is an owned local reference. No location, camera or contacts access is needed.',
        style: TextStyle(color: muted, fontSize: 12, height: 1.6),
      ),
      const SizedBox(height: 12),
      TextButton(
        onPressed: () => showLicensePage(
          context: context,
          applicationName: 'Daymark',
          applicationVersion: '1.0.0',
        ),
        child: const Text('Open-source licences'),
      ),
    ],
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Row(
        children: [
          Container(
            width: 33,
            height: 33,
            decoration: BoxDecoration(
              color: blue,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.check_rounded,
              color: Colors.white,
              size: 24,
            ),
          ),
          const SizedBox(width: 9),
          const Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'daymark',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -.9,
                  fontSize: 26,
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: IconButton(
            tooltip: 'Device settings',
            onPressed: () => setState(() => tab = 2),
            icon: const Icon(Icons.tune_rounded),
          ),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          if (repository.readOnly)
            Container(
              width: double.infinity,
              color: const Color(0xffffe5d8),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
              child: const Text(
                'RECORDED ANDROID EVIDENCE · READ-ONLY',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: Color(0xff8e472b),
                ),
              ),
            ),
          if (error.isNotEmpty)
            MaterialBanner(
              content: Text(error),
              actions: [
                TextButton(
                  onPressed: () => setState(() => error = ''),
                  child: const Text('Dismiss'),
                ),
              ],
            ),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : tab == 0
                ? visitsView()
                : tab == 1
                ? reportsView()
                : deviceView(),
          ),
        ],
      ),
    ),
    floatingActionButton: tab == 0
        ? FloatingActionButton.extended(
            onPressed: repository.readOnly || busy ? null : newVisit,
            backgroundColor: ink,
            foregroundColor: Colors.white,
            icon: const Icon(Icons.add_rounded),
            label: const Text('New visit'),
          )
        : null,
    bottomNavigationBar: NavigationBar(
      selectedIndex: tab,
      onDestinationSelected: (value) => setState(() => tab = value),
      backgroundColor: Colors.white,
      indicatorColor: const Color(0xffe9eeff),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.grid_view_rounded),
          label: 'Visits',
        ),
        NavigationDestination(
          icon: Icon(Icons.description_outlined),
          label: 'Reports',
        ),
        NavigationDestination(
          icon: Icon(Icons.phone_android_rounded),
          label: 'Device',
        ),
      ],
    ),
  );
}

class JournalPage extends StatelessWidget {
  final List<Map<String, dynamic>> rows;
  const JournalPage({super.key, required this.rows});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Local activity')),
    body: SafeArea(
      child: ListView.separated(
        padding: const EdgeInsets.all(20),
        itemCount: rows.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          final row = rows[i];
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(17),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (row['event'] as String).replaceAll('_', ' '),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    row['detail'] as String,
                    style: const TextStyle(
                      fontSize: 12,
                      color: muted,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    row['at'] as String,
                    style: const TextStyle(fontSize: 10, color: muted),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}
