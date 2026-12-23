# 0004 · Pub workspace, official create CLIs, no Melos

- **Status:** Accepted
- **Date:** 2026-12-22

## Context

The repository holds several Dart packages, one Flutter web app (the DevTools
extension) and example apps. Dart 3.6+ supports pub workspaces natively.

## Decision

- Use a **pub workspace**: a root `pubspec.yaml` with a `workspace:` list, and
  `resolution: workspace` in each member. No Melos.
- **Scaffold every package and app with the official CLIs** (`dart create -t
  package|cli|console`, `flutter create --template=package|app`). After
  creation, the only edits are workspace wiring, SDK constraint alignment and
  removing template sample code.
- Create packages only when a milestone needs them.
- Pure-Dart packages must not depend on Flutter. A clean-consumer check in CI
  verifies that they resolve with only the Dart SDK, outside the workspace.

## Consequences

- Resolving the whole workspace may require Flutter, because of the extension
  and examples.
- CI runs both `pub get` and `pub downgrade` to test the latest and lowest
  dependency versions.
