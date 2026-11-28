// Live check against a real source. Not run on CI: pass the address with
// --dart-define=LIVE_SOURCE=host to run it.
import 'package:flutter_test/flutter_test.dart';
import 'package:grain/release/core.dart';
import 'package:grain/release/ranker.dart';
import 'package:grain/sources/sources.dart';

const _live = String.fromEnvironment('LIVE_SOURCE');

void main() {
  test('detects a live source and groups what it finds', () async {
    final found = await SourceProbe.detect(_live, null);
    final source = SourceConfig(id: SourceConfig.newId(), kind: found.kind, name: found.name, address: found.address, apiKey: found.apiKey);
    final candidates = await source.indexer.search(IndexerQuery.sample);
    final options = const WatchOptionsBuilder().build(candidates, preferences: const RankingPreferences(maxSizeBytes: 40000000000));
    // ignore: avoid_print
    print('${found.kind.label}: ${candidates.length} releases, voices: ${options.voices.take(6).map((v) => '${v.identity.label} ${v.peakSeeders}').join(', ')}');
    expect(options.voices, isNotEmpty);
  }, skip: _live.isEmpty, timeout: const Timeout(Duration(minutes: 2)));
}
