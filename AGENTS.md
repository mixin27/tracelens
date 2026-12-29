# Instructions for coding agents

These instructions apply to Claude Code, Codex and any other agent working in
this repository. Human contributors should read CONTRIBUTING.md.

## Read first

- `docs/roadmap.md` shows the current milestone and its exit evidence. Work on
  **one approved milestone at a time**.
- `docs/architecture.md`, `docs/privacy.md`, `docs/drivers.md`, `docs/adr/`.
- `docs/archive/original-spec.md` is the historical full spec. Use it for
  background, but the docs above take precedence where they differ.

## Hard rules

1. **Scaffold with official CLIs only.** Use `dart create -t package|cli|console`
   and `flutter create --template=package|app`. After creating a package, only
   add `resolution: workspace`, align the SDK constraint, register it in the
   root `workspace:` list and delete template sample code. Never hand-write a
   package skeleton.
2. **Privacy.** Never store or log bind values, rows, raw SQL, paths or error
   text. Any new capture path needs a canary test.
3. **Never change app behavior.** Preserve results, errors, stack traces and
   transaction semantics.
4. **Verify APIs.** Check driver and DevTools APIs against the resolved package
   source or official docs before you use them. Examples in the docs are
   proposals, not existing APIs.
5. **Synthetic data only.** Never use private databases, and never upload data.
6. **No publishing.** Never run `dart pub publish` without `--dry-run`.
   Publishing is a maintainer action.
7. Preserve unrelated changes. Do not scaffold packages a milestone does not need.
8. **Public text stays free of planning content.** READMEs, CHANGELOGs,
   COMPATIBILITY.md, pubspec descriptions, the site (`site/`), code comments in
   `lib/` and `bin/`, and examples describe only what exists today. No
   milestone IDs (M1, M2, ...), roadmap or plan wording, promises, or spec
   references. Do not link to `docs/roadmap.md`, `docs/adr/` or
   `docs/archive/` from them. `dart run tool/check_public_text.dart` enforces
   it. Plans and evidence belong in `docs/`.

## Before finishing a session

Run the checks that apply:

```bash
dart format --set-exit-if-changed .
dart run tool/check_public_text.dart
dart analyze            # flutter analyze for Flutter packages
dart test               # flutter test for Flutter packages
```

Then record in `docs/roadmap.md` (status) and the relevant ADR: the commands
you ran, SDK versions, measured results, untested targets (e.g. "physical iOS
device: pending") and decisions that need review.
