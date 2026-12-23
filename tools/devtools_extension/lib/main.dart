// DevTools extension entry point. Everything below `TracelensPanel` is plain
// Flutter so it can be tested on the VM; only this file touches DevTools.
import 'package:devtools_extensions/devtools_extensions.dart';
import 'package:material_ui/material_ui.dart';

import 'src/data/controller.dart';
import 'src/ui/panel.dart';

void main() => runApp(const TracelensDevToolsExtension());

/// Root widget registered with DevTools.
class TracelensDevToolsExtension extends StatelessWidget {
  /// Creates the extension.
  const TracelensDevToolsExtension({super.key});

  @override
  // Imports work without a connected app: config.yaml sets
  // `requiresConnection: false`.
  Widget build(BuildContext context) =>
      const DevToolsExtension(child: _Connected());
}

class _Connected extends StatefulWidget {
  const _Connected();

  @override
  State<_Connected> createState() => _ConnectedState();
}

class _ConnectedState extends State<_Connected> {
  final _controller = PanelController();
  bool _wasConnected = false;

  @override
  void initState() {
    super.initState();
    serviceManager.connectedState.addListener(_onConnection);
    _onConnection();
  }

  void _onConnection() {
    final connected = serviceManager.connectedState.value.connected;
    if (connected && !_wasConnected) {
      _controller.connect(_call);
    }
    _wasConnected = connected;
  }

  // Read-only calls on the main isolate. The response body is the JSON map
  // the app's VM bridge returned.
  Future<Map<String, Object?>> _call(
    String method,
    Map<String, String> args,
  ) async {
    final response = await serviceManager.callServiceExtensionOnMainIsolate(
      method,
      args: args,
    );
    final json = response.json;
    if (json == null) throw StateError('Empty response from $method');
    return json.cast<String, Object?>();
  }

  @override
  void dispose() {
    serviceManager.connectedState.removeListener(_onConnection);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Scaffold(body: TracelensPanel(controller: _controller));
}
