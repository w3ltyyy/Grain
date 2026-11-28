// The Dart port of GrainRelease must give exactly what the Swift original
// gives. test/fixtures/release_golden.json is written by the Swift side
// from GrainKit's own corpus; see Desktop/README.md.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:grain/release/core.dart';
import 'package:grain/release/episodes.dart';
import 'package:grain/release/parser.dart';
import 'package:grain/release/ranker.dart';

const _fixtures = '../GrainKit/Tests/GrainReleaseTests/Fixtures';

dynamic _normalize(dynamic json) {
  if (json is Map) {
    final keys = json.keys.map((k) => '$k').toList()..sort();
    return {
      for (final e in keys.map((k) => MapEntry(k, json[k])))
        e.key: (e.key == 'flags' || e.key == 'subtitleLanguages') ? ((e.value as List).map((v) => '$v').toList()..sort()) : _normalize(e.value),
    };
  }
  if (json is List) return json.map(_normalize).toList();
  return json;
}

void main() {
  final golden = jsonDecode(File('test/fixtures/release_golden.json').readAsStringSync()) as Map<String, dynamic>;
  final corpus = (jsonDecode(File('$_fixtures/corpus.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();
  const prefs = RankingPreferences(maxSizeBytes: 40000000000);
  final candidates = <String, List<TorrentCandidate>>{};
  final parsedGolden = (golden['parsed'] as List).cast<Map<String, dynamic>>();

  test('parses every title of the corpus like the Swift parser', () {
    final failures = <String>[];
    for (var i = 0; i < corpus.length; i++) {
      final e = corpus[i];
      final parsed = const ReleaseParser().parse(
        e['title'] as String,
        Tracker(e['tracker'] as String),
        hints: ParseHints(sizeBytes: (e['sizeBytes'] as num).toInt(), runtimeMinutes: e['runtimeMinutes'] as int?),
      );
      final hex = (i + 1).toRadixString(16).toUpperCase().padLeft(40, '0');
      final c = TorrentCandidate(
        infoHash: InfoHash.parse(hex)!,
        title: e['title'] as String,
        tracker: Tracker(e['tracker'] as String),
        magnet: 'magnet:?xt=urn:btih:$hex',
        sizeBytes: (e['sizeBytes'] as num).toInt(),
        seeders: (i * 37) % 211,
        leechers: (i * 13) % 50,
        parsed: parsed,
      );
      candidates.putIfAbsent(e['imdbID'] as String? ?? 'none', () => []).add(c);
      final want = parsedGolden[i];
      final mine = _normalize(jsonDecode(jsonEncode(parsed.toJson())));
      final theirs = _normalize(want['parsed']);
      if (jsonEncode(mine) != jsonEncode(theirs)) {
        failures.add('${e['title']}\n  swift: ${jsonEncode(theirs)}\n  dart:  ${jsonEncode(mine)}');
        continue;
      }
      final score = const Ranker().score(c, prefs);
      if ((score - (want['score'] as num)).abs() > 1e-9) failures.add('score ${e['title']}: ${want['score']} vs $score');
      final ids = parsed.voices.where((v) => v.kind != VoiceKind.subtitles).map((v) => VoiceIdentity.of(v).key).toList();
      if (jsonEncode(ids) != jsonEncode(want['identities'])) failures.add('identities ${e['title']}: ${want['identities']} vs $ids');
    }
    expect(failures.take(15).join('\n\n'), isEmpty, reason: '${failures.length} of ${corpus.length} differ');
  });

  test('groups releases by voice and quality like the Swift builder', () {
    final options = golden['options'] as Map<String, dynamic>;
    for (final entry in options.entries) {
      final built = const WatchOptionsBuilder().build(candidates[entry.key]!, preferences: prefs);
      final mine = built.voices
          .map((v) => {
                'key': v.identity.key,
                'label': v.identity.label,
                'recommended': v.recommendedTier.index,
                'tiers': v.tiers.map((t) => {'tier': t.tier.index, 'hashes': t.all.map((c) => c.infoHash.value).toList()}).toList(),
              })
          .toList();
      expect(jsonEncode(_normalize(mine)), jsonEncode(_normalize(entry.value)), reason: entry.key);
    }
  });

  test('finds episodes in file lists like the Swift matcher', () {
    final lists = (jsonDecode(File('$_fixtures/filelists.json').readAsStringSync()) as List).cast<Map<String, dynamic>>();
    final layouts = (golden['layouts'] as List).cast<Map<String, dynamic>>();
    for (var i = 0; i < lists.length; i++) {
      final files = (lists[i]['files'] as List)
          .cast<Map<String, dynamic>>()
          .map((f) => TorrentFile(f['id'] as int, f['path'] as String, (f['length'] as num).toInt()))
          .toList();
      final layout = const EpisodeMatcher().match(files);
      final mine = {
        'name': lists[i]['name'],
        'episodes': layout.episodes.map((e) => {'season': e.season, 'episode': e.episode, 'id': e.video.id}).toList(),
        'extras': layout.extras.map((f) => f.id).toList(),
        'unmatched': layout.unmatched.map((f) => f.id).toList(),
      };
      expect(jsonEncode(_normalize(mine)), jsonEncode(_normalize(layouts[i])), reason: lists[i]['name'] as String);
    }
  });
}
