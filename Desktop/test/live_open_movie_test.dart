import 'package:flutter_test/flutter_test.dart';
import 'package:grain/sources/sources.dart';

const _live = String.fromEnvironment('LIVE_SOURCE');

void main() {
  test('open movies in a live source', () async {
    final found = await SourceProbe.detect(_live, null);
    final source = SourceConfig(id: 'x', kind: found.kind, name: found.name, address: found.address);
    for (final q in const [
      IndexerQuery(imdbId: 'tt1727587', tmdbId: 45745, title: 'Синтел', originalTitle: 'Sintel', year: 2010),
      IndexerQuery(imdbId: 'tt1254207', tmdbId: 10378, title: 'Большой кролик', originalTitle: 'Big Buck Bunny', year: 2008),
    ]) {
      final c = await source.indexer.search(q);
      // ignore: avoid_print
      print('${q.originalTitle}: ${c.length} ${c.take(3).map((x) => '${x.seeders}s ${(x.sizeBytes / 1e6).round()}MB ${x.title}').join(' || ')}');
    }
  }, skip: _live.isEmpty, timeout: const Timeout(Duration(minutes: 2)));
}
