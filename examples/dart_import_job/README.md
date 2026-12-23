# dart_import_job (example)

A standalone Dart program, with no Flutter, that imports 12,000 synthetic
issues with Drift, then profiles a feed: the first page, an N+1 label lookup
compared with a grouped query, mapping, and keyset pagination after adding an
index.

```bash
dart run bin/dart_import_job.dart            # writes build/issue_feed.tracelens.json
dart run tracelens_cli report build/issue_feed.tracelens.json
dart test                                    # checks the reference fixture values
```
