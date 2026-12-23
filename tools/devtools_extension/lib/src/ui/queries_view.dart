import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tracelens/session.dart';
import 'package:tracelens_sql/tracelens_sql.dart';

import '../model/view_model.dart';
import 'detail_view.dart';
import 'table.dart';

/// Grouped shapes or individual calls, with search, sort and a detail pane.
class QueriesView extends StatefulWidget {
  /// Creates the view.
  const QueriesView({
    super.key,
    required this.summary,
    required this.onOpenTrace,
    this.analysis,
    this.focus,
  });

  /// Data on screen.
  final SessionSummary summary;

  /// Rule findings shown in the detail.
  final SqlAnalysis? analysis;

  /// A shape to select (`(kind, group)`), e.g. from the Findings tab. A new
  /// record instance re-applies the selection.
  final (String, String)? focus;

  /// Opens a trace (or parent span's trace) in the timeline.
  final ValueChanged<String> onOpenTrace;

  @override
  State<QueriesView> createState() => _QueriesViewState();
}

enum _Mode { grouped, calls }

class _QueriesViewState extends State<QueriesView> {
  _Mode _mode = _Mode.grouped;
  String _search = '';
  QueryColumn _qCol = QueryColumn.total;
  bool _qAsc = false;
  CallColumn _cCol = CallColumn.seq;
  bool _cAsc = false;
  // Selected group as (kind, group); selected call by seq.
  (String, String)? _group;
  int? _seq;

  @override
  void didUpdateWidget(QueriesView old) {
    super.didUpdateWidget(old);
    final f = widget.focus;
    if (f != null && !identical(f, old.focus)) {
      _mode = _Mode.grouped;
      _search = '';
      _searchText.clear();
      _group = f;
      _seq = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _group = widget.focus;
  }

  @override
  void dispose() {
    _searchText.dispose();
    super.dispose();
  }

  final TextEditingController _searchText = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final s = widget.summary.snapshot;
    final grouped = queryRows(
      widget.summary,
      search: _search,
      column: _qCol,
      ascending: _qAsc,
    );
    final calls = _mode == _Mode.calls
        ? callRows(s, search: _search, column: _cCol, ascending: _cAsc)
        : const <TraceEvent>[];

    // Detail follows the selected group, or the selected call's group.
    var detailKey = _group;
    if (_mode == _Mode.calls && _seq != null) {
      final e = calls.where((e) => e.seq == _seq).firstOrNull;
      if (e != null && e.group != null) detailKey = (e.kind, e.group!);
    }
    final hasDetail =
        detailKey != null &&
        widget.summary.rows.any(
          (r) => r.kind == detailKey!.$1 && r.group == detailKey.$2,
        );

    final table = _mode == _Mode.grouped
        ? _groupedTable(grouped)
        : _callsTable(s, calls);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              SegmentedButton<_Mode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: _Mode.grouped, label: Text('Grouped')),
                  ButtonSegment(value: _Mode.calls, label: Text('Calls')),
                ],
                selected: {_mode},
                onSelectionChanged: (m) => setState(() => _mode = m.single),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 280,
                child: TextField(
                  key: const Key('query-search'),
                  controller: _searchText,
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search, size: 18),
                    hintText: 'Filter by shape, kind or operation',
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  _mode == _Mode.grouped
                      ? '${grouped.length} groups · all observed calls, '
                            'including evicted ones'
                      : '${calls.length} retained calls',
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              final side = box.maxWidth >= 1400;
              final detail = hasDetail
                  ? QueryDetailView(
                      key: ValueKey(detailKey),
                      detail: QueryDetail.of(
                        widget.summary,
                        detailKey!.$1,
                        detailKey.$2,
                        analysis: widget.analysis,
                      ),
                      onOpenTrace: _openTraceOf,
                      onClose: () => setState(() {
                        _group = null;
                        _seq = null;
                      }),
                    )
                  : null;
              // Same tree shape with or without detail, so the table keeps
              // its state (scroll position, keyboard focus).
              final children = <Widget>[
                Expanded(child: table),
                if (detail != null) ...[
                  side
                      ? const VerticalDivider(width: 1)
                      : const Divider(height: 1),
                  side
                      ? SizedBox(width: 440, child: detail)
                      : Expanded(child: detail),
                ],
              ];
              return Flex(
                direction: side ? Axis.horizontal : Axis.vertical,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              );
            },
          ),
        ),
      ],
    );
  }

  // A parent span ID resolves to its trace; a bare trace ID is used as is.
  void _openTraceOf(String parentOrTrace) {
    final s = widget.summary.snapshot;
    final e = s.events.where((e) => e.span == parentOrTrace).firstOrNull;
    final trace = e?.trace ?? parentOrTrace;
    widget.onOpenTrace(trace);
  }

  Widget _groupedTable(List<QueryRow> rows) {
    final selected = rows.indexWhere(
      (r) => (r.summary.kind, r.group) == _group,
    );
    return SimpleTable<QueryRow>(
      key: const Key('grouped-table'),
      rows: rows,
      selectedIndex: selected < 0 ? null : selected,
      onSelect: (i) =>
          setState(() => _group = (rows[i].summary.kind, rows[i].group)),
      emptyText: _search.isEmpty
          ? 'No database operations recorded yet.'
          : 'No group matches "$_search".',
      columns: [
        _q('Shape', QueryColumn.label, flex: 6, (r) {
          return Row(
            children: [
              Expanded(
                child: Text(
                  r.summary.label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
              ),
              if (r.derived)
                const Tooltip(
                  message: 'Derived from a structured call',
                  child: Text(' derived', style: TextStyle(fontSize: 11)),
                ),
            ],
          );
        }),
        _q('Kind', QueryColumn.kind, (r) => Text(r.summary.kind)),
        _q(
          'Count',
          QueryColumn.count,
          numeric: true,
          (r) => Text('${r.summary.count}'),
        ),
        _q(
          'Errors',
          QueryColumn.errors,
          numeric: true,
          (r) => Text('${r.summary.errors}'),
        ),
        _q(
          'Total',
          QueryColumn.total,
          numeric: true,
          (r) => Text(formatDuration(r.summary.totalUs)),
        ),
        _q(
          'Share',
          QueryColumn.share,
          numeric: true,
          (r) => Text('${(r.share * 100).toStringAsFixed(1)}%'),
        ),
        _q(
          'Mean',
          QueryColumn.mean,
          numeric: true,
          (r) => Text(formatDuration(r.summary.meanUs)),
        ),
        _q(
          'p95',
          QueryColumn.p95,
          numeric: true,
          (r) => Tooltip(
            message: 'Histogram bucket, not an exact value',
            child: Text(formatBucket(r.summary.p95)),
          ),
        ),
        _q(
          'Max',
          QueryColumn.max,
          numeric: true,
          (r) => Text(formatDuration(r.summary.maxUs)),
        ),
      ],
    );
  }

  TableColumn<QueryRow> _q(
    String label,
    QueryColumn col,
    Widget Function(QueryRow) cell, {
    int flex = 1,
    bool numeric = false,
  }) => TableColumn(
    label: label,
    flex: flex,
    width: col == QueryColumn.label
        ? null
        : (col == QueryColumn.kind ? 104 : 72),
    numeric: numeric,
    cell: cell,
    sortedAscending: _qCol == col ? _qAsc : null,
    onSort: () => setState(() {
      _qAsc = _qCol == col ? !_qAsc : col == QueryColumn.label;
      _qCol = col;
    }),
  );

  Widget _callsTable(SessionSnapshot s, List<TraceEvent> rows) {
    final selected = rows.indexWhere((e) => e.seq == _seq);
    TableColumn<TraceEvent> c(
      String label,
      CallColumn col,
      Widget Function(TraceEvent) cell, {
      int flex = 1,
      bool numeric = false,
    }) => TableColumn(
      label: label,
      flex: flex,
      width: switch (col) {
        CallColumn.label => null,
        CallColumn.kind || CallColumn.outcome => 104,
        _ => 72,
      },
      numeric: numeric,
      cell: cell,
      sortedAscending: _cCol == col ? _cAsc : null,
      onSort: () => setState(() {
        _cAsc = _cCol == col ? !_cAsc : col == CallColumn.label;
        _cCol = col;
      }),
    );
    return SimpleTable<TraceEvent>(
      key: const Key('calls-table'),
      rows: rows,
      selectedIndex: selected < 0 ? null : selected,
      onSelect: (i) => setState(() => _seq = rows[i].seq),
      emptyText: 'No retained call matches.',
      columns: [
        c('#', CallColumn.seq, numeric: true, (e) => Text('${e.seq}')),
        c(
          'Shape',
          CallColumn.label,
          flex: 6,
          (e) => Text(
            labelFor(s, e.group),
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontFamily: 'monospace'),
          ),
        ),
        c('Kind', CallColumn.kind, (e) => Text(e.kind)),
        c(
          'Time',
          CallColumn.elapsed,
          numeric: true,
          (e) => Text(formatDuration(e.elapsedUs)),
        ),
        c(
          'Rows',
          CallColumn.rows,
          numeric: true,
          (e) => Text(rowsOf(e)?.toString() ?? '-'),
        ),
        c(
          'Outcome',
          CallColumn.outcome,
          (e) => Text(
            e.outcome == Outcome.error
                ? 'error ${e.errorType ?? ''}'
                : e.outcome.name,
          ),
        ),
      ],
    );
  }
}

/// Keyboard: up/down moves the selection in a focused table.
KeyEventResult tableKeyHandler(
  KeyEvent event,
  int? selected,
  int length,
  ValueChanged<int> onSelect,
) {
  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
    return KeyEventResult.ignored;
  }
  if (length == 0) return KeyEventResult.ignored;
  if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
    onSelect(selected == null ? 0 : (selected + 1).clamp(0, length - 1));
    return KeyEventResult.handled;
  }
  if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
    onSelect(selected == null ? 0 : (selected - 1).clamp(0, length - 1));
    return KeyEventResult.handled;
  }
  return KeyEventResult.ignored;
}
