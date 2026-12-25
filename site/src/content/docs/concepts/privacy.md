---
title: Privacy
description: What tracelens never captures, and how SQL becomes a safe shape.
---

tracelens runs inside apps that hold real user data. These rules are
requirements: breaking one is treated as a security bug.

## Never captured

- Bind values and query arguments
- Row contents and result objects
- Credentials and database file paths. Each database gets a fixed alias
  (`main`, `cache`)
- Raw error messages and stack-frame arguments. Errors are recorded by type
  name only
- Unsanitized SQL, including as a hash or a cache key. Hashing is not
  redaction
- Any `toString()` of application data

## SQL shapes

When a query is captured, a conservative SQLite-aware tokenizer:

1. bounds the input length before parsing
2. strips comments
3. replaces string, number and blob literals and parameters with `?`
4. treats unknown syntax and suspicious quoted identifiers as **opaque**,
   unless a schema allowlist permits them
5. collapses whitespace and list arity (`IN (?+)`), but keeps enough structure
   to tell different projections, joins and predicates apart

```dart
SqlSanitizer()
    .sanitize("SELECT * FROM t WHERE name = 'Ann' AND id IN (1,2,3)")
    .text;
// SELECT * FROM t WHERE name = ? AND id IN (?+)
```

If safety is uncertain, the adapter records the **operation only** (`select`,
`insert`) with no shape. For a strict policy, pass `identifierAllowlist` with
your schema's table and column names.

For speed, the sanitizer remembers up to 256 SQL strings that are identical
to their own shape (no literals or comments). Such a string carries no data,
so every key in that cache is already a shape. SQL with literals is never
cached.

## Labels and attributes

Trace and span names must be code constants (see
[Traces and spans](/guides/traces/)). Attributes accept only strings, numbers
and booleans, and long strings are truncated.

## Query plans

Plans come only from queries the app registers with `PlanProbe`. Arguments
are not stored, and plan details are sanitized like shapes. Tools never send
SQL to the app.

## Build modes

Capture refuses to start in release and product builds. This is checked in
the core, independent of Flutter, and fails closed. Disabling capture and
tree-shaking the code away are separate claims, and both are verified with
real AOT and release builds.

## Canary tests

A canary suite injects marker values into literals, quoted names, comments,
Unicode text, exception messages, paths, binds, result rows and labels. It
then inspects the buffer, aggregates, VM service responses, exported files,
logs and CLI output. Any canary found anywhere blocks a release.

Found a leak? Report it privately, as described in the repository's
[security policy](https://github.com/mixin27/tracelens/blob/main/SECURITY.md).
