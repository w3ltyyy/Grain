import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// A file inside a torrent, as the engine reports it.
class EngineFile {
  final int id;
  final String path;
  final int length;
  const EngineFile(this.id, this.path, this.length);

  String get name => path.split('/').last;

  static const _video = ['mkv', 'mp4', 'avi', 'm4v', 'mov', 'ts', 'm2ts', 'wmv', 'webm', 'mpg', 'mpeg'];
  bool get isVideo => _video.contains(name.split('.').last.toLowerCase());
}

/// A torrent in the engine with its live statistics.
class EngineTorrent {
  final String hash;
  final String title;
  final int status;
  final List<EngineFile> files;
  final double downloadSpeed;
  final int activePeers;
  final int totalPeers;
  final int connectedSeeders;
  final int preloadedBytes;
  final int preloadSize;

  const EngineTorrent({
    required this.hash,
    required this.title,
    required this.status,
    required this.files,
    this.downloadSpeed = 0,
    this.activePeers = 0,
    this.totalPeers = 0,
    this.connectedSeeders = 0,
    this.preloadedBytes = 0,
    this.preloadSize = 0,
  });

  /// Metadata received: the file list is known.
  bool get hasInfo => files.isNotEmpty;

  factory EngineTorrent.fromJson(Map<String, dynamic> json) => EngineTorrent(
        hash: json['hash'] as String? ?? '',
        title: json['title'] as String? ?? json['name'] as String? ?? '',
        status: (json['stat'] as num?)?.toInt() ?? 0,
        files: ((json['file_stats'] as List?) ?? const [])
            .whereType<Map<String, dynamic>>()
            .map((f) => EngineFile((f['id'] as num).toInt(), f['path'] as String? ?? '', (f['length'] as num?)?.toInt() ?? 0))
            .toList(),
        downloadSpeed: (json['download_speed'] as num?)?.toDouble() ?? 0,
        activePeers: (json['active_peers'] as num?)?.toInt() ?? 0,
        totalPeers: (json['total_peers'] as num?)?.toInt() ?? 0,
        connectedSeeders: (json['connected_seeders'] as num?)?.toInt() ?? 0,
        preloadedBytes: (json['preloaded_bytes'] as num?)?.toInt() ?? 0,
        preloadSize: (json['preload_size'] as num?)?.toInt() ?? 0,
      );
}

class EngineException implements Exception {
  final String message;
  const EngineException(this.message);
  @override
  String toString() => message;
}

/// HTTP client of the local TorrServer.
class TorrServerClient {
  final int port;
  final _client = http.Client();
  TorrServerClient(this.port);

  Uri get base => Uri.parse('http://127.0.0.1:$port/');

  Future<String> echo() async {
    final response = await _client.get(base.resolve('echo')).timeout(const Duration(seconds: 2));
    if (response.statusCode != 200) throw EngineException('echo ${response.statusCode}');
    return response.body.trim();
  }

  Future<dynamic> _post(String path, Map<String, dynamic> body, {Duration timeout = const Duration(seconds: 20)}) async {
    final response = await _client
        .post(base.resolve(path), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
        .timeout(timeout);
    if (response.statusCode != 200) throw EngineException('${response.statusCode} ${response.body}');
    final text = utf8.decode(response.bodyBytes);
    return text.isEmpty ? null : jsonDecode(text);
  }

  /// Trackers added to every magnet: many sources give magnets without
  /// them, and DHT alone finds peers slowly.
  static const publicTrackers = [
    'http://retracker.local/announce',
    'udp://tracker.opentrackr.org:1337/announce',
    'http://tracker.opentrackr.org:1337/announce',
    'udp://open.stealth.si:80/announce',
    'udp://tracker.torrent.eu.org:451/announce',
    'udp://exodus.desync.com:6969/announce',
    'udp://open.demonii.com:1337/announce',
    'udp://explodie.org:6969/announce',
    'http://tracker.bt4g.com:2095/announce',
  ];

  static String enrich(String link) {
    if (!link.toLowerCase().startsWith('magnet:?')) return link;
    final present = link
        .split('&')
        .map((part) => part.split('='))
        .where((p) => p.length == 2 && (p[0] == 'tr' || p[0].endsWith('?tr')))
        .map((p) => Uri.decodeQueryComponent(p[1]).toLowerCase())
        .toSet();
    final additions = publicTrackers.where((t) => !present.contains(t.toLowerCase())).map((t) => '&tr=${Uri.encodeQueryComponent(t)}');
    return link + additions.join();
  }

  Future<EngineTorrent> add(String magnet, {String title = ''}) async {
    final json = await _post('torrents', {'action': 'add', 'link': enrich(magnet), 'title': title, 'save_to_db': false});
    return EngineTorrent.fromJson(json as Map<String, dynamic>);
  }

  Future<EngineTorrent> get(String hash) async {
    final json = await _post('torrents', {'action': 'get', 'hash': hash.toLowerCase()});
    return EngineTorrent.fromJson(json as Map<String, dynamic>);
  }

  Future<void> drop(String hash) => _post('torrents', {'action': 'drop', 'hash': hash.toLowerCase()});

  Future<void> applySettings(Map<String, dynamic> settings) => _post('settings', {'action': 'set', 'sets': settings});

  Uri streamUrl(String hash, EngineFile file) => base.replace(
        path: '/stream/${Uri.encodeComponent(file.name)}',
        query: 'link=${hash.toLowerCase()}&index=${file.id}&play',
      );

  /// Starts filling the cache before the player opens. The request itself
  /// returns when preloading is done; progress is read with [get].
  ///
  /// The request has its own connection: closing it on cancel matters — an
  /// open preload request would keep the torrent alive after a drop.
  Future<void> preload(String hash, EngineFile file, {http.Client? connection}) async {
    final url = base.replace(
      path: '/stream/${Uri.encodeComponent(file.name)}',
      query: 'link=${hash.toLowerCase()}&index=${file.id}&preload&stat',
    );
    try {
      await (connection ?? _client).get(url).timeout(const Duration(minutes: 3));
    } catch (_) {}
  }

  /// Desktop settings, like Grain for Mac: a large disk cache, about 16 MB
  /// gathered before the first frame, no listening on the network.
  static Map<String, dynamic> desktopSettings(String cachePath, {bool upload = true}) {
    const cache = 1024 << 20;
    const preload = (16 << 20) * 100 ~/ cache;
    return {
      'CacheSize': cache,
      'UseDisk': true,
      'TorrentsSavePath': cachePath,
      'RemoveCacheOnDrop': true,
      'ReaderReadAHead': 95,
      'PreloadCache': preload < 1 ? 1 : preload,
      'ResponsiveMode': true,
      'DisableUpload': !upload,
      'UploadRateLimit': upload ? 2048 : 0,
      'ConnectionsLimit': 200,
      'DisableUPNP': true,
      'DisableDHT': false,
      'DisablePEX': false,
      'RetrackersMode': 1,
      'EnableIPv6': true,
      'TorrentDisconnectTimeout': 30,
      'DownloadRateLimit': 0,
      'EnableBonjour': false,
      'EnableLPD': false,
      'EnableDLNA': false,
      'EnableRutorSearch': false,
    };
  }
}
