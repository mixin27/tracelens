import 'dart:io';

import 'package:tracelens_cli/tracelens_cli.dart';

Future<void> main(List<String> arguments) async {
  exitCode = await runCli(arguments, out: stdout, err: stderr);
}
