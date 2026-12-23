import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tracelens/session.dart';

import '../model/view_model.dart';

/// Detail of one group: shape, numbers, distribution, parents, retained
/// calls and why some fields are unavailable.
class QueryDetailView extends StatelessWidget {
  /// Creates the view.
  const QueryDetailView({
    super.key,
    required this.detail,
    required this.onOpenTrace,
    required this.onClose,
  });

  /// The detail model.
  final QueryDetail detail;

  /// Opens the trace of a parent span.
  final ValueChanged<String> onOpenTrace;

  /// Closes the pane.
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = detail.row;
    final small = theme.textTheme.bodySmall;
    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 4),
      child: Text(title, style: theme.textTheme.titleSmall),
    );
    final maxBucket = detail.distribution.fold<int>(
      0,
      (a, b) => b.$2 > a ? b.$2 : a,
    );
    return ListView(
      key: const Key('query-detail'),
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${r.kind} · ${r.group}',
                style: theme.textTheme.titleMedium,
              ),
            ),
            IconButton(
              tooltip: 'Copy shape',
              icon: const Icon(Icons.copy, size: 16),
              onPressed: () => Clipboard.setData(ClipboardData(text: r.label)),
            ),
            IconButton(
              tooltip: 'Close detail',
              icon: const Icon(Icons.close, size: 16),
              onPressed: onClose,
            ),
          ],
        ),
        SelectableText(
          r.label,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
        const SizedBox(height: 4),
        Text(
          'Sanitized shape: literals and arguments are replaced by ?. '
          'Values are never captured.',
          style: small,
        ),
        section('Numbers (all observed calls)'),
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            _stat('Calls', '${r.count}'),
            _stat('Errors', '${r.errors}'),
            _stat('Total', formatDuration(r.totalUs)),
            _stat('Mean', formatDuration(r.meanUs)),
            _stat('p50', formatBucket(r.p50)),
            _stat('p95', formatBucket(r.p95)),
            _stat('Max', formatDuration(r.maxUs)),
          ],
        ),
        Text(
          'p50 and p95 are histogram buckets (upper bounds), not exact values.',
          style: small,
        ),
        if (detail.findings.isNotEmpty) ...[
          section('Findings'),
          for (final f in detail.findings)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '${f.rule} ${f.title} · ${f.severity.name} · '
                'confidence ${f.confidence.name}'
                '${f.parentName == null ? '' : ' · ${f.parentName}'}',
                style: small,
              ),
            ),
        ],
        section('Timing boundary'),
        Text(detail.timingBoundary, style: small),
        if (detail.plan case final plan?) ...[
          section('Query plan'),
          Text(planProvenance(plan), style: small),
          const SizedBox(height: 4),
          Container(
            key: const Key('query-plan'),
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            color: theme.colorScheme.surfaceContainerHighest,
            child: SelectableText(
              plan.toText(),
              style: small?.copyWith(fontFamily: 'monospace'),
            ),
          ),
          if (!plan.fullyParsed)
            Text(
              'Some nodes were not recognized; plan rules are skipped.',
              style: small,
            ),
        ],
        section('Distribution'),
        if (detail.distribution.isEmpty)
          Text('No calls yet.', style: small)
        else
          Semantics(
            label:
                'Duration histogram: ${detail.distribution.map((b) => '${b.$1}: ${b.$2} calls').join(', ')}',
            child: Column(
              children: [
                for (final (label, n) in detail.distribution)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 1),
                    child: Row(
                      children: [
                        SizedBox(width: 80, child: Text(label, style: small)),
                        Expanded(
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: maxBucket == 0 ? 0 : n / maxBucket,
                            child: Container(
                              height: 10,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 56,
                          child: Text(
                            '$n',
                            textAlign: TextAlign.right,
                            style: small,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        section('Where it runs'),
        if (detail.traces.isEmpty)
          Text('No retained call has a parent span.', style: small)
        else ...[
          for (final t in detail.traces.take(8))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${t.parentName} (${t.parent})'),
              subtitle: Text(
                '${t.calls} retained call(s) under this parent'
                '${detail.findings.any((f) => f.rule == 'Q02' && f.parentName == t.parentName) ? ': possible N+1 (Q02)' : ''}',
              ),
              trailing: TextButton(
                onPressed: () => onOpenTrace(t.parent),
                child: const Text('Timeline'),
              ),
            ),
        ],
        section('Retained calls (${detail.calls.length})'),
        for (final e in detail.calls.reversed.take(20))
          Text(
            '#${e.seq}  ${formatDuration(e.elapsedUs)}'
            '${rowsOf(e) != null ? '  rows ${rowsOf(e)}' : ''}'
            '${e.outcome == Outcome.ok ? '' : '  ${e.outcome.name} ${e.errorType ?? ''}'}',
            style: small?.copyWith(fontFamily: 'monospace'),
          ),
        if (detail.calls.length > 20)
          Text('… ${detail.calls.length - 20} more', style: small),
        section('Not available'),
        for (final MapEntry(:key, :value) in detail.unavailable.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '$key: ',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(text: value),
                ],
              ),
              style: small,
            ),
          ),
      ],
    );
  }

  Widget _stat(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontSize: 11)),
      Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
    ],
  );
}
