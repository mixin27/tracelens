// Checks that public text describes only what exists today.
//
// Public text is what users read: READMEs, CHANGELOGs, COMPATIBILITY.md,
// package descriptions, the pages of the documentation site, and the comments
// and text of library, tool and example code. It must not contain milestone
// IDs, roadmap or plan wording, promises, or links to the maintainer documents
// in docs/ (roadmap, ADRs, archived spec). `docs/` and `probes/` are exempt.
//
// Usage, from the repository root:
//
//   dart run tool/check_public_text.dart
//
// Exits 1 and lists each phrase when it finds one. It first checks itself
// against known samples, so a broken pattern fails loudly instead of passing.
import 'dart:io';

final _planning = [
  RegExp(r'\bM(?:10|\d)\b'),
  RegExp(r'\b(?:milestone|roadmap|planned)s?\b', caseSensitive: false),
  RegExp(r'\bpost-1\.0\b', caseSensitive: false),
  RegExp(r'\bcoming (?:soon|later|in)\b', caseSensitive: false),
  RegExp(
    r'\b(?:later|future|upcoming|next) (?:phase|release|version|update)s?\b',
    caseSensitive: false,
  ),
  RegExp(r'\bnot (?:yet )?(?:implemented|validated)\b', caseSensitive: false),
  RegExp(r'\b(?:spec|specification) section\b', caseSensitive: false),
  RegExp(r'\boriginal-spec\b'),
  RegExp(r'\bADRs?\b'),
  RegExp(r'docs/(?:adr|archive|roadmap)'),
  RegExp(r'\bTODO\b'),
];

/// Returns the planning phrases in [text], or an empty list.
List<String> findPlanningText(String text) => [
  for (final pattern in _planning)
    for (final match in pattern.allMatches(text)) match.group(0)!,
];

// docs/ and probes/ are maintainer material.
const _ignoredDirs = {'build', 'dist', 'node_modules', 'docs', 'probes'};
const _codeRoots = {'packages', 'tools', 'examples', 'benchmarks'};

bool _isPublic(List<String> parts) {
  final name = parts.last;
  if (RegExp(r'^(README|CHANGELOG|COMPATIBILITY).*\.md$').hasMatch(name)) {
    return true;
  }
  if (parts.first == 'site' && RegExp(r'\.mdx?$').hasMatch(name)) return true;
  if (name == 'pubspec.yaml') return true;
  if (name.endsWith('.dart') && _codeRoots.contains(parts.first)) {
    return parts.contains('lib') ||
        parts.contains('bin') ||
        parts.contains('example') ||
        parts.first == 'examples';
  }
  return false;
}

/// Only the `description:` of a pubspec is public.
String _publicPart(List<String> parts, String text) {
  if (parts.last != 'pubspec.yaml') return text;
  final match = RegExp(
    r'^description:(.*(?:\n[ \t]+.*)*)',
    multiLine: true,
  ).firstMatch(text);
  return match?.group(1) ?? '';
}

/// The site's compatibility page must say the same as COMPATIBILITY.md.
List<String> checkCompatibilityCopy(Directory root) {
  final source = File('${root.path}/COMPATIBILITY.md');
  final page = File(
    '${root.path}/site/src/content/docs/reference/compatibility.md',
  );
  if (!source.existsSync() || !page.existsSync()) return const [];
  String body(String text, RegExp start) =>
      text.substring(start.firstMatch(text)?.end ?? 0).trim();
  final a = body(
    source.readAsStringSync(),
    RegExp(r'^# .*\n\n.*\n', multiLine: true),
  );
  final b = body(page.readAsStringSync(), RegExp(r'^---\n[\s\S]*?\n---\n'));
  return a == b
      ? const []
      : [
          'site/src/content/docs/reference/compatibility.md differs from '
              'COMPATIBILITY.md. Copy the sections below its first paragraph.',
        ];
}

List<String> checkPublicText(Directory root) {
  final problems = <String>[];
  final base = root.absolute.path;
  for (final file in _files(root.absolute)) {
    final relative = file.path.substring(base.length + 1);
    final parts = relative.split(Platform.pathSeparator);
    if (!_isPublic(parts)) continue;
    final text = _publicPart(parts, file.readAsStringSync());
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      for (final phrase in findPlanningText(lines[i]).toSet()) {
        problems.add('$relative:${i + 1}: "$phrase"');
      }
    }
  }
  return problems;
}

Iterable<File> _files(Directory directory) sync* {
  for (final entity in directory.listSync(followLinks: false)) {
    final name = entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    if (entity is File) yield entity;
    if (entity is Directory &&
        !name.startsWith('.') &&
        !_ignoredDirs.contains(name)) {
      yield* _files(entity);
    }
  }
}

void _selfTest() {
  const flagged = [
    'Offline support arrives in M6.',
    'See the roadmap.',
    'Reserved for compare, post-1.0.',
    'Coming soon.',
    'iOS: not yet validated',
    'see docs/adr/0001',
    'Fixture from original-spec.md',
    'Discuss it in an ADR.',
    'TODO',
  ];
  const clean = [
    'Uses MP3, HTTP2 and 10M rows. The next page loads.',
    'Rules Q01–Q04 point out likely problems.',
    'Imports are validated as untrusted input.',
    'Future<void> main() async {}',
  ];
  final missed = [
    for (final s in flagged)
      if (findPlanningText(s).isEmpty) s,
  ];
  final wrong = [
    for (final s in clean)
      if (findPlanningText(s).isNotEmpty) s,
  ];
  if (missed.isNotEmpty || wrong.isNotEmpty) {
    stderr.writeln('check_public_text self-test failed.');
    for (final s in missed) {
      stderr.writeln('  not flagged: $s');
    }
    for (final s in wrong) {
      stderr.writeln('  flagged: $s');
    }
    exit(2);
  }
}

void main(List<String> args) {
  _selfTest();
  final root = Directory(args.isEmpty ? '.' : args.first);
  final problems = [...checkPublicText(root), ...checkCompatibilityCopy(root)];
  if (problems.isEmpty) {
    stdout.writeln('Public text: no planning text found.');
    return;
  }
  stderr.writeln('Public text must describe what exists today. Problems:');
  problems.forEach(stderr.writeln);
  stderr.writeln(
    'Plans, milestones and decisions belong in docs/, which users do not read.',
  );
  exitCode = 1;
}
