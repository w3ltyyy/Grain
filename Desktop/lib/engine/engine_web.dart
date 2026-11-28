import 'engine.dart';

/// The browser preview has no engine: it cannot start processes.
bool get isSupported => false;

Future<StartedEngine> start() => throw UnsupportedError('No engine in the browser');

Future<void> stop() async {}
