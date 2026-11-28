import 'player_launch_web.dart' if (dart.library.io) 'player_launch_io.dart' as impl;

/// Hands a stream to a video player installed on the computer — mpv, VLC or
/// IINA — until Grain's own player arrives. Returns the player's name, or
/// null when none was found.
Future<String?> openInPlayer(Uri stream, {required String title}) => impl.openInPlayer(stream, title: title);
