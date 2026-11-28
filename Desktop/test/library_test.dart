import 'package:flutter_test/flutter_test.dart';
import 'package:grain/data/models.dart';
import 'package:grain/library/library.dart';

const _show = MediaSummary(id: 1, kind: MediaKind.tv, title: 'Show', originalTitle: 'Show', overview: '');

WatchProgress _at(double position, double duration, {int? season, int? episode}) => WatchProgress(
      titleKey: _show.key,
      item: _show,
      season: season,
      episode: episode,
      position: position,
      duration: duration,
      updatedAt: DateTime(2026),
    );

void main() {
  test('credits count as finished', () {
    expect(_at(2700, 2900).isFinished, isTrue); // under two minutes left
    expect(_at(2000, 2900).isFinished, isFalse);
    expect(_at(5600, 6000).isFinished, isTrue); // 93%
  });

  test('resumes a little before the stop, not in the first seconds', () {
    expect(_at(20, 3000).resumePosition, isNull);
    expect(_at(600, 3000).resumePosition, const Duration(seconds: 597));
    expect(_at(2950, 3000).resumePosition, isNull);
  });

  test('progress survives a round trip through JSON', () {
    final back = WatchProgress.fromJson(_at(600, 3000, season: 2, episode: 5).toJson())!;
    expect(back.id, '${_show.key}:s2e5');
    expect(back.item.title, 'Show');
    expect(back.position, 600);
  });

  test('next episode moves to the next season and stops at the end', () {
    expect(nextEpisodeAfter(1, 5, episodesInSeason: 10, lastSeason: 3), (1, 5));
    expect(nextEpisodeAfter(1, 11, episodesInSeason: 10, lastSeason: 3), (2, 1));
    expect(nextEpisodeAfter(3, 11, episodesInSeason: 10, lastSeason: 3), isNull);
  });
}
