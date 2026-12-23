import 'package:material_ui/material_ui.dart';
import 'package:tracelens/session.dart';

import '../model/view_model.dart';

/// Trace list plus a lane timeline of the selected trace, with a text view.
class TimelineView extends StatelessWidget {
  /// Creates the view.
  const TimelineView({
    super.key,
    required this.snapshot,
    required this.selected,
    required this.onSelect,
  });

  /// Data on screen.
  final SessionSnapshot snapshot;

  /// Selected trace ID.
  final String? selected;

  /// Selection callback.
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final all = traces(snapshot);
    final untraced = snapshot.events.where((e) => e.trace == null).length;
    if (all.isEmpty) {
      return Center(
        child: Text(
          'No traces retained. Wrap work in lens.trace(...) to group it.'
          '${untraced > 0 ? ' $untraced events have no trace.' : ''}',
        ),
      );
    }
    final current =
        all.where((t) => t.trace == selected).firstOrNull ?? all.first;
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 260,
          child: ListView(
            key: const Key('trace-list'),
            children: [
              for (final t in all)
                ListTile(
                  dense: true,
                  selected: t.trace == current.trace,
                  title: Text(t.name, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    '${formatDuration(t.wallUs)} wall · ${t.dbCalls} db '
                    'calls',
                  ),
                  onTap: () => onSelect(t.trace),
                ),
              if (untraced > 0)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    '$untraced events outside any trace are not shown here.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: _TraceTimeline(
            key: ValueKey(current.trace),
            layout: TimelineLayout.of(snapshot, current),
          ),
        ),
      ],
    );
  }
}

class _TraceTimeline extends StatefulWidget {
  const _TraceTimeline({super.key, required this.layout});

  final TimelineLayout layout;

  @override
  State<_TraceTimeline> createState() => _TraceTimelineState();
}

class _TraceTimelineState extends State<_TraceTimeline> {
  bool _text = false;
  TimelineBar? _hover;

  static const double _rowHeight = 20;
  static const double _laneLabel = 64;

  @override
  Widget build(BuildContext context) {
    final l = widget.layout;
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final info = l.info;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Wrap(
            spacing: 16,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(info.name, style: theme.textTheme.titleSmall),
              Text('Wall ${formatDuration(info.wallUs)}', style: small),
              Tooltip(
                message:
                    'Time with at least one database call in flight. '
                    'Summed time counts overlapping calls twice.',
                child: Text(
                  'DB in flight ${formatDuration(l.dbWallUs)} · summed '
                  '${formatDuration(info.dbSummedUs)}',
                  style: small,
                ),
              ),
              Text(
                'No DB in flight ${formatDuration(l.dbIdleUs)}',
                style: small,
              ),
              FilterChip(
                label: const Text('Text view'),
                selected: _text,
                onSelected: (v) => setState(() => _text = v),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(child: _text ? _textView(small) : _chart(theme)),
        if (_hover != null && !_text)
          Container(
            color: theme.colorScheme.surfaceContainerHighest,
            padding: const EdgeInsets.all(8),
            child: Text(_describe(_hover!), style: small),
          ),
      ],
    );
  }

  String _describe(TimelineBar b) {
    final e = b.event;
    final rows = rowsOf(e);
    return '${e.kind}: ${b.label}\n'
        'start +${formatDuration(b.startUs(widget.layout.info.startUs))} · '
        'took ${formatDuration(e.elapsedUs)}'
        '${rows != null ? ' · rows $rows' : ''} · ${e.outcome.name}';
  }

  Widget _textView(TextStyle? small) {
    final origin = widget.layout.info.startUs;
    return ListView(
      key: const Key('timeline-text'),
      padding: const EdgeInsets.all(12),
      children: [
        for (final b in widget.layout.bars)
          Text(
            '+${formatDuration(b.startUs(origin)).padLeft(8)}  '
            '${formatDuration(b.event.elapsedUs).padLeft(8)}  '
            '${b.lane.name.padRight(6)} ${b.label}',
            style: small?.copyWith(fontFamily: 'monospace'),
          ),
      ],
    );
  }

  Widget _chart(ThemeData theme) {
    final l = widget.layout;
    final origin = l.info.startUs;
    final span = l.info.wallUs <= 0 ? 1 : l.info.wallUs;
    final colors = {
      Lane.app: theme.colorScheme.tertiary,
      Lane.db: theme.colorScheme.primary,
      Lane.stream: theme.colorScheme.secondary,
    };
    return LayoutBuilder(
      builder: (context, box) {
        final width = (box.maxWidth - _laneLabel - 24).clamp(100.0, 1e6);
        final lanes = <Widget>[];
        for (final lane in Lane.values) {
          final rows = l.rowsPerLane[lane]!;
          if (rows == 0) continue;
          final height = rows * _rowHeight;
          lanes.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: _laneLabel,
                    child: Text(lane.name, style: theme.textTheme.labelMedium),
                  ),
                  SizedBox(
                    width: width,
                    height: height,
                    child: Stack(
                      children: [
                        for (final b in l.bars.where((b) => b.lane == lane))
                          Positioned(
                            left: b.startUs(origin) / span * width,
                            top: b.row * _rowHeight + 2,
                            height: _rowHeight - 4,
                            width: (b.event.elapsedUs / span * width).clamp(
                              2.0,
                              width,
                            ),
                            child: MouseRegion(
                              onEnter: (_) => setState(() => _hover = b),
                              child: Tooltip(
                                message: _describe(b),
                                child: Container(
                                  color: b.event.outcome == Outcome.ok
                                      ? colors[lane]
                                      : theme.colorScheme.error,
                                  alignment: Alignment.centerLeft,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 2,
                                  ),
                                  child: Text(
                                    b.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.clip,
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: theme.colorScheme.onPrimary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return ListView(
          key: const Key('timeline-chart'),
          padding: const EdgeInsets.all(12),
          children: [
            Padding(
              padding: const EdgeInsets.only(left: _laneLabel, bottom: 4),
              child: SizedBox(
                width: width,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('0', style: TextStyle(fontSize: 10)),
                    Text(
                      formatDuration(l.info.wallUs),
                      style: const TextStyle(fontSize: 10),
                    ),
                  ],
                ),
              ),
            ),
            ...lanes,
            Text(
              'All lanes share one clock (this isolate). Parents in other '
              'isolates are not drawn here.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        );
      },
    );
  }
}
