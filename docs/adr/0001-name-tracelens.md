# 0001 · Name the project tracelens

- **Status:** Accepted
- **Date:** 2026-12-22

## Context

The working name was "DBLens". `db_lens` already exists on pub.dev, and pub.dev
treats names that differ only by underscores as the same name, so `dblens` is
unavailable too. The project is also meant to grow beyond databases (HTTP,
isolates, other sources of latency).

## Decision

Use **`tracelens`** as the umbrella name. Packages follow the pattern
`tracelens` (core) and `tracelens_<module>`: `tracelens_sql`, `tracelens_drift`,
`tracelens_sqflite`, `tracelens_cli`, and later e.g. `tracelens_http`.
`tracelens` and `trace_lens` were both unregistered on pub.dev on 2026-12-22.

## Consequences

- The core must stay generic (traces/spans), with no database concepts baked in.
- Package names should be claimed on pub.dev before the first public announcement.
