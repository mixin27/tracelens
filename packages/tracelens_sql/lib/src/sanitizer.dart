/// Conservative SQLite-aware SQL sanitizer.
///
/// Turns a SQL string into a privacy-safe *shape*: literals and parameters
/// become `?`, comments are removed, whitespace and list arity are coalesced.
/// When safety is uncertain the result is *opaque*: only the operation kind is
/// kept. SQL containing literals is never stored by this class; SQL that is
/// already identical to its own shape may be remembered by that text.
library;

import 'package:meta/meta.dart';

/// Version of the normalization rules. Shapes are only comparable across
/// sessions when this matches.
const int normalizerVersion = 1;

/// Coarse operation classes.
enum SqlOperation {
  select,
  insert,
  update,
  delete,
  schema,
  transaction,
  pragma,
  explain,
  maintenance,
  other,
}

/// Result of sanitizing one statement.
final class SqlShape {
  const SqlShape._(
    this.operation, {
    this.text,
    this.opaqueReason,
    this.truncated = false,
    this.multiStatement = false,
  });

  /// Operation class (best effort even when opaque).
  final SqlOperation operation;

  /// Sanitized shape text, or null when [isOpaque].
  final String? text;

  /// Why no shape was produced, or null.
  final String? opaqueReason;

  /// Whether the shape text was cut at the length limit.
  final bool truncated;

  /// Whether more than one statement was found.
  final bool multiStatement;

  /// Whether only the operation is known.
  bool get isOpaque => text == null;
}

/// Sanitizes SQL into [SqlShape]s.
final class SqlSanitizer {
  /// Creates a sanitizer.
  ///
  /// When [identifierAllowlist] is given, quoted identifiers are kept only if
  /// they are in it (case-insensitive). Otherwise a heuristic keeps quoted
  /// identifiers that look like code names and are not in a literal position.
  SqlSanitizer({
    Set<String>? identifierAllowlist,
    this.maxInputLength = 16 * 1024,
    this.maxTokens = 4096,
    this.maxShapeLength = 2048,
  }) : _allow = identifierAllowlist?.map((s) => s.toLowerCase()).toSet();

  final Set<String>? _allow;

  /// Longer input is not parsed (opaque).
  final int maxInputLength;

  /// More tokens than this make the shape opaque.
  final int maxTokens;

  /// Longer shapes are truncated.
  final int maxShapeLength;

  // SQL whose sanitized shape is exactly the input (no literals, comments or
  // extra whitespace) carries no data, so it can be remembered by its own
  // text: every key here is also a shape text. SQL with literals is never
  // stored (docs/privacy.md: no raw SQL as a cache key).
  static const int _maxCachedShapes = 256;
  final Map<String, SqlShape> _identical = {};

  /// SQL texts remembered because they equal their own shape. For tests.
  @visibleForTesting
  Iterable<String> get cachedShapeTexts => _identical.keys;

  /// Sanitizes [sql].
  SqlShape sanitize(String sql) {
    final cached = _identical[sql];
    if (cached != null) return cached;
    final shape = _sanitize(sql);
    if (shape.text == sql &&
        !shape.truncated &&
        _identical.length < _maxCachedShapes) {
      _identical[sql] = shape;
    }
    return shape;
  }

  SqlShape _sanitize(String sql) {
    if (sql.length > maxInputLength) {
      return SqlShape._(_firstWordOperation(sql), opaqueReason: 'too-long');
    }
    final List<_Tok> toks;
    try {
      toks = _tokenize(sql, maxTokens);
    } on _Opaque catch (o) {
      return SqlShape._(o.operation, opaqueReason: o.reason);
    }
    if (toks.isEmpty) {
      return const SqlShape._(SqlOperation.other, opaqueReason: 'empty');
    }
    final op = _operation(toks);
    final out = _normalize(toks);
    var multi = false;
    for (var i = 0; i < toks.length - 1; i++) {
      if (toks[i].type == _T.punct && toks[i].text == ';') {
        multi = true;
        break;
      }
    }
    var text = _join(out);
    var truncated = false;
    if (text.length > maxShapeLength) {
      text = '${text.substring(0, maxShapeLength)} …';
      truncated = true;
    }
    return SqlShape._(
      op,
      text: text,
      truncated: truncated,
      multiStatement: multi,
    );
  }

  List<String> _normalize(List<_Tok> toks) {
    final out = <String>[];
    final parenStart = <int>[]; // indices into out
    final groupKind = <String?>[]; // 'values', 'in' or null per open paren
    String? prevSig; // previous significant normalized token (upper-case)
    for (var i = 0; i < toks.length; i++) {
      final t = toks[i];
      switch (t.type) {
        case _T.string:
        case _T.blob:
        case _T.number:
        case _T.param:
          out.add('?');
        case _T.quoted:
          final next = i + 1 < toks.length ? toks[i + 1] : null;
          final qualified =
              prevSig == '.' || (next?.type == _T.punct && next?.text == '.');
          final inLiteralList =
              groupKind.isNotEmpty &&
              groupKind.last != null &&
              (prevSig == '(' || prevSig == ',');
          final literalPos = _literalContext.contains(prevSig) || inLiteralList;
          out.add(
            _keepIdentifier(
                  t.text,
                  qualified: qualified,
                  literalPos: literalPos,
                )
                ? '"${t.text}"'
                : '?',
          );
        case _T.word:
          final upper = t.text.toUpperCase();
          out.add(_keywords.contains(upper) ? upper : t.text);
        case _T.punct:
        case _T.op:
          if (t.text == '(') {
            parenStart.add(out.length);
            groupKind.add(
              prevSig == 'VALUES' || prevSig == 'IN'
                  ? prevSig!.toLowerCase()
                  : (prevSig == ',' &&
                            out.length >= 2 &&
                            out[out.length - 2] == '(?+)'
                        ? 'values'
                        : null),
            );
            out.add('(');
          } else if (t.text == ')' && parenStart.isNotEmpty) {
            final start = parenStart.removeLast();
            groupKind.removeLast();
            final inner = out.sublist(start + 1);
            final onlyPlaceholders =
                inner.isNotEmpty && inner.every((s) => s == '?' || s == ',');
            if (onlyPlaceholders) {
              out.removeRange(start, out.length);
              // Collapse repeated rows: "(?+) , (?+)" -> "(?+)".
              if (out.length >= 2 &&
                  out.last == ',' &&
                  out[out.length - 2] == '(?+)') {
                out.removeLast();
              } else {
                out.add('(?+)');
              }
            } else {
              out.add(')');
            }
          } else {
            out.add(t.text);
          }
      }
      prevSig = out.isEmpty ? null : out.last.toUpperCase();
    }
    return out;
  }

  bool _keepIdentifier(
    String name, {
    required bool qualified,
    required bool literalPos,
  }) {
    final allow = _allow;
    if (allow != null) return allow.contains(name.toLowerCase());
    if (!_safeIdentifier.hasMatch(name)) return false;
    // SQLite treats an unknown double-quoted word as a string literal, so a
    // quoted word right after "=" or LIKE may be data. Qualified names
    // ("t"."c") are identifiers.
    return qualified || !literalPos;
  }

  static String _join(List<String> out) {
    final b = StringBuffer();
    for (var i = 0; i < out.length; i++) {
      final s = out[i];
      if (i > 0) {
        final prev = out[i - 1];
        // Function calls and column lists: no space between a name and "(".
        final call =
            (s == '(' || s == '(?+)') &&
            _wordToken.hasMatch(prev) &&
            !_keywords.contains(prev);
        final noSpace =
            call ||
            s == ',' ||
            s == ')' ||
            s == '.' ||
            s == ';' ||
            prev == '(' ||
            prev == '.';
        if (!noSpace) b.write(' ');
      }
      b.write(s);
    }
    return b.toString();
  }
}

SqlOperation _operation(List<_Tok> toks) {
  final first = toks.firstWhere(
    (t) => t.type == _T.word,
    orElse: () => const _Tok(_T.word, ''),
  );
  final w = first.text.toUpperCase();
  if (w == 'WITH') {
    var depth = 0;
    for (final t in toks.skip(1)) {
      if (t.text == '(') depth++;
      if (t.text == ')') depth--;
      if (depth == 0 && t.type == _T.word) {
        final u = t.text.toUpperCase();
        if (const {
          'SELECT',
          'INSERT',
          'REPLACE',
          'UPDATE',
          'DELETE',
        }.contains(u)) {
          return _classify(u);
        }
      }
    }
    return SqlOperation.select;
  }
  return _classify(w);
}

SqlOperation _firstWordOperation(String sql) {
  final m = RegExp(r'^\s*([A-Za-z]+)').firstMatch(sql);
  return _classify(m?.group(1)?.toUpperCase() ?? '');
}

SqlOperation _classify(String w) => switch (w) {
  'SELECT' || 'VALUES' => SqlOperation.select,
  'INSERT' || 'REPLACE' => SqlOperation.insert,
  'UPDATE' => SqlOperation.update,
  'DELETE' => SqlOperation.delete,
  'CREATE' || 'ALTER' || 'DROP' => SqlOperation.schema,
  'BEGIN' ||
  'COMMIT' ||
  'END' ||
  'ROLLBACK' ||
  'SAVEPOINT' ||
  'RELEASE' => SqlOperation.transaction,
  'PRAGMA' => SqlOperation.pragma,
  'EXPLAIN' => SqlOperation.explain,
  'ATTACH' ||
  'DETACH' ||
  'VACUUM' ||
  'ANALYZE' ||
  'REINDEX' => SqlOperation.maintenance,
  _ => SqlOperation.other,
};

final RegExp _wordToken = RegExp(r'^[A-Za-z_][A-Za-z0-9_$]*$');

final RegExp _safeIdentifier = RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,63}$');

/// Previous tokens after which a quoted word is treated as a possible literal.
const Set<String> _literalContext = {
  '=',
  '==',
  '!=',
  '<>',
  '<',
  '>',
  '<=',
  '>=',
  '||',
  'LIKE',
  'GLOB',
  'REGEXP',
  'MATCH',
  'IS',
  'THEN',
  'ELSE',
  'WHEN',
  'BETWEEN',
  'DEFAULT',
};

enum _T { word, quoted, string, blob, number, param, punct, op }

final class _Tok {
  const _Tok(this.type, this.text);
  final _T type;
  final String text;
}

final class _Opaque implements Exception {
  _Opaque(this.reason, this.operation);
  final String reason;
  final SqlOperation operation;
}

List<_Tok> _tokenize(String s, int maxTokens) {
  final toks = <_Tok>[];
  var i = 0;
  final n = s.length;

  Never opaque(String reason) {
    final first = toks.where((t) => t.type == _T.word).firstOrNull;
    throw _Opaque(reason, _classify(first?.text.toUpperCase() ?? ''));
  }

  void add(_T type, String text) {
    if (toks.length >= maxTokens) opaque('too-many-tokens');
    toks.add(_Tok(type, text));
  }

  bool isDigit(int c) => c >= 0x30 && c <= 0x39;
  bool isWordStart(int c) =>
      (c >= 0x41 && c <= 0x5a) || (c >= 0x61 && c <= 0x7a) || c == 0x5f;
  bool isWord(int c) => isWordStart(c) || isDigit(c) || c == 0x24;

  while (i < n) {
    final c = s.codeUnitAt(i);
    // Whitespace.
    if (c == 0x20 || c == 0x09 || c == 0x0a || c == 0x0d || c == 0x0c) {
      i++;
      continue;
    }
    // -- comment
    if (c == 0x2d && i + 1 < n && s.codeUnitAt(i + 1) == 0x2d) {
      final end = s.indexOf('\n', i);
      i = end < 0 ? n : end + 1;
      continue;
    }
    // /* comment */
    if (c == 0x2f && i + 1 < n && s.codeUnitAt(i + 1) == 0x2a) {
      final end = s.indexOf('*/', i + 2);
      if (end < 0) opaque('unterminated-comment');
      i = end + 2;
      continue;
    }
    // Blob literal X'..'
    if ((c == 0x58 || c == 0x78) && i + 1 < n && s.codeUnitAt(i + 1) == 0x27) {
      final end = s.indexOf("'", i + 2);
      if (end < 0) opaque('unterminated-string');
      add(_T.blob, '?');
      i = end + 1;
      continue;
    }
    // String literal '..' with '' escapes.
    if (c == 0x27) {
      var j = i + 1;
      while (true) {
        final end = s.indexOf("'", j);
        if (end < 0) opaque('unterminated-string');
        if (end + 1 < n && s.codeUnitAt(end + 1) == 0x27) {
          j = end + 2;
          continue;
        }
        i = end + 1;
        break;
      }
      add(_T.string, '?');
      continue;
    }
    // Quoted identifiers: "..", `..`, [..]
    if (c == 0x22 || c == 0x60 || c == 0x5b) {
      final close = c == 0x5b ? ']' : String.fromCharCode(c);
      final buf = StringBuffer();
      var j = i + 1;
      while (true) {
        final end = s.indexOf(close, j);
        if (end < 0) opaque('unterminated-identifier');
        buf.write(s.substring(j, end));
        if (c != 0x5b && end + 1 < n && s[end + 1] == close) {
          buf.write(close);
          j = end + 2;
          continue;
        }
        i = end + 1;
        break;
      }
      add(_T.quoted, buf.toString());
      continue;
    }
    // Numbers: 12, 1.5, .5, 1e10, 0x1F
    if (isDigit(c) ||
        (c == 0x2e && i + 1 < n && isDigit(s.codeUnitAt(i + 1)))) {
      var j = i;
      if (c == 0x30 &&
          j + 1 < n &&
          (s.codeUnitAt(j + 1) == 0x78 || s.codeUnitAt(j + 1) == 0x58)) {
        j += 2;
        while (j < n && RegExp('[0-9A-Fa-f_]').hasMatch(s[j])) {
          j++;
        }
      } else {
        while (j < n &&
            (isDigit(s.codeUnitAt(j)) ||
                s.codeUnitAt(j) == 0x2e ||
                s.codeUnitAt(j) == 0x5f)) {
          j++;
        }
        if (j < n && (s.codeUnitAt(j) == 0x65 || s.codeUnitAt(j) == 0x45)) {
          j++;
          if (j < n && (s[j] == '+' || s[j] == '-')) j++;
          while (j < n && isDigit(s.codeUnitAt(j))) {
            j++;
          }
        }
      }
      if (j < n && isWord(s.codeUnitAt(j))) opaque('unknown-syntax');
      add(_T.number, '?');
      i = j;
      continue;
    }
    // Parameters: ?, ?NNN, :name, @name, $name
    if (c == 0x3f) {
      var j = i + 1;
      while (j < n && isDigit(s.codeUnitAt(j))) {
        j++;
      }
      add(_T.param, '?');
      i = j;
      continue;
    }
    if ((c == 0x3a || c == 0x40 || c == 0x24) &&
        i + 1 < n &&
        isWordStart(s.codeUnitAt(i + 1))) {
      var j = i + 1;
      while (j < n && isWord(s.codeUnitAt(j))) {
        j++;
      }
      add(_T.param, '?');
      i = j;
      continue;
    }
    // Words (identifiers and keywords). ASCII only: anything else is opaque.
    if (isWordStart(c)) {
      var j = i + 1;
      while (j < n && isWord(s.codeUnitAt(j))) {
        j++;
      }
      add(_T.word, s.substring(i, j));
      i = j;
      continue;
    }
    // Multi-char operators.
    if (i + 1 < n) {
      final two = s.substring(i, i + 2);
      if (const {
        '<=',
        '>=',
        '<>',
        '!=',
        '==',
        '||',
        '<<',
        '>>',
        '->',
      }.contains(two)) {
        if (two == '->' && i + 2 < n && s[i + 2] == '>') {
          add(_T.op, '->>');
          i += 3;
        } else {
          add(_T.op, two);
          i += 2;
        }
        continue;
      }
    }
    const single = '(),;.=<>+-*/%&|~';
    final ch = String.fromCharCode(c);
    if (single.contains(ch)) {
      add(
        ch == '(' || ch == ')' || ch == ',' || ch == ';' || ch == '.'
            ? _T.punct
            : _T.op,
        ch,
      );
      i++;
      continue;
    }
    opaque('unknown-syntax');
  }
  return toks;
}

/// SQLite keywords that are normalized to upper case.
const Set<String> _keywords = {
  'ABORT', 'ACTION', 'ADD', 'AFTER', 'ALL', 'ALTER', 'ALWAYS', 'ANALYZE', //
  'AND', 'AS', 'ASC', 'ATTACH', 'AUTOINCREMENT', 'BEFORE', 'BEGIN', //
  'BETWEEN', 'BY', 'CASCADE', 'CASE', 'CAST', 'CHECK', 'COLLATE', 'COLUMN',
  'COMMIT', 'CONFLICT', 'CONSTRAINT', 'CREATE', 'CROSS', 'CURRENT',
  'CURRENT_DATE', 'CURRENT_TIME', 'CURRENT_TIMESTAMP', 'DATABASE',
  'DEFAULT', 'DEFERRABLE', 'DEFERRED', 'DELETE', 'DESC', 'DETACH',
  'DISTINCT', 'DO', 'DROP', 'EACH', 'ELSE', 'END', 'ESCAPE', 'EXCEPT',
  'EXCLUDE', 'EXCLUSIVE', 'EXISTS', 'EXPLAIN', 'FAIL', 'FILTER', 'FIRST',
  'FOLLOWING', 'FOR', 'FOREIGN', 'FROM', 'FULL', 'GENERATED', 'GLOB',
  'GROUP', 'GROUPS', 'HAVING', 'IF', 'IGNORE', 'IMMEDIATE', 'IN', 'INDEX',
  'INDEXED', 'INITIALLY', 'INNER', 'INSERT', 'INSTEAD', 'INTERSECT', 'INTO',
  'IS', 'ISNULL', 'JOIN', 'KEY', 'LAST', 'LEFT', 'LIKE', 'LIMIT', 'MATCH',
  'MATERIALIZED', 'NATURAL', 'NO', 'NOT', 'NOTHING', 'NOTNULL', 'NULL',
  'NULLS', 'OF', 'OFFSET', 'ON', 'OR', 'ORDER', 'OTHERS', 'OUTER', 'OVER',
  'PARTITION', 'PLAN', 'PRAGMA', 'PRECEDING', 'PRIMARY', 'QUERY', 'RAISE',
  'RANGE', 'RECURSIVE', 'REFERENCES', 'REGEXP', 'REINDEX', 'RELEASE',
  'RENAME', 'REPLACE', 'RESTRICT', 'RETURNING', 'RIGHT', 'ROLLBACK', 'ROW',
  'ROWS', 'SAVEPOINT', 'SELECT', 'SET', 'STRICT', 'TABLE', 'TEMP',
  'TEMPORARY', 'THEN', 'TIES', 'TO', 'TRANSACTION', 'TRIGGER', 'UNBOUNDED',
  'UNION', 'UNIQUE', 'UPDATE', 'USING', 'VACUUM', 'VALUES', 'VIEW',
  'VIRTUAL', 'WHEN', 'WHERE', 'WINDOW', 'WITH', 'WITHOUT', 'INTEGER',
  'TEXT', 'REAL', 'BLOB', 'NUMERIC',
};
