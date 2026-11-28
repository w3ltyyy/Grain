// Live check against a real source. Not run on CI: pass the address with
// --dart-define=LIVE_SOURCE=host to run it.
import 'package:flutter_test/flutter_test.dart';
import 'package:grain/release/release.dart';
import 'package:grain/sources/sources.dart';

const _live = String.fromEnvironment('LIVE_SOURCE');

void main() {
  test('detects and searches a live source', () async {
    final found = await SourceProbe.detect(_live, null);
    // ignore: avoid_print
    print('detected: ${found.kind.label} ${found.name}');
    final source = SourceConfig(id: 'x', kind: found.kind, name: found.name, address: found.address, apiKey: found.apiKey);
    final watch = Stopwatch()..start();
    final candidates = await source.indexer.search(IndexerQuery.sample);
    final ranked = const Ranker().rank(candidates, RankingPreferences.forLanguage(true));
    // ignore: avoid_print
    print('found ${candidates.length} in ${watch.elapsedMilliseconds} ms');
    for (final c in ranked.take(6)) {
      // ignore: avoid_print
      print('${c.parsed.resolution?.label ?? '?'} ${c.parsed.voiceGroups.map((g) => g.name).join('/')} ${(c.sizeBytes / 1e9).toStringAsFixed(1)}GB s${c.seeders} | ${c.title.length > 70 ? c.title.substring(0, 70) : c.title}');
    }
    expect(candidates, isNotEmpty);
  }, skip: _live.isEmpty, timeout: const Timeout(Duration(minutes: 2)));
}
