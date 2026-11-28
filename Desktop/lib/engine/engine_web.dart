import 'engine.dart';

/// The browser preview has no engine: it cannot start processes.
bool get isSupported => false;

Future<StartedEngine> start({bool upload = true}) => throw UnsupportedError('No engine in the browser');

Future<int> cacheBytes() async => 0;

Future<void> clearCache() async {}

Future<void> stop() async {}

String get cachePathOrEmpty => '';
