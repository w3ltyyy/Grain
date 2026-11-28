import 'dart:io';

String get deviceName {
  final name = Platform.localHostname.replaceAll(RegExp(r'\.local$'), '').trim();
  return name.isEmpty ? (Platform.isWindows ? 'Windows' : 'Linux') : name;
}
