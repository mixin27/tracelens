// M0 probe: per-isolate VM service extensions with afterSeq paging.
// Run with: dart run --enable-vm-service bin/probe_vm_extension.dart
// Questions:
//  1. Can ext.tracelens.* be registered and called by a VM service client?
//  2. Does paging by afterSeq with a hard page limit work, and what is the
//     cost of a page round trip?
//  3. What happens when no VM service is enabled?
//  4. Does registering the same extension twice throw?
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:isolate' as iso;

import 'package:vm_service/vm_service_io.dart';

const _pageLimit = 200;
final _events = List.generate(
  1000,
  (i) => {'seq': i + 1, 'kind': 'db.call', 'elapsedUs': 100 + i % 50},
);

void _register() {
  dev.registerExtension('ext.tracelens.hello', (method, params) async {
    return dev.ServiceExtensionResponse.result(
      jsonEncode({
        'protocol': [1, 1],
        'generation': 'g1',
        'clock': 'monotonic-us',
        'capabilities': ['db.call'],
      }),
    );
  });
  dev.registerExtension('ext.tracelens.read', (method, params) async {
    final after = int.tryParse(params['afterSeq'] ?? '0') ?? 0;
    final page = _events
        .where((e) => (e['seq'] as int) > after)
        .take(_pageLimit)
        .toList();
    return dev.ServiceExtensionResponse.result(
      jsonEncode({
        'events': page,
        'nextSeq': page.isEmpty ? after : page.last['seq'],
        'more': page.isNotEmpty && (page.last['seq'] as int) < _events.length,
      }),
    );
  });
}

Future<void> main() async {
  _register();
  try {
    _register();
    print('double registration: allowed');
  } catch (e) {
    print('double registration throws: ${e.runtimeType}');
  }

  final info = await dev.Service.getInfo();
  final uri = info.serverWebSocketUri;
  if (uri == null) {
    print(
      'no VM service: extensions registered but unreachable (expected without --enable-vm-service)',
    );
    return;
  }
  final isoId = dev.Service.getIsolateId(iso.Isolate.current)!;
  final client = await vmServiceConnectUri(uri.toString());

  final hello = await client.callServiceExtension(
    'ext.tracelens.hello',
    isolateId: isoId,
  );
  print('hello: ${hello.json}');

  var after = 0, pages = 0, received = 0, maxBytes = 0;
  final sw = Stopwatch()..start();
  while (true) {
    final r = await client.callServiceExtension(
      'ext.tracelens.read',
      isolateId: isoId,
      args: {'afterSeq': '$after'},
    );
    final json = r.json!;
    final bytes = utf8.encode(jsonEncode(json)).length;
    if (bytes > maxBytes) maxBytes = bytes;
    final events = json['events'] as List;
    received += events.length;
    pages++;
    after = json['nextSeq'] as int;
    if (json['more'] != true) break;
  }
  print(
    'paged $received events in $pages pages, ${sw.elapsedMilliseconds} ms total, '
    'max page ${maxBytes ~/ 1024} KiB',
  );
  final ext = (await client.getIsolate(isoId)).extensionRPCs ?? [];
  print(
    'isolate extensionRPCs: ${ext.where((e) => e.startsWith('ext.tracelens'))}',
  );
  await client.dispose();
}
