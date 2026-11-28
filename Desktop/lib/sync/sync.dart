import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' show ZLibDecoder, ZLibEncoder;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/config.dart';
import '../core/device.dart';
import '../core/l10n.dart';
import '../core/storage.dart';
import '../library/library.dart';
import '../release/core.dart';
import '../sources/sources.dart';

// Sync with Grain for iPhone and Mac (App/Sources/Support/LibrarySync.swift,
// SyncSpace.swift). Linked devices share a space: a random id and a key that
// live only on the devices. The server keeps each device's snapshot sealed
// with that key and cannot read it. Every device reads the others'
// snapshots and merges: per entry the newer wins, removals travel with
// their time.

String b64url(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

Uint8List? fromBase64Url(String text) {
  try {
    var s = text.replaceAll('-', '+').replaceAll('_', '/');
    while (s.length % 4 != 0) {
      s += '=';
    }
    return base64.decode(s);
  } catch (_) {
    return null;
  }
}

Uint8List randomBytes(int count) {
  final rng = math.Random.secure();
  return Uint8List.fromList(List.generate(count, (_) => rng.nextInt(256)));
}

final _gcm = AesGcm.with256bits();

/// AES-GCM in Apple's "combined" form: nonce (12) · ciphertext · tag (16).
Future<Uint8List> sealCombined(List<int> plain, List<int> key) async {
  final box = await _gcm.encrypt(plain, secretKey: SecretKey(key), nonce: _gcm.newNonce());
  return Uint8List.fromList([...box.nonce, ...box.cipherText, ...box.mac.bytes]);
}

Future<Uint8List> openCombined(List<int> sealed, List<int> key) async {
  if (sealed.length < 28) throw const SyncException.crypto();
  final box = SecretBox(
    sealed.sublist(12, sealed.length - 16),
    nonce: sealed.sublist(0, 12),
    mac: Mac(sealed.sublist(sealed.length - 16)),
  );
  try {
    return Uint8List.fromList(await _gcm.decrypt(box, secretKey: SecretKey(key)));
  } catch (_) {
    throw const SyncException.crypto();
  }
}

/// Apple's `.zlib` compression is raw DEFLATE: the zlib stream without its
/// two-byte header and four-byte checksum.
Uint8List deflateRaw(List<int> bytes) {
  final zlib = const ZLibEncoder().encodeBytes(bytes);
  return Uint8List.sublistView(zlib, 2, zlib.length - 4);
}

Uint8List inflateRawOrSame(Uint8List bytes) {
  try {
    return const ZLibDecoder().decodeBytes(bytes, raw: true);
  } catch (_) {
    return bytes;
  }
}

class SyncException implements Exception {
  final String kind;
  final int? status;
  final String? text;
  const SyncException.crypto() : kind = 'crypto', status = null, text = null;
  const SyncException.server(this.status) : kind = 'server', text = null;
  const SyncException.codeNotFound() : kind = 'code', status = null, text = null;
  const SyncException.tooManyDevices() : kind = 'devices', status = null, text = null;
  const SyncException.transport(this.text) : kind = 'transport', status = null;

  String get message => switch (kind) {
        'crypto' => tr('Не удалось расшифровать — похоже, ключ не тот'),
        'server' => tr('Сервер синхронизации ответил %d').replaceAll('%d', '$status'),
        'code' => tr('Код не найден или уже устарел'),
        'devices' => tr('Связано слишком много устройств — отвяжите лишнее'),
        _ => text ?? tr('Сервер синхронизации не отвечает'),
      };

  @override
  String toString() => message;
}

// MARK: - Space

class SyncSpace {
  final String id;
  final Uint8List key;
  const SyncSpace(this.id, this.key);

  static SyncSpace generate() => SyncSpace(b64url(randomBytes(16)), randomBytes(32));

  static SyncSpace? parse(String id, String keyString) {
    final raw = fromBase64Url(keyString);
    if (id.length < 22 || raw == null || raw.length != 32) return null;
    return SyncSpace(id, raw);
  }

  String get keyString => b64url(key);

  Future<Uint8List> seal(List<int> plain) => sealCombined(deflateRaw(plain), key);

  Future<Uint8List> open(List<int> sealed) async => inflateRawOrSame(await openCombined(sealed, key));

  /// The link in the QR code: iPhone's Camera opens it in Grain.
  Uri pairingLink(String deviceName) =>
      Uri(scheme: 'grain', host: 'pair', queryParameters: {'s': id, 'k': keyString, 'n': deviceName});

  static (SyncSpace, String?)? fromPairingLink(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.scheme != 'grain' || uri.host != 'pair') return null;
    final space = SyncSpace.parse(uri.queryParameters['s'] ?? '', uri.queryParameters['k'] ?? '');
    return space == null ? null : (space, uri.queryParameters['n']);
  }
}

/// Eight characters like "K7Q2 M9XD" for a device without a camera. The
/// server keeps the space sealed with a key derived from the code, under
/// an address also derived from it — it never sees the code.
class PairingCode {
  static const alphabet = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
  static const length = 8;

  static String generate() {
    final rng = math.Random.secure();
    return List.generate(length, (_) => alphabet[rng.nextInt(alphabet.length)]).join();
  }

  static String normalize(String input) {
    final kept = input.toUpperCase().split('').where(alphabet.contains).join();
    return kept.length > length ? kept.substring(0, length) : kept;
  }

  static Future<String> lookup(String code) async {
    final hash = await Sha256().hash(utf8.encode('grain-pair-id-v1:$code'));
    return hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static Future<List<int>> key(String code) async => (await Sha256().hash(utf8.encode('grain-pair-key-v1:$code'))).bytes;

  static String display(String code) => code.length == length ? '${code.substring(0, 4)} ${code.substring(4)}' : code;
}

// MARK: - Server

class RemoteSnapshot {
  final String device;
  final int version;
  final Uint8List blob;
  const RemoteSnapshot(this.device, this.version, this.blob);
}

class SyncServer {
  final _client = http.Client();
  Uri get base => Uri.parse(Config.syncUrl);

  Future<(int, List<RemoteSnapshot>, List<String>?)> snapshots(String space, int since) async {
    final body = await _send('GET', base.resolve('spaces/$space').replace(queryParameters: {'since': '$since'}));
    final json = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
    final list = (json['snapshots'] as List? ?? const []).whereType<Map>().map((s) {
      return RemoteSnapshot(s['device'] as String, (s['version'] as num).toInt(), base64.decode(s['blob'] as String));
    }).toList();
    return ((json['version'] as num?)?.toInt() ?? 0, list, (json['devices'] as List?)?.whereType<String>().toList());
  }

  Future<void> upload(String space, String device, List<int> sealed) =>
      _send('PUT', base.resolve('spaces/$space/devices/$device'), body: sealed);

  Future<void> remove(String space, String device) => _send('DELETE', base.resolve('spaces/$space/devices/$device'));

  Future<void> publish(String code, SyncSpace space, String deviceName) async {
    final plain = utf8.encode(jsonEncode({'s': space.id, 'k': space.keyString, 'n': deviceName}));
    final sealed = await sealCombined(plain, await PairingCode.key(code));
    await _send('PUT', base.resolve('pairings/${await PairingCode.lookup(code)}'), body: sealed);
  }

  Future<(SyncSpace, String?)> redeem(String code) async {
    final Uint8List data;
    try {
      data = await _send('GET', base.resolve('pairings/${await PairingCode.lookup(code)}'));
    } on SyncException catch (e) {
      if (e.status == 404) throw const SyncException.codeNotFound();
      rethrow;
    }
    final plain = await openCombined(data, await PairingCode.key(code));
    final pass = jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
    final space = SyncSpace.parse(pass['s'] as String? ?? '', pass['k'] as String? ?? '');
    if (space == null) throw const SyncException.crypto();
    return (space, pass['n'] as String?);
  }

  Future<Uint8List> _send(String method, Uri url, {List<int>? body}) async {
    final request = http.Request(method, url);
    if (body != null) {
      request.bodyBytes = body;
      request.headers['Content-Type'] = 'application/octet-stream';
    }
    final http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(const Duration(seconds: 15)));
    } catch (_) {
      throw SyncException.transport(tr('Сервер синхронизации не отвечает'));
    }
    if (response.statusCode >= 200 && response.statusCode < 300) return response.bodyBytes;
    if (response.statusCode == 409) throw const SyncException.tooManyDevices();
    throw SyncException.server(response.statusCode);
  }
}

// MARK: - Sync

class LibrarySync extends ChangeNotifier {
  LibrarySync._();
  static final instance = LibrarySync._();

  final _server = SyncServer();
  SyncSpace? space;
  DateTime? lastSync;
  String? lastError;
  bool isSyncing = false;

  /// Other devices of the space: id → name.
  Map<String, String> devices = {};

  /// Who watches on other devices: device id → profile id.
  Map<String, String> watching = {};
  int _cursor = 0;
  String? _uploaded;
  late String deviceId;
  Timer? _pending;
  Timer? _heartbeat;

  /// Set after the first sync brings other viewers: ask who watches here.
  bool asksWhoIsWatching = false;
  String? _askedFor;

  bool get isLinked => space != null;
  List<String> get otherDevices => devices.values.toList()..sort();

  /// Devices where this viewer is watching now.
  List<String> devicesWatching(String profile) =>
      [for (final e in watching.entries) if (e.value == profile && devices[e.key] != null) devices[e.key]!]..sort();

  Future<void> load() async {
    final json = await Storage.read('sync') ?? const {};
    // Eight hex digits, like the Apple apps' device ids.
    deviceId = json['device'] as String? ?? randomBytes(4).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final s = json['space'] as String?;
    if (s != null && s.contains('.')) {
      final parts = s.split('.');
      space = SyncSpace.parse(parts[0], parts.sublist(1).join('.'));
    }
    _cursor = (json['cursor'] as num?)?.toInt() ?? 0;
    _uploaded = json['uploaded'] as String?;
    _askedFor = json['asked'] as String?;
    devices = Map<String, String>.from(json['devices'] as Map? ?? const {});
    watching = Map<String, String>.from(json['watching'] as Map? ?? const {});
    if (json['device'] == null) await _save();
    Library.instance.onChange = () => schedule();
    SourceStore.instance.onChange = () => schedule();
    if (isLinked) start();
  }

  Future<void> _save() => Storage.write('sync', {
        'device': deviceId,
        if (space != null) 'space': '${space!.id}.${space!.keyString}',
        'cursor': _cursor,
        'uploaded': ?_uploaded,
        'asked': ?_askedFor,
        'devices': devices,
        'watching': watching,
      });

  /// Sync now and then every minute while the app is open.
  void start() {
    unawaited(syncNow());
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(const Duration(seconds: 60), (_) => syncNow());
  }

  void schedule({Duration after = const Duration(seconds: 10)}) {
    if (!isLinked) return;
    _pending?.cancel();
    _pending = Timer(after, syncNow);
  }

  Future<void> link(SyncSpace value) async {
    space = value;
    _cursor = 0;
    _uploaded = null;
    devices = {};
    watching = {};
    lastError = null;
    await _save();
    notifyListeners();
    start();
  }

  SyncSpace ensureSpace() {
    final current = space;
    if (current != null) return current;
    final fresh = SyncSpace.generate();
    unawaited(link(fresh));
    return fresh;
  }

  /// This device leaves: its snapshot is removed from the server, the
  /// others keep syncing between themselves. The library here stays.
  Future<void> unlink() async {
    final current = space;
    if (current == null) return;
    final device = deviceId;
    unawaited(() async {
      for (var attempt = 0; attempt < 4; attempt++) {
        try {
          await _server.remove(current.id, device);
          return;
        } catch (_) {
          await Future<void>.delayed(Duration(seconds: 2 << attempt));
        }
      }
    }());
    _heartbeat?.cancel();
    space = null;
    _cursor = 0;
    _uploaded = null;
    devices = {};
    watching = {};
    lastSync = null;
    lastError = null;
    await _save();
    notifyListeners();
  }

  Future<void> publishCode(String code) => _server.publish(code, ensureSpace(), deviceName);

  /// Join a space by a code from another device; returns its name.
  Future<String?> redeem(String code) async {
    final (value, name) = await _server.redeem(code);
    await link(value);
    return name;
  }

  Future<void> syncNow() async {
    final current = space;
    if (current == null || isSyncing) return;
    isSyncing = true;
    notifyListeners();
    final library = Library.instance;
    try {
      final since = _cursor;
      final (version, snapshots, present) = await _server.snapshots(current.id, since);
      final knownDevices = since == 0 ? <String, String>{} : {...devices};
      final knownWatching = since == 0 ? <String, String>{} : {...watching};
      for (final remote in snapshots) {
        if (remote.device == deviceId) continue;
        final Map<String, dynamic> snapshot;
        try {
          snapshot = jsonDecode(utf8.decode(await current.open(remote.blob))) as Map<String, dynamic>;
        } catch (_) {
          continue;
        }
        final deleted = snapshot['deletedProfiles'];
        if (deleted is Map) {
          library.absorbDeleted({for (final e in deleted.entries) if (e.value is num) '${e.key}': (e.value as num).toDouble()});
        }
        final profiles = snapshot['profiles'];
        if (profiles is Map) library.absorb(profiles);
        final sources = snapshot['sources'];
        if (sources is Map) await SourceStore.instance.absorbShared(sources);
        knownDevices[remote.device] = snapshot['deviceName'] as String? ?? 'Grain';
        final active = snapshot['activeProfile'];
        if (active is String) knownWatching[remote.device] = active;
      }
      if (present != null) {
        knownDevices.removeWhere((id, _) => !present.contains(id));
        knownWatching.removeWhere((id, _) => !present.contains(id));
      }
      if (since == 0 && knownDevices.isNotEmpty && library.visibleProfiles.length > 1 && _askedFor != current.id) {
        _askedFor = current.id;
        asksWhoIsWatching = true;
      }
      devices = knownDevices;
      watching = knownWatching;
      _cursor = version;

      final body = {
        'device': deviceId,
        'deviceName': deviceName,
        'savedAt': appleDate(DateTime.now()),
        'profiles': library.syncProfiles,
        'deletedProfiles': library.deletedProfiles,
        'activeProfile': library.activeProfile,
        if (SourceStore.instance.shared case final shared?) 'sources': shared,
      };
      final fingerprint = _fingerprint({...body}..remove('savedAt'));
      if (fingerprint != _uploaded) {
        final sealed = await current.seal(utf8.encode(jsonEncode(body)));
        await _server.upload(current.id, deviceId, sealed);
        _uploaded = fingerprint;
      }
      lastError = null;
      lastSync = DateTime.now();
      await _save();
    } catch (e) {
      lastError = e is SyncException ? e.message : '$e';
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }

  static String _fingerprint(Object value) {
    final text = jsonEncode(value);
    var hash = 0xcbf29ce4;
    for (final unit in text.codeUnits) {
      hash = ((hash ^ unit) * 16777619) & 0xFFFFFFFF;
    }
    return '${text.length}:$hash';
  }
}
