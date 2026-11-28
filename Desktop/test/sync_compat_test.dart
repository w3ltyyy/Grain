// Desktop must read what Grain for iPhone and Mac write, and write what they
// read. The fixtures in test/fixtures/sync were written by the Swift side
// with the real Codable types; see Desktop/README.md.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:grain/library/library.dart';
import 'package:grain/release/core.dart';
import 'package:grain/sources/sources.dart';
import 'package:grain/sync/sync.dart';

const _dir = 'test/fixtures/sync';
final _key = Uint8List.fromList(List.generate(32, (i) => i));

/// Equal JSON, numbers compared by value (Swift writes 5, Dart 5.0).
bool _same(Object? a, Object? b) {
  if (a is num && b is num) return (a - b).abs() < 1e-6;
  if (a is Map && b is Map) return a.length == b.length && a.keys.every((k) => b.containsKey(k) && _same(a[k], b[k]));
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_same(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// Sets have no order: Swift writes them in any.
Object? _sortSets(Object? json, [String? key]) {
  if (json is Map) return {for (final e in json.entries) e.key: _sortSets(e.value, '${e.key}')};
  if (json is List) {
    final items = json.map((v) => _sortSets(v)).toList();
    if (key == 'flags' || key == 'subtitleLanguages') items.sort((a, b) => '$a'.compareTo('$b'));
    return items;
  }
  return json;
}

void main() {
  final swiftJson = File('$_dir/swift_snapshot.json').readAsStringSync();
  final swift = jsonDecode(swiftJson) as Map<String, dynamic>;

  test('opens a snapshot sealed by the Apple apps', () async {
    final space = SyncSpace('a' * 22, _key);
    final plain = await space.open(File('$_dir/swift_sealed.bin').readAsBytesSync());
    expect(utf8.decode(plain), swiftJson);
  });

  test('reads and writes viewers exactly like the Apple apps', () {
    final raw = (swift['profiles'] as Map)['main'] as Map<String, dynamic>;
    final data = ProfileData.fromJson(raw);
    expect(data.history.length, 2);
    expect(data.history['tv:95396:s1e2']!.candidate.parsed.voices.first.studio, 'LostFilm');
    expect(data.memory.choice('tv:95396')!.voiceKey, 'studio:lostfilm');
    final profile = ViewerProfile(
      id: 'main',
      name: raw['name'] as String,
      tint: raw['tint'] as int,
      renamedAt: readAppleDate(raw['renamedAt']),
      customLook: ProfileLook.fromJson(raw['look']),
    );
    final mine = jsonDecode(jsonEncode(profileJson(profile, data)));
    expect(_same(_sortSets(mine), _sortSets(raw)), isTrue, reason: '${jsonEncode(mine)}\n\n${jsonEncode(raw)}');
  });

  test('reads shared sources with their keys', () {
    final shared = swift['sources'] as Map<String, dynamic>;
    final list = (shared['list'] as List).cast<Map<String, dynamic>>().map(SourceConfig.fromJson).toList();
    expect(list.single!.kind, SourceKind.jacred);
    expect(list.single!.toShared(), shared['list'][0]);
  });

  test('derives the same pairing code addresses and profile looks', () async {
    final misc = jsonDecode(File('$_dir/swift_misc.json').readAsStringSync()) as Map<String, dynamic>;
    expect(await PairingCode.lookup('K7Q2M9XD'), misc['lookup']);
    final key = await PairingCode.key('K7Q2M9XD');
    expect(key.map((b) => b.toRadixString(16).padLeft(2, '0')).join(), misc['pairKey']);
    for (final look in (misc['looks'] as List).cast<Map<String, dynamic>>()) {
      final mine = ProfileLook.generated(look['seed'] as String);
      expect([mine.emoji, mine.pattern, mine.color], [look['emoji'], look['pattern'], look['color']], reason: look['seed'] as String);
    }
    expect(PairingCode.normalize('k7q2-m9xd'), 'K7Q2M9XD');
  });

  test('seals a snapshot the Apple apps can open', () async {
    final raw = (swift['profiles'] as Map)['main'] as Map<String, dynamic>;
    final profile = ViewerProfile(
      id: 'main',
      name: raw['name'] as String,
      tint: raw['tint'] as int,
      renamedAt: readAppleDate(raw['renamedAt']),
      customLook: ProfileLook.fromJson(raw['look']),
    );
    final source = SourceConfig.fromJson((swift['sources']['list'] as List).first as Map<String, dynamic>)!;
    final body = {
      'device': 'desk0001',
      'deviceName': 'Desktop',
      'savedAt': appleDate(DateTime.now()),
      'profiles': {'main': profileJson(profile, ProfileData.fromJson(raw))},
      'deletedProfiles': swift['deletedProfiles'],
      'activeProfile': 'main',
      'sources': {
        'list': [source.toShared()],
        'keys': swift['sources']['keys'],
        'changedAt': swift['sources']['changedAt'],
      },
    };
    final sealed = await SyncSpace('a' * 22, _key).seal(utf8.encode(jsonEncode(body)));
    // The Swift side checks it with the strict Apple types (see README).
    File('${Directory.systemTemp.path}/grain_dart_sealed.bin').writeAsBytesSync(sealed);
    final back = jsonDecode(utf8.decode(await SyncSpace('a' * 22, _key).open(sealed)));
    expect(back['profiles']['main']['name'], 'Маша');
  });
}
