import 'dart:convert';
import 'dart:io';

/// The app data folder for this platform.
String get dataDirectory {
  final env = Platform.environment;
  if (Platform.isWindows) {
    return '${env['APPDATA'] ?? env['USERPROFILE'] ?? '.'}\\Grain';
  }
  if (Platform.isMacOS) {
    return '${env['HOME']}/Library/Application Support/Grain Desktop';
  }
  final xdg = env['XDG_DATA_HOME'];
  return '${xdg != null && xdg.isNotEmpty ? xdg : '${env['HOME']}/.local/share'}/grain';
}

File _file(String name) => File('$dataDirectory${Platform.pathSeparator}$name.json');

Future<Map<String, dynamic>?> read(String name) async {
  try {
    final file = _file(name);
    if (!await file.exists()) return null;
    return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}

/// Written through a temporary file and a rename: a crash mid-write must not
/// leave a half-written document behind.
Future<void> write(String name, Map<String, dynamic> value) async {
  final file = _file(name);
  await file.parent.create(recursive: true);
  final temporary = File('${file.path}.tmp');
  await temporary.writeAsString(const JsonEncoder.withIndent('  ').convert(value), flush: true);
  if (!Platform.isWindows) {
    // Source keys live here: readable by the owner only.
    await Process.run('chmod', ['600', temporary.path]);
  }
  await temporary.rename(file.path);
}
