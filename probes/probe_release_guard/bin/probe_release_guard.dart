// M0 probe: can core detect product (release/AOT) builds without Flutter,
// and does a const guard let the compiler drop capture code?
// Run JIT:  dart run bin/probe_release_guard.dart
// Run AOT:  dart compile exe bin/probe_release_guard.dart -o build/guard && build/guard
import 'dart:developer' as dev;

const bool kProduct = bool.fromEnvironment('dart.vm.product');

// Unique marker: if this string survives in the AOT binary, the guarded code
// was not tree-shaken.
const _marker = 'TRACELENS_CAPTURE_MARKER_7f3a';

String _startCapture() {
  // Stands in for buffer/VM-bridge setup.
  return _marker;
}

Future<void> main() async {
  print('dart.vm.product = $kProduct');
  if (kProduct) {
    print('capture refused (product build)');
  } else {
    print('capture started: ${_startCapture()}');
  }
  final info = await dev.Service.getInfo();
  print('vm service uri: ${info.serverUri}');
  var registerOk = true;
  try {
    dev.registerExtension(
      'ext.tracelens.hello',
      (m, p) async => dev.ServiceExtensionResponse.result('{}'),
    );
  } catch (e) {
    registerOk = false;
    print('registerExtension threw: ${e.runtimeType}');
  }
  print('registerExtension succeeded: $registerOk');
}
