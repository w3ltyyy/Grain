import 'storage_web.dart' if (dart.library.io) 'storage_io.dart' as impl;

/// Small JSON documents the app keeps between launches: sources, settings.
///
/// On Windows and Linux they are files in the user's app data folder
/// (`%APPDATA%\Grain`, `~/.local/share/grain`); in the web preview — the
/// browser's local storage.
class Storage {
  static Future<Map<String, dynamic>?> read(String name) => impl.read(name);
  static Future<void> write(String name, Map<String, dynamic> value) => impl.write(name, value);

  /// Folder for big data (the engine's cache); null in the browser.
  static String? get dataDirectory => impl.dataDirectory;
}
