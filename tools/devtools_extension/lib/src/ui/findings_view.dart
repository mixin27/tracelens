import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tracelens/session.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

/// Rule findings (Q01–Q04), computed by the same `analyzeSql` as
/// `tracelens_cli findings`.
class FindingsView extends StatefulWidget {
  /// Creates the view.
  const FindingsView({
    super.key,
    required this.snapshot,
    required this.analysis,
    required this.onOpenQuery,
    required this.onOpenTrace,
  });

  /// Session the findings are about.
  final SessionSnapshot snapshot;

  /// Findings and skipped rules.
  final SqlAnalysis analysis;

  /// Opens a shape in the Queries tab.
  final ValueChanged<String> onOpenQuery;

  /// Opens a parent span in the Timeline tab.
  final ValueChanged<String> onOpenTrace;

  @override
  State<FindingsView> createState() => _FindingsViewState();
}

class _FindingsViewState extends State<FindingsView> {
  String? _key;

  @override
  Widget build(BuildContext context) {
    final findings = widget.analysis.findings;
    final selected =
        findings.where((f) => f.key == _key).firstOrNull ??
        findings.firstOrNull;
    final list = _FindingList(
      findings: findings,
      skipped: widget.analysis.skipped,
      selected: selected?.key,
      onSelect: (k) => setState(() => _key = k),
    );
    if (selected == null) return list;
    final detail = _FindingDetail(
      key: ValueKey(selected.key),
      finding: selected,
      snapshot: widget.snapshot,
      onOpenQuery: widget.onOpenQuery,
      onOpenTrace: widget.onOpenTrace,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final side = box.maxWidth >= 1000;
        return Flex(
          direction: side ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: list),
            side ? const VerticalDivider(width: 1) : const Divider(height: 1),
            if (side)
              SizedBox(width: 520, child: detail)
            else
              Expanded(child: detail),
          ],
        );
      },
    );
  }
}

Color _severityColor(ColorScheme c, Severity s) => switch (s) {
  Severity.high => c.error,
  Severity.medium => c.tertiary,
  Severity.low => c.primary,
  Severity.info => c.outline,
};

class _FindingList extends StatelessWidget {
  const _FindingList({
    required this.findings,
    required this.skipped,
    required this.selected,
    required this.onSelect,
  });

  final List<Finding> findings;
  final List<RuleSkip> skipped;
  final String? selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    return ListView(
      key: const Key('findings-list'),
      padding: const EdgeInsets.all(8),
      children: [
        Text(
          '${findings.length} finding(s) · rules v$sqlRulesVersion · ranked by '
          'severity, then time',
          style: small,
        ),
        const SizedBox(height: 4),
        if (findings.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text('No findings for this session.'),
          ),
        for (final f in findings)
          ListTile(
            dense: true,
            selected: f.key == selected,
            onTap: () => onSelect(f.key),
            leading: Chip(
              label: Text(f.rule),
              visualDensity: VisualDensity.compact,
              side: BorderSide(
                color: _severityColor(theme.colorScheme, f.severity),
              ),
            ),
            title: Text(
              '${f.title}${f.parentName == null ? '' : ' · ${f.parentName}'}',
            ),
            subtitle: Text(
              f.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Text(
              '${f.severity.name}\n${formatDuration((f.impact['totalUs'] ?? 0).toInt())}',
              textAlign: TextAlign.end,
              style: small,
            ),
          ),
        if (skipped.isNotEmpty) ...[
          const Divider(),
          for (final s in skipped)
            Text('Skipped ${s.rule}: ${s.reason}', style: small),
        ],
      ],
    );
  }
}

class _FindingDetail extends StatelessWidget {
  const _FindingDetail({
    super.key,
    required this.finding,
    required this.snapshot,
    required this.onOpenQuery,
    required this.onOpenTrace,
  });

  final Finding finding;
  final SessionSnapshot snapshot;
  final ValueChanged<String> onOpenQuery;
  final ValueChanged<String> onOpenTrace;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final f = finding;
    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Text(title, style: theme.textTheme.titleSmall),
    );
    final bySeq = {for (final e in snapshot.events) e.seq: e};
    final parent = f.evidence
        .map((s) => bySeq[s]?.parent)
        .whereType<String>()
        .firstOrNull;
    return ListView(
      key: const Key('finding-detail'),
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${f.rule} v${f.version} · ${f.title}',
                style: theme.textTheme.titleMedium,
              ),
            ),
            IconButton(
              tooltip: 'Copy as JSON',
              icon: const Icon(Icons.copy, size: 18),
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: f.toJson().toString())),
            ),
          ],
        ),
        Text(
          'Severity ${f.severity.name} (impact) · confidence '
          '${f.confidence.name} (evidence quality)',
          style: small,
        ),
        const SizedBox(height: 8),
        SelectableText(
          f.label,
          style: small?.copyWith(fontFamily: 'monospace'),
        ),
        const SizedBox(height: 8),
        Text(f.summary),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              onPressed: () => onOpenQuery(f.group),
              child: const Text('Open query'),
            ),
            if (parent != null)
              OutlinedButton(
                onPressed: () => onOpenTrace(parent),
                child: const Text('Timeline'),
              ),
          ],
        ),
        section('Measured'),
        for (final MapEntry(:key, :value) in f.impact.entries)
          Text(
            '$key: ${key.endsWith('Us')
                ? formatDuration(value.toInt())
                : key == 'share'
                ? '${(value * 100).toStringAsFixed(1)}%'
                : value}',
            style: small,
          ),
        section('Evidence'),
        Text(
          f.evidenceTotal == 0
              ? 'No retained events (aggregates only).'
              : 'Events ${f.evidence.map((s) => '#$s').join(', ')}'
                    '${f.evidenceTotal > f.evidence.length ? ' (+${f.evidenceTotal - f.evidence.length} more)' : ''}',
          style: small,
        ),
        section('Limitations'),
        for (final l in f.limitations)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text('• $l', style: small),
          ),
        section('Try'),
        Text(f.experiment, style: small),
        section('Recheck'),
        Text(f.recheck, style: small),
      ],
    );
  }
}
