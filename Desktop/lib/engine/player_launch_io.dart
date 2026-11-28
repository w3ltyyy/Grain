import 'dart:io';

Future<String?> _which(String name) async {
  try {
    final result = await Process.run(Platform.isWindows ? 'where' : 'which', [name]);
    if (result.exitCode != 0) return null;
    final path = (result.stdout as String).split(RegExp(r'\r?\n')).first.trim();
    return path.isEmpty ? null : path;
  } catch (_) {
    return null;
  }
}

Future<String?> openInPlayer(Uri stream, {required String title}) async {
  final url = stream.toString();
  if (Platform.isMacOS) {
    for (final (app, name) in [('IINA', 'IINA'), ('VLC', 'VLC')]) {
      if (await Directory('/Applications/$app.app').exists()) {
        await Process.start('open', ['-a', app, url], mode: ProcessStartMode.detached);
        return name;
      }
    }
  }
  final mpv = await _which('mpv') ??
      (Platform.isWindows ? _existing([r'C:\Program Files\mpv\mpv.exe']) : null);
  if (mpv != null) {
    await Process.start(mpv, ['--force-media-title=$title', url], mode: ProcessStartMode.detached);
    return 'mpv';
  }
  final vlc = await _which('vlc') ??
      (Platform.isWindows
          ? _existing([r'C:\Program Files\VideoLAN\VLC\vlc.exe', r'C:\Program Files (x86)\VideoLAN\VLC\vlc.exe'])
          : null);
  if (vlc != null) {
    await Process.start(vlc, ['--meta-title=$title', url], mode: ProcessStartMode.detached);
    return 'VLC';
  }
  return null;
}

String? _existing(List<String> paths) {
  for (final path in paths) {
    if (File(path).existsSync()) return path;
  }
  return null;
}
