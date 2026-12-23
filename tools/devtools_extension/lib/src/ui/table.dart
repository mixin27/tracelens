import 'package:material_ui/material_ui.dart';

import 'queries_view.dart' show tableKeyHandler;

/// One column of a [SimpleTable].
final class TableColumn<T> {
  /// Creates a column. [sortedAscending] is null when not sorted by it.
  const TableColumn({
    required this.label,
    required this.cell,
    this.flex = 1,
    this.width,
    this.numeric = false,
    this.sortedAscending,
    this.onSort,
  });

  /// Header text.
  final String label;

  /// Builds a cell.
  final Widget Function(T row) cell;

  /// Relative width, used when [width] is null.
  final int flex;

  /// Fixed width in logical pixels (numbers, short labels).
  final double? width;

  /// Right-aligned when true.
  final bool numeric;

  /// Current sort direction for this column, or null.
  final bool? sortedAscending;

  /// Called when the header is activated.
  final VoidCallback? onSort;
}

/// A virtualized table: fixed row height, sortable headers, single selection
/// with mouse or arrow keys.
class SimpleTable<T> extends StatefulWidget {
  /// Creates the table.
  const SimpleTable({
    super.key,
    required this.rows,
    required this.columns,
    required this.onSelect,
    required this.emptyText,
    this.selectedIndex,
  });

  /// Rows in display order.
  final List<T> rows;

  /// Columns.
  final List<TableColumn<T>> columns;

  /// Selected row index.
  final int? selectedIndex;

  /// Selection callback.
  final ValueChanged<int> onSelect;

  /// Shown when [rows] is empty.
  final String emptyText;

  @override
  State<SimpleTable<T>> createState() => _SimpleTableState<T>();
}

class _SimpleTableState<T> extends State<SimpleTable<T>> {
  static const double rowHeight = 28;
  final _scroll = ScrollController();
  final _focus = FocusNode(debugLabel: 'table');

  @override
  void dispose() {
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _select(int i) {
    widget.onSelect(i);
    // Keep the selection visible when moving with the keyboard.
    if (!_scroll.hasClients) return;
    final top = i * rowHeight;
    final view = _scroll.position.viewportDimension;
    if (top < _scroll.offset) {
      _scroll.jumpTo(top);
    } else if (top + rowHeight > _scroll.offset + view) {
      _scroll.jumpTo(top + rowHeight - view);
    }
  }

  Widget _sized(TableColumn<T> c, Widget child) => c.width != null
      ? SizedBox(width: c.width, child: child)
      : Expanded(flex: c.flex, child: child);

  Widget _cells(List<Widget> children) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: Row(children: children),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final header = _cells([
      for (final c in widget.columns)
        _sized(
          c,
          InkWell(
            onTap: c.onSort,
            child: Semantics(
              button: true,
              label: 'Sort by ${c.label}',
              child: Row(
                mainAxisAlignment: c.numeric
                    ? MainAxisAlignment.end
                    : MainAxisAlignment.start,
                children: [
                  Flexible(
                    child: Text(
                      c.label,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium,
                    ),
                  ),
                  if (c.sortedAscending != null)
                    Icon(
                      c.sortedAscending!
                          ? Icons.arrow_upward
                          : Icons.arrow_downward,
                      size: 14,
                    ),
                ],
              ),
            ),
          ),
        ),
    ]);
    // Fixed columns plus room for the flexible (shape) column; narrower
    // than that, the table scrolls horizontally instead of squeezing.
    final minWidth =
        widget.columns.fold<double>(0, (a, c) => a + (c.width ?? 240)) + 24;
    return LayoutBuilder(
      builder: (context, box) {
        final table = _table(header);
        if (box.maxWidth >= minWidth) return table;
        return Scrollbar(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(width: minWidth, child: table),
          ),
        );
      },
    );
  }

  Widget _table(Widget header) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: 30, child: header),
        const Divider(height: 1),
        Expanded(
          child: widget.rows.isEmpty
              ? Center(child: Text(widget.emptyText))
              : Focus(
                  focusNode: _focus,
                  onKeyEvent: (_, e) => tableKeyHandler(
                    e,
                    widget.selectedIndex,
                    widget.rows.length,
                    _select,
                  ),
                  child: ListView.builder(
                    controller: _scroll,
                    itemExtent: rowHeight,
                    itemCount: widget.rows.length,
                    itemBuilder: (context, i) {
                      final row = widget.rows[i];
                      final selected = i == widget.selectedIndex;
                      return Material(
                        color: selected
                            ? theme.colorScheme.secondaryContainer
                            : Colors.transparent,
                        child: InkWell(
                          onTap: () {
                            _focus.requestFocus();
                            widget.onSelect(i);
                          },
                          child: DefaultTextStyle.merge(
                            style: theme.textTheme.bodySmall,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            child: _cells([
                              for (final c in widget.columns)
                                _sized(
                                  c,
                                  Align(
                                    alignment: c.numeric
                                        ? Alignment.centerRight
                                        : Alignment.centerLeft,
                                    child: c.cell(row),
                                  ),
                                ),
                            ]),
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}
