---
title: Isolates
description: Link work across isolates with a context token you pass yourself.
---

Each isolate has its own lens and its own bounded buffer. Within an isolate,
context flows through zone values. Across isolates, nothing is linked unless
you pass a small **context token** over a channel you already own.

```dart
// In the sending isolate, inside a trace:
port.send({'job': job, 'trace': lens.exportContext()?.toJson()});

// In the worker isolate, with its own lens:
await workerLens.runWithContext(
  TraceContext.tryParse(message['trace']),
  () => process(message['job']),
);
```

- The token holds only the session, trace and span IDs, all safe labels.
  `tryParse` rejects anything else and returns `null`, and a `null` context
  simply runs the body unlinked.
- Spans created under a remote context carry session-qualified IDs
  (`<session>:<id>`), so a tool can join the two sessions.
- `runWithContextSync` is the synchronous version.

## Background database executors

Drift's background executors (`driftDatabase`,
`NativeDatabase.createInBackground`) need no token: the interceptor runs on
the calling isolate, so calls are attributed to the span that made them. The
measured time includes the isolate hop.
