---
title: How findings work
description: What a finding contains, and how severity and confidence differ.
---

tracelens 1.0 ships four SQL rules. They are a pure function of a session
(`analyzeSql` in `package:tracelens_sql`), so `tracelens findings` and the
DevTools **Findings** tab always report the same thing for the same file.

| Rule | Looks for |
|---|---|
| [Q01](/rules/q01/) | A slow call, or one query shape taking most of the database time |
| [Q02](/rules/q02/) | The same read repeated under one parent span (possible N+1) |
| [Q03](/rules/q03/) | Large results, or repeated reads without a limit |
| [Q04](/rules/q04/) | A captured plan with a full table scan or a temporary B-tree |

## What a finding contains

- a stable rule ID and version (`Q02 v1`)
- a key: rule, shape and parent
- **severity**: how much observed time is involved (impact)
- **confidence**: how good the evidence is
- the measured numbers
- up to 20 evidence events, by sequence number
- limitations, an experiment to try, and how to recheck it

Severity and confidence are kept separate on purpose. A high-impact finding
can have low confidence (for example, when events were evicted), and the
other way round.

## When a rule cannot run

Rules that cannot run say why ("skipped") instead of staying silent: for
example, Q04 without any captured plan, or with a plan whose nodes tracelens
does not recognize.

## Findings are hypotheses

A finding says where to look and what to try. Change one thing, record the
same operation again, and compare. Each rule page lists the experiment.
