import 'dart:async';
import 'dart:io';

import '../core/storage_io.dart' as storage;
import 'engine.dart';
import 'torrserver.dart';

Process? _process;

String get _binaryName => Platform.isWindows ? 'torrserver.exe' : 'torrserver';

/// Where the engine binary is: next to the app (release builds), in an
/// environment variable, or — for development on a Mac — in the Apple
/// app's frameworks folder of this repository.
String? get binaryPath {
  final fromEnv = Platform.environment['GRAIN_TORRSERVER'];
  if (fromEnv != null && File(fromEnv).existsSync()) return fromEnv;
  final exe = File(Platform.resolvedExecutable).parent;
  final sep = Platform.pathSeparator;
  final candidates = [
    '${exe.path}$sep$_binaryName',
    '${exe.path}${sep}lib$sep$_binaryName',
    '${exe.parent.path}${sep}Resources$sep$_binaryName',
  ];
  for (final path in candidates) {
    if (File(path).existsSync()) return path;
  }
  if (Platform.isMacOS) {
    var dir = exe;
    for (var i = 0; i < 12; i++) {
      final dev = File('${dir.path}/GrainKit/Frameworks/TorrServer-macOS/torrserver');
      if (dev.existsSync()) return dev.path;
      if (dir.parent.path == dir.path) break;
      dir = dir.parent;
    }
  }
  return null;
}

bool get isSupported => binaryPath != null;

String get _engineDirectory => '${storage.dataDirectory}${Platform.pathSeparator}engine';
File get _pidFile => File('$_engineDirectory${Platform.pathSeparator}torrserver.pid');

Future<int> _freePort(int from) async {
  for (var port = from; port < from + 40; port++) {
    try {
      final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
      await socket.close();
      return port;
    } catch (_) {}
  }
  throw const EngineException('no free port');
}

/// An engine left over from a crashed launch would hold the cache folder.
Future<void> _killStale() async {
  try {
    if (!await _pidFile.exists()) return;
    final pid = int.tryParse((await _pidFile.readAsString()).trim());
    if (pid != null) Process.killPid(pid, ProcessSignal.sigkill);
    await _pidFile.delete();
  } catch (_) {}
}

String get cachePathOrEmpty => cachePath;

String get cachePath => '$_engineDirectory${Platform.pathSeparator}cache';

/// Bytes in the engine's cache folder.
Future<int> cacheBytes() async {
  final dir = Directory(cachePath);
  if (!await dir.exists()) return 0;
  var total = 0;
  await for (final entity in dir.list(recursive: true, followLinks: false)) {
    if (entity is File) {
      try {
        total += await entity.length();
      } catch (_) {}
    }
  }
  return total;
}

Future<void> clearCache() async {
  final dir = Directory(cachePath);
  if (!await dir.exists()) return;
  await for (final entity in dir.list(followLinks: false)) {
    try {
      await entity.delete(recursive: true);
    } catch (_) {}
  }
}

Future<StartedEngine> start({bool upload = true}) async {
  final binary = binaryPath;
  if (binary == null) throw const EngineException('engine binary not found');
  await Directory(_engineDirectory).create(recursive: true);
  await _killStale();
  if (!Platform.isWindows) {
    await Process.run('chmod', ['+x', binary]);
  }
  final port = await _freePort(8090);
  final process = await Process.start(binary, [
    '--port', '$port',
    '--path', _engineDirectory,
    // For this computer only: the engine does not listen on the network.
    '--ip', '127.0.0.1',
    '--logpath', '$_engineDirectory${Platform.pathSeparator}torrserver.log',
  ]);
  _process = process;
  // Output is not needed, but unread pipes would fill up and stall it.
  process.stdout.drain<void>();
  process.stderr.drain<void>();
  await _pidFile.writeAsString('${process.pid}');

  final client = TorrServerClient(port);
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (DateTime.now().isBefore(deadline)) {
    try {
      final version = await client.echo();
      await Directory(cachePath).create(recursive: true);
      await client.applySettings(TorrServerClient.desktopSettings(cachePath, upload: upload));
      _watchExit();
      await _watchdog(process.pid);
      return StartedEngine(client, version);
    } catch (_) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }
  process.kill();
  throw const EngineException('engine did not start');
}

/// A tiny separate process that waits for Grain to exit and then stops the
/// engine — even when Grain is killed or crashes and runs no code of its own.
Future<void> _watchdog(int enginePid) async {
  final app = pid;
  try {
    if (Platform.isWindows) {
      await Process.start('powershell', [
        '-NoProfile', '-WindowStyle', 'Hidden', '-Command',
        'Wait-Process -Id $app -ErrorAction SilentlyContinue; Stop-Process -Id $enginePid -Force -ErrorAction SilentlyContinue',
      ], mode: ProcessStartMode.detached);
    } else {
      await Process.start('/bin/sh', [
        '-c',
        'while kill -0 $app 2>/dev/null; do sleep 1; done; kill -9 $enginePid 2>/dev/null',
      ], mode: ProcessStartMode.detached);
    }
  } catch (_) {}
}

bool _watching = false;

/// The engine goes away with the app.
void _watchExit() {
  if (_watching) return;
  _watching = true;
  for (final signal in [ProcessSignal.sigint, if (!Platform.isWindows) ProcessSignal.sigterm]) {
    try {
      signal.watch().listen((_) async {
        await stop();
        exit(0);
      });
    } catch (_) {}
  }
}

Future<void> stop() async {
  _process?.kill();
  _process = null;
  try {
    await _pidFile.delete();
  } catch (_) {}
}
