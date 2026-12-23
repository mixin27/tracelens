#!/usr/bin/env bash
# Verifies that the pure-Dart packages resolve, run and compile without Flutter,
# outside the workspace, and that capture is refused in a Dart AOT build.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DART="${DART_SDK_BIN:-dart}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin" "$WORK/web"

cat > "$WORK/pubspec.yaml" <<YAML
name: clean_consumer
publish_to: none
environment:
  sdk: ^3.12.0
dependencies:
  tracelens: {path: $ROOT/packages/tracelens}
  tracelens_drift: {path: $ROOT/packages/tracelens_drift}
  tracelens_sqflite: {path: $ROOT/packages/tracelens_sqflite}
  sqflite_common_ffi: ^2.4.8
  drift: ^2.36.0
  sqlite3: ^3.9.3
dependency_overrides:
  tracelens: {path: $ROOT/packages/tracelens}
  tracelens_sql: {path: $ROOT/packages/tracelens_sql}
YAML

cat > "$WORK/bin/main.dart" <<'DART'
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:tracelens/tracelens.dart';
import 'package:tracelens_drift/tracelens_drift.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as sq;
import 'package:tracelens_sqflite/tracelens_sqflite.dart';

class Db extends GeneratedDatabase {
  Db(super.e);
  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];
  @override
  int get schemaVersion => 1;
}

Future<void> main() async {
  final lens = TraceLens.local();
  final db = Db(NativeDatabase.memory()
      .interceptWith(TraceLensDriftInterceptor(lens)));
  await lens.trace('consumer.run', () => db.customSelect('SELECT 1').get());
  await db.close();
  sq.sqfliteFfiInit();
  final sdb = await TraceLensSqflite.wrapFactory(
    sq.databaseFactoryFfiNoIsolate,
    lens,
  ).openDatabase(sq.inMemoryDatabasePath);
  await sdb.rawQuery('SELECT 1');
  await sdb.close();
  print('enabled=${lens.isEnabled} events=${lens.snapshot().events.length}');
  lens.dispose();
}
DART

cat > "$WORK/web/main.dart" <<'DART'
import 'package:tracelens/session.dart';
import 'package:tracelens/tracelens.dart';
void main() => print([sessionSchemaVersion, TraceLens.off().isEnabled]);
DART

cd "$WORK"
env -u FLUTTER_ROOT "$DART" pub get >/dev/null
if grep -q "flutter" pubspec.lock; then
  echo "FAIL: Flutter packages were resolved"; exit 1
fi

echo "== JIT (capture expected on)"
out="$(env -u FLUTTER_ROOT "$DART" run bin/main.dart)"
echo "$out"
[[ "$out" == "enabled=true events=4" ]] || { echo "FAIL: JIT capture"; exit 1; }

echo "== Web compile of core libraries"
env -u FLUTTER_ROOT "$DART" compile js web/main.dart -o web/out.js >/dev/null

echo "== AOT (capture expected refused, bridge tree-shaken)"
env -u FLUTTER_ROOT "$DART" build cli -t bin/main.dart -o build_out >/dev/null
out="$(build_out/bundle/bin/main)"
echo "$out"
[[ "$out" == "enabled=false events=0" ]] || { echo "FAIL: AOT guard"; exit 1; }
if strings build_out/bundle/bin/main | grep -q 'ext.tracelens.read'; then
  echo "FAIL: VM bridge code present in AOT binary"; exit 1
fi
echo "clean consumer: OK"
