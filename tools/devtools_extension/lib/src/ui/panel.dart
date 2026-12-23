import 'package:material_ui/material_ui.dart';
import 'package:tracelens/session.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

import '../data/controller.dart';
import '../platform/file_picker.dart';
import 'findings_view.dart';
import 'queries_view.dart';
import 'timeline_view.dart';

/// Root of the tracelens panel. Has no DevTools dependency, so it runs in
/// widget tests and in the simulated environment alike.
class TracelensPanel extends StatefulWidget {
  /// Creates the panel.
  const TracelensPanel({
    super.key,
    required this.controller,
    this.pickFile = platformFilePicker,
  });

  /// State holder.
  final PanelController controller;

  /// File chooser for imports.
  final FilePicker pickFile;

  @override
  State<TracelensPanel> createState() => _TracelensPanelState();
}

class _TracelensPanelState extends State<TracelensPanel>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this);
  String? _trace;
  (String, String)? _focus;

  // Findings are a pure function of the snapshot; recompute only when it
  // changes (once per poll at most).
  SessionSnapshot? _analyzed;
  SqlAnalysis? _analysis;

  SqlAnalysis _analyze(SessionSnapshot s) {
    if (!identical(s, _analyzed)) {
      _analyzed = s;
      _analysis = analyzeSql(s);
    }
    return _analysis!;
  }

  void _openQuery(String group) {
    setState(() => _focus = (dbCallKind, group));
    _tabs.animateTo(1);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _openTrace(String trace) {
    setState(() => _trace = trace);
    _tabs.animateTo(2);
  }

  Future<void> _import() async {
    final file = await widget.pickFile();
    if (file != null) widget.controller.importBytes(file.name, file.bytes);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final summary = c.summary;
        final analysis = summary == null ? null : _analyze(summary.snapshot);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Header(controller: c, onImport: _import),
            _StatusBanner(controller: c),
            if (c.problems.isNotEmpty)
              _ProblemsBanner(problems: c.problems, onDismiss: c.clearProblems),
            if (summary != null) ...[
              TabBar(
                controller: _tabs,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  Tab(
                    key: const Key('tab-findings'),
                    text: 'Findings (${analysis!.findings.length})',
                  ),
                  const Tab(text: 'Queries'),
                  const Tab(text: 'Timeline'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabs,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    FindingsView(
                      snapshot: summary.snapshot,
                      analysis: analysis,
                      onOpenQuery: _openQuery,
                      onOpenTrace: _openTrace,
                    ),
                    QueriesView(
                      summary: summary,
                      analysis: analysis,
                      focus: _focus,
                      onOpenTrace: _openTrace,
                    ),
                    TimelineView(
                      snapshot: summary.snapshot,
                      selected: _trace,
                      onSelect: (t) => setState(() => _trace = t),
                    ),
                  ],
                ),
              ),
            ] else
              Expanded(
                child: _EmptyState(controller: c, onImport: _import),
              ),
          ],
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.controller, required this.onImport});

  final PanelController controller;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final theme = Theme.of(context);
    final snap = c.snapshot;
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Wrap(
          spacing: 12,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _StatusChip(status: c.status),
            if (c.status == PanelStatus.imported)
              Text('File: ${c.importName}', style: theme.textTheme.bodySmall)
            else if (c.sessions.length > 1)
              DropdownButton<String>(
                value: c.session,
                isDense: true,
                items: [
                  for (final s in c.sessions)
                    DropdownMenuItem(
                      value: s.session,
                      child: Text(
                        '${s.session}${s.enabled ? '' : ' (stopped)'}',
                      ),
                    ),
                ],
                onChanged: (s) => s == null ? null : c.selectSession(s),
              )
            else if (c.session != null)
              Text('Session ${c.session}', style: theme.textTheme.bodySmall),
            if (snap != null)
              Text(
                '${snap.events.length} events retained · '
                '${snap.aggregates.fold<int>(0, (a, x) => a + x.count)} '
                'operations counted',
                style: theme.textTheme.bodySmall,
              ),
            if (c.status == PanelStatus.live)
              TextButton.icon(
                onPressed: c.freeze,
                icon: const Icon(Icons.pause, size: 16),
                label: const Text('Freeze view'),
              ),
            if (c.status == PanelStatus.frozen ||
                (c.status == PanelStatus.imported && c.canGoLive))
              TextButton.icon(
                onPressed: c.resume,
                icon: const Icon(Icons.play_arrow, size: 16),
                label: Text(
                  c.status == PanelStatus.frozen ? 'Resume' : 'Back to live',
                ),
              ),
            TextButton.icon(
              onPressed: onImport,
              icon: const Icon(Icons.file_open_outlined, size: 16),
              label: const Text('Import file'),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final PanelStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (label, color) = switch (status) {
      PanelStatus.live => ('Live', scheme.primary),
      PanelStatus.frozen => ('Frozen view', scheme.tertiary),
      PanelStatus.imported => ('Imported', scheme.secondary),
      PanelStatus.connecting => ('Connecting…', scheme.outline),
      PanelStatus.disconnected => ('Disconnected', scheme.error),
      PanelStatus.incompatible => ('Incompatible', scheme.error),
      PanelStatus.noSession => ('No session', scheme.outline),
      PanelStatus.idle => ('Not connected', scheme.outline),
    };
    return Semantics(
      label: 'Status: $label',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          border: Border.all(color: color),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(label, style: TextStyle(color: color, fontSize: 12)),
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.controller});

  final PanelController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final notes = <String>[
      ?c.message,
      if (c.lostEvents > 0)
        '${c.lostEvents} events were evicted by the app before the panel '
            'read them. Aggregates still count them.',
      if (c.trimmedEvents > 0)
        '${c.trimmedEvents} older events were dropped by the panel to stay '
            'within its limit.',
      if (c.restarts > 0)
        'The app cleared or stopped the session ${c.restarts} time(s); the '
            'view restarted.',
      ..._completenessNotes(c.snapshot?.completeness),
    ];
    if (notes.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final n in notes)
            Text(n, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  static List<String> _completenessNotes(Completeness? c) {
    if (c == null || c.isComplete) return const [];
    return [
      if (c.droppedEvents > 0)
        'Incomplete: ${c.droppedEvents} events evicted from the app buffer.',
      if (c.groupOverflow > 0)
        'Incomplete: ${c.groupOverflow} operations went to the overflow '
            'group (too many distinct shapes).',
      if (c.activeOverflow > 0)
        'Incomplete: ${c.activeOverflow} operations were not tracked (too '
            'many in flight).',
      if (c.dictionaryOverflow > 0)
        'Incomplete: ${c.dictionaryOverflow} shapes were not stored (shape '
            'dictionary full).',
      if (c.truncatedFields > 0) '${c.truncatedFields} fields were truncated.',
      if (c.invalidLabels > 0)
        '${c.invalidLabels} labels were rejected as unsafe.',
    ];
  }
}

class _ProblemsBanner extends StatelessWidget {
  const _ProblemsBanner({required this.problems, required this.onDismiss});

  final List<String> problems;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.errorContainer,
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'The file was not imported:',
                  style: TextStyle(color: scheme.onErrorContainer),
                ),
                for (final p in problems)
                  Text(
                    p,
                    style: TextStyle(
                      color: scheme.onErrorContainer,
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Dismiss',
            onPressed: onDismiss,
            icon: const Icon(Icons.close, size: 16),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.controller, required this.onImport});

  final PanelController controller;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final busy = controller.status == PanelStatus.connecting;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy) const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(
              busy
                  ? 'Reading the tracelens session…'
                  : 'Run a debug or profile build with a tracelens adapter, '
                        'or import a .tracelens.json file.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onImport,
              icon: const Icon(Icons.file_open_outlined),
              label: const Text('Import .tracelens.json'),
            ),
          ],
        ),
      ),
    );
  }
}
