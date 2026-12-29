# tracelens_cli

Validate and summarize exported `.tracelens.json` sessions. No Flutter, no
network.

```bash
dart pub global activate tracelens_cli
tracelens validate run.tracelens.json
tracelens report run.tracelens.json            # text table
tracelens report run.tracelens.json --format json
tracelens findings run.tracelens.json  # rules Q01–Q04
```

Inside this repository, run `dart run tracelens_cli report <file>` instead.

| Exit code | Meaning |
|---|---|
| 0 | Valid / ok |
| 1 | Reserved. No command returns it |
| 2 | Invalid input or usage |
| 3 | Incompatible version or insufficient evidence |

[The rules](https://tracelens.kyawzayartun.com/rules/overview/) explain each finding and the experiment to try.

The report sorts by total time. Totals are sums of durations and can exceed
wall time when calls overlap. Percentiles are histogram bucket bounds.
