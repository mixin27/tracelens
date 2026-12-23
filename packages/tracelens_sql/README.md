# tracelens_sql

SQL support for [tracelens](../../README.md). Driver adapters use it, and
applications rarely use it directly.

- `SqlSanitizer` is a conservative, SQLite-aware tokenizer. It turns SQL into
  a privacy-safe **shape**: literals and parameters become `?`, comments are
  removed, list arity is collapsed (`IN (?+)`), and when parsing is uncertain
  only the operation is kept. Raw SQL is never stored.
- `SqlRecorder` records `db.call`, `db.transaction` and `db.batch` events with
  the shape ID, operation and row counts.

```dart
SqlSanitizer().sanitize("SELECT * FROM t WHERE name = 'Ann' AND id IN (1,2,3)").text;
// SELECT * FROM t WHERE name = ? AND id IN (?+)
```

Quoted identifiers are kept when they look like code names and are not in a
literal position. In SQLite an unknown double-quoted word can be a string
literal. For a strict policy, pass `identifierAllowlist` with your schema's
table and column names.

Pure Dart. Compiles for the VM and the web.
