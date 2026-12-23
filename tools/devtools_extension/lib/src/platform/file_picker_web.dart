import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'file_picker.dart';

/// Opens the browser file chooser and reads the chosen file. Reading happens
/// only in the browser; nothing is uploaded.
Future<PickedFile?> pickSessionFile() async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = '.json,application/json';
  final done = Completer<PickedFile?>();
  input.onchange = (web.Event _) {
    final file = input.files?.item(0);
    if (file == null) {
      done.complete(null);
      return;
    }
    file.arrayBuffer().toDart.then(
      (buffer) =>
          done.complete((name: file.name, bytes: buffer.toDart.asUint8List())),
      onError: done.completeError,
    );
  }.toJS;
  input.oncancel = (web.Event _) {
    if (!done.isCompleted) done.complete(null);
  }.toJS;
  input.click();
  return done.future;
}
