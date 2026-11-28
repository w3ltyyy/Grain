import 'package:flutter/foundation.dart';

import 'engine_web.dart' if (dart.library.io) 'engine_io.dart' as impl;
import 'torrserver.dart';

enum EngineState { stopped, starting, running, failed, unsupported }

/// The built-in engine: TorrServer started by the app as a separate process,
/// listening on this computer only, like in Grain for Mac.
class Engine extends ChangeNotifier {
  Engine._();
  static final instance = Engine._();

  EngineState state = EngineState.stopped;
  String? version;
  String? error;
  TorrServerClient? client;
  Future<TorrServerClient>? _starting;

  bool get isSupported => impl.isSupported;

  /// Starts the engine once and returns its client; later calls reuse it.
  Future<TorrServerClient> ensureRunning() {
    final client = this.client;
    if (client != null && state == EngineState.running) return Future.value(client);
    return _starting ??= _start().whenComplete(() => _starting = null);
  }

  Future<TorrServerClient> _start() async {
    if (!impl.isSupported) {
      state = EngineState.unsupported;
      notifyListeners();
      throw const EngineException('unsupported');
    }
    state = EngineState.starting;
    error = null;
    notifyListeners();
    try {
      final started = await impl.start();
      client = started.client;
      version = started.version;
      state = EngineState.running;
      notifyListeners();
      return started.client;
    } catch (e) {
      state = EngineState.failed;
      error = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> stop() async {
    await impl.stop();
    client = null;
    state = EngineState.stopped;
    notifyListeners();
  }
}

class StartedEngine {
  final TorrServerClient client;
  final String version;
  const StartedEngine(this.client, this.version);
}
