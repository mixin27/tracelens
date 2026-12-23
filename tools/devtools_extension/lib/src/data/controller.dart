import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:tracelens/session.dart';

import 'live_client.dart';

/// Largest file the panel imports (same limit as the CLI).
const int maxImportBytes = 64 * 1024 * 1024;

/// What the panel is showing.
enum PanelStatus {
  /// Not connected and nothing imported.
  idle,

  /// Talking to the app for the first time.
  connecting,

  /// The app runs a tracelens version with an incompatible protocol.
  incompatible,

  /// Connected, but the app has no tracelens session (capture off, release
  /// build, or no `TraceLens.local()` yet).
  noSession,

  /// Mirroring a live session.
  live,

  /// Live session, but updates are paused in the panel only.
  frozen,

  /// The connection failed; retrying.
  disconnected,

  /// Showing an imported `.tracelens.json` file.
  imported,
}

/// Holds panel state. UI widgets listen to it; it has no widget code.
final class PanelController extends ChangeNotifier {
  /// Creates a controller. [pollInterval] is how often a live session is
  /// refreshed.
  PanelController({this.pollInterval = const Duration(seconds: 1)});

  /// Refresh period for live sessions.
  final Duration pollInterval;

  PanelStatus _status = PanelStatus.idle;
  String? _message;
  List<String> _problems = const [];
  SessionSummary? _summary;
  HelloResult? _hello;
  String? _session;
  String? _importName;
  int _lost = 0;
  int _trimmed = 0;
  int _restarts = 0;
  DateTime? _updatedAt;

  ExtensionCall? _call;
  LiveSessionClient? _client;
  Timer? _timer;
  bool _busy = false;
  bool _disposed = false;

  /// Current status.
  PanelStatus get status => _status;

  /// Explanation for the current status, if any.
  String? get message => _message;

  /// Validation problems of a rejected import.
  List<String> get problems => _problems;

  /// Summary of the snapshot on screen (live or imported), if any.
  SessionSummary? get summary => _summary;

  /// Snapshot on screen.
  SessionSnapshot? get snapshot => _summary?.snapshot;

  /// Sessions advertised by the app.
  List<LiveSessionInfo> get sessions => _hello?.sessions ?? const [];

  /// tracelens version in the connected app.
  String? get appToolVersion => _hello?.toolVersion;

  /// Mirrored session ID.
  String? get session => _session;

  /// File name of the imported session.
  String? get importName => _importName;

  /// Events the app evicted before the panel read them.
  int get lostEvents => _lost;

  /// Events the panel dropped to stay within its own limit.
  int get trimmedEvents => _trimmed;

  /// How many times the app cleared or stopped the session while mirrored.
  int get restarts => _restarts;

  /// Time of the last successful live update.
  DateTime? get updatedAt => _updatedAt;

  /// Whether a live connection is available to return to.
  bool get canGoLive => _call != null;

  /// Connects to the app through [call] and starts mirroring.
  Future<void> connect(ExtensionCall call) async {
    _call = call;
    _set(PanelStatus.connecting, null);
    await _discover();
  }

  /// Mirrors [session] instead of the current one.
  Future<void> selectSession(String session) async {
    if (_call == null || session == _session) return;
    _startSession(session);
    await pollNow();
  }

  /// Pauses updates in the panel. The app keeps recording.
  void freeze() {
    if (_status != PanelStatus.live) return;
    _timer?.cancel();
    _set(
      PanelStatus.frozen,
      'View frozen. The app keeps recording; resume to catch up.',
    );
  }

  /// Resumes live updates after [freeze] or an import.
  Future<void> resume() async {
    if (_call == null) return;
    _importName = null;
    if (_client == null) {
      _set(PanelStatus.connecting, null);
      await _discover();
      return;
    }
    _set(PanelStatus.live, null);
    _schedule();
    await pollNow();
  }

  /// Imports a `.tracelens.json` file. Live updates stop until [resume].
  ///
  /// The file is untrusted: size is checked first, then it is decoded and
  /// validated by [SessionSnapshot.fromJson]. A rejected file leaves the
  /// current view unchanged and reports [problems].
  bool importBytes(String name, List<int> bytes) {
    _problems = const [];
    if (bytes.length > maxImportBytes) {
      _problems = [
        'File is larger than ${maxImportBytes ~/ (1024 * 1024)} MiB.',
      ];
      notifyListeners();
      return false;
    }
    try {
      final json = jsonDecode(utf8.decode(bytes));
      final snapshot = SessionSnapshot.fromJson(json);
      _timer?.cancel();
      _summary = SessionSummary.of(snapshot);
      _importName = name;
      _set(PanelStatus.imported, null);
      return true;
    } on SessionFormatException catch (e) {
      _problems = e.unsupportedVersion
          ? ['Unsupported session schema. ${e.problems.join(' ')}']
          : e.problems.take(20).toList();
    } on FormatException catch (e) {
      _problems = ['Not valid JSON/UTF-8: ${e.message}'];
    }
    notifyListeners();
    return false;
  }

  /// Dismisses import problems.
  void clearProblems() {
    _problems = const [];
    notifyListeners();
  }

  /// Refreshes the live session once (also used by tests).
  Future<void> pollNow() async {
    final client = _client;
    if (client == null || _busy || _disposed) return;
    _busy = true;
    try {
      final update = await client.poll();
      if (_disposed || client != _client) return;
      if (_status == PanelStatus.live ||
          _status == PanelStatus.connecting ||
          _status == PanelStatus.disconnected) {
        _summary = SessionSummary.of(update.snapshot);
        _lost = update.lostEvents;
        _trimmed = update.trimmedEvents;
        if (update.restarted) _restarts++;
        _updatedAt = DateTime.now();
        _set(PanelStatus.live, null);
      }
    } on SessionFormatException catch (e) {
      _set(
        PanelStatus.disconnected,
        'The app sent session data that failed validation: '
        '${e.problems.take(3).join('; ')}',
      );
    } catch (e) {
      if (_status == PanelStatus.live || _status == PanelStatus.connecting) {
        _set(
          PanelStatus.disconnected,
          'Lost contact with the app (${e.runtimeType}). Retrying.',
        );
        // The session may be gone (hot restart); rediscover.
        _client = null;
        unawaited(_retryDiscover());
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _retryDiscover() async {
    await Future<void>.delayed(pollInterval * 2);
    if (!_disposed && _client == null && _status == PanelStatus.disconnected) {
      await _discover();
    }
  }

  Future<void> _discover() async {
    final call = _call;
    if (call == null || _disposed) return;
    try {
      final hello = await LiveSessionClient.hello(call);
      _hello = hello;
      if (!hello.compatible) {
        _set(
          PanelStatus.incompatible,
          'The app uses tracelens ${hello.toolVersion} (VM protocol '
          '${hello.protocolMin}-${hello.protocolMax}); this panel needs '
          'protocol $panelProtocolVersion. Use matching versions or export '
          'a session file and import it.',
        );
        return;
      }
      if (hello.sessions.isEmpty) {
        _set(
          PanelStatus.noSession,
          'No tracelens session in the main isolate. Capture is off by '
          'default, refused in release builds, and starts with '
          'TraceLens.local().',
        );
        unawaited(_retryDiscover2());
        return;
      }
      final pick = hello.sessions.firstWhere(
        (s) => s.enabled,
        orElse: () => hello.sessions.first,
      );
      _startSession(pick.session);
      await pollNow();
    } catch (e) {
      _set(
        PanelStatus.noSession,
        'tracelens is not available in this app (${e.runtimeType}). Add a '
        'tracelens adapter and run a debug or profile build.',
      );
      unawaited(_retryDiscover2());
    }
  }

  // While no session exists, look again periodically.
  Future<void> _retryDiscover2() async {
    await Future<void>.delayed(pollInterval * 2);
    if (!_disposed && _status == PanelStatus.noSession) await _discover();
  }

  void _startSession(String session) {
    _session = session;
    _client = LiveSessionClient(_call!, session);
    _lost = 0;
    _trimmed = 0;
    _restarts = 0;
    _summary = null;
    _set(PanelStatus.connecting, null);
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = Timer.periodic(pollInterval, (_) => pollNow());
  }

  void _set(PanelStatus status, String? message) {
    _status = status;
    _message = message;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
