#!/usr/bin/env bash
# Builds the DevTools extension into packages/tracelens/extension/devtools and
# validates it. The build is generated (kept out of git, published via the
# root .pubignore). Run before a live check or `dart pub publish --dry-run`.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/tools/devtools_extension"
dart run devtools_extensions build_and_copy \
  --source=. --dest="$ROOT/packages/tracelens/extension/devtools"
cd "$ROOT"
out="$(dart run devtools_extensions validate --package=packages/tracelens)"
echo "$out"
[[ "$out" == *"Extension validation successful"* ]] || exit 1
