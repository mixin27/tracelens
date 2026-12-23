/// Builds approximate SQL for sqflite's structured calls (`insert`, `query`,
/// `update`, `delete`) so they can be grouped by shape.
///
/// The result is **derived**: it is never presented as the driver's exact
/// statement, and it is sanitized like any other SQL before being stored.
/// Values are always written as `?`.
library;

import 'package:sqflite_common/sql.dart' show ConflictAlgorithm;

final RegExp _bareName = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

String _name(String n) =>
    _bareName.hasMatch(n) ? n : '"${n.replaceAll('"', '""')}"';

String _conflict(ConflictAlgorithm? c) =>
    c == null ? '' : ' OR ${c.name.toUpperCase()}';

/// `INSERT [OR x] INTO t (a, b) VALUES (?, ?)`
String deriveInsert(
  String table,
  Map<String, Object?> values, {
  String? nullColumnHack,
  ConflictAlgorithm? conflictAlgorithm,
}) {
  final cols = values.isEmpty
      ? [if (nullColumnHack != null) _name(nullColumnHack)]
      : [for (final k in values.keys) _name(k)];
  final placeholders = List.filled(cols.length, '?').join(', ');
  return 'INSERT${_conflict(conflictAlgorithm)} INTO ${_name(table)} '
      '(${cols.join(', ')}) VALUES ($placeholders)';
}

/// `SELECT cols FROM t WHERE ... GROUP BY ... HAVING ... ORDER BY ... LIMIT ? OFFSET ?`
String deriveQuery(
  String table, {
  bool? distinct,
  List<String>? columns,
  String? where,
  String? groupBy,
  String? having,
  String? orderBy,
  int? limit,
  int? offset,
}) {
  final b = StringBuffer('SELECT ');
  if (distinct == true) b.write('DISTINCT ');
  b.write(
    columns == null || columns.isEmpty ? '*' : columns.map(_name).join(', '),
  );
  b.write(' FROM ${_name(table)}');
  if (where != null && where.isNotEmpty) b.write(' WHERE $where');
  if (groupBy != null && groupBy.isNotEmpty) b.write(' GROUP BY $groupBy');
  if (having != null && having.isNotEmpty) b.write(' HAVING $having');
  if (orderBy != null && orderBy.isNotEmpty) b.write(' ORDER BY $orderBy');
  if (limit != null) b.write(' LIMIT ?');
  if (offset != null) b.write(' OFFSET ?');
  return b.toString();
}

/// `UPDATE [OR x] t SET a = ?, b = ? WHERE ...`
String deriveUpdate(
  String table,
  Map<String, Object?> values, {
  String? where,
  ConflictAlgorithm? conflictAlgorithm,
}) {
  final sets = [for (final k in values.keys) '${_name(k)} = ?'].join(', ');
  final w = where != null && where.isNotEmpty ? ' WHERE $where' : '';
  return 'UPDATE${_conflict(conflictAlgorithm)} ${_name(table)} SET $sets$w';
}

/// `DELETE FROM t WHERE ...`
String deriveDelete(String table, {String? where}) {
  final w = where != null && where.isNotEmpty ? ' WHERE $where' : '';
  return 'DELETE FROM ${_name(table)}$w';
}
