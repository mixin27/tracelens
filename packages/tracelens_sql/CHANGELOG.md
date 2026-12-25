## 1.0.0

First release: a development-time profiler (capture refuses to start in release builds).

### Development history (M1–M5)

- M2: derived shapes, cursor and open events, nested-adapter guard.
- M4: SQLite plan model and parser, PlanProbe, rules Q01–Q04 (analyzeSql, RuleConfig).
- M5: SqlSanitizer remembers SQL that is identical to its own shape (no literals), so parameterized statements are not re-tokenized.
