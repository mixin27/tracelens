# Contributing to tracelens

Thanks for your interest! tracelens has just reached 1.0, so design discussion,
bug reports from real apps and device testing are just as valuable as code.

## Ways to help

- **Discuss design.** Comment on open issues and ADRs in [docs/adr](docs/adr/).
- **Improve the docs site.** Pages are Markdown in [site/src/content/docs](site/src/content/docs/); `cd site && npm ci && npm run dev` to preview. Every page has an "Edit page" link.
- **Report driver behavior.** Tell us about real Drift or sqflite setups:
  isolates, transactions, large tables.
- **Write code.** Pick an issue labeled `good first issue` or `help wanted`, and
  say you are taking it before you start.

## Ground rules

1. **Privacy first.** Never add code that stores bind values, row contents,
   database paths, raw error text or unsanitized SQL. See
   [docs/privacy.md](docs/privacy.md). A canary test that leaks blocks a merge.
2. **Never change application behavior.** Adapters must return the same results,
   errors, stack traces and transaction semantics as the uninstrumented call.
3. **No unverified claims.** If a number was not measured, do not show it.
   Mark it unavailable instead.
4. **Significant decisions get an ADR.** Copy the format of an existing file in
   `docs/adr/`.
5. **Public text describes the present.** READMEs, changelogs,
   `COMPATIBILITY.md`, package descriptions, the docs site and code comments
   say what tracelens does now. Plans, milestones and decisions belong in
   `docs/`. CI runs `dart run tool/check_public_text.dart`.

## Repository setup

This is a [Dart pub workspace](https://dart.dev/tools/pub/workspaces) (no Melos).

```bash
git clone https://github.com/mixin27/tracelens.git
cd tracelens
flutter pub get       # the workspace includes a Flutter example app
```

### Creating packages and apps

Always scaffold with the official CLIs. Do not hand-write package skeletons.

```bash
dart create -t package packages/<name>          # pure Dart library
dart create -t cli packages/<name>              # Dart command-line tool
dart create -t console examples/<name>          # Dart example program
flutter create --template=package packages/<name>   # Flutter-dependent library
flutter create examples/<name>                  # Flutter example app
```

After you create a package, add `resolution: workspace` to its `pubspec.yaml`,
align the SDK constraint with the root, list it under `workspace:` in the root
`pubspec.yaml`, and remove template sample code.

## Before opening a pull request

```bash
dart format --set-exit-if-changed .
dart analyze            # flutter analyze for Flutter packages
dart test               # flutter test for Flutter packages
```

- Keep PRs focused, and include tests for the behavior you changed.
- Update docs when you change public API or behavior.
- Use [Conventional Commits](https://www.conventionalcommits.org/) for PR
  titles, e.g. `feat(drift): record batch item counts`.

## Code of conduct

This project follows the [Contributor Covenant](CODE_OF_CONDUCT.md).
