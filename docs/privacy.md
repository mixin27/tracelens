# Privacy model

tracelens runs inside apps that hold real user data. These rules are
requirements, not guidelines. Breaking them is a security bug (see
[SECURITY.md](../SECURITY.md)).

## Never captured, in any mode

- Bind values and query arguments
- Row contents and result objects
- Credentials, database file paths
- Raw error messages and stack-frame arguments (errors map to coarse codes)
- Unsanitized SQL, including as a hash or a cache key. Hashing is not redaction
- Any `toString()` of application data

Each database gets a fixed alias (`main`, `cache`), never its path.

## SQL shapes

When a query is captured, a conservative **SQLite-aware tokenizer**:

1. Bounds the input length before parsing.
2. Strips comments.
3. Replaces string, numeric and blob literals and parameters with placeholders.
4. Treats unknown syntax and suspicious quoted identifiers as **opaque**,
   unless a schema allowlist permits them.
5. Coalesces whitespace and list arity, but keeps enough structure to tell
   apart different projections, joins and predicates.

For speed, the sanitizer remembers (at most 256) SQL strings that are
**identical to their own shape**: no literals, parameters other than `?`,
comments or extra whitespace. Such a string carries no data, so every key in
that cache is also a shape text. SQL with literals is never cached, and a test
guards this.

If safety is uncertain, the adapter records **operation only** (`select`,
`insert`...) with no shape. The raw SQL string is never passed to the analyzer
or stored for later redaction.

Shape IDs are local to a session. Comparisons across sessions use the
normalized shape plus the normalizer version.

## Query plans

Plans come only from queries the app registers with `PlanProbe` (see
[rules.md](rules.md)). The probe accepts a single `SELECT` and runs
`EXPLAIN QUERY PLAN` once on the app's own connection. Arguments are not
stored. Plan details are sanitized like shapes: literals become `?`, non-ASCII
details become opaque, and length and node counts are bounded. Imported plans
are decoded and sanitized again. Tools never send SQL to the app.

## Labels

Trace and span names must be **developer-supplied constants** (`feed.load`),
never values derived from user or tenant data.

## Build modes

Capture refuses to start in release/product builds. This is checked in the
core at the lowest initialization path, independent of Flutter, and fails
closed. Disabling capture and tree-shaking the code away are separate claims,
and both are verified separately with real AOT builds.

## Canary tests (release blocker)

A canary suite injects marker values into literals, quoted names, comments,
Unicode text, exception messages, paths, binds, result rows, custom labels and
exporter errors. It then inspects:

- the in-memory buffer and aggregates
- timeline arguments and VM service responses
- exported `.tracelens.json` files
- logs and CLI output

**Any canary found anywhere blocks the release.**
