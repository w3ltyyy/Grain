import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/storage.dart';
import '../data/models.dart';
import '../release/release.dart';

/// Where the viewer stopped in a movie or an episode. The same rules as in
/// Grain for Mac and iPhone (GrainLibrary/WatchHistory.swift).
class WatchProgress {
  final String titleKey;
  final MediaSummary item;
  final int? season;
  final int? episode;
  final double position;
  final double duration;
  final DateTime updatedAt;
  final TorrentCandidate? candidate;

  const WatchProgress({
    required this.titleKey,
    required this.item,
    this.season,
    this.episode,
    required this.position,
    required this.duration,
    required this.updatedAt,
    this.candidate,
  });

  static String idFor(String titleKey, int? season, int? episode) =>
      season == null || episode == null ? titleKey : '$titleKey:s${season}e$episode';

  String get id => idFor(titleKey, season, episode);
  bool get isSeries => season != null && episode != null;
  double get fraction => duration > 0 ? math.min(1, position / duration) : 0;
  double get remaining => math.max(0, duration - position);

  /// Credits count as finished: 92% in or less than two minutes left.
  bool get isFinished => duration > 0 && (fraction >= 0.92 || remaining < 120);

  /// A couple of seconds back, so it does not start mid-sentence.
  Duration? get resumePosition {
    if (isFinished || position < 30) return null;
    return Duration(milliseconds: (math.max(0, position - 3) * 1000).round());
  }

  Map<String, dynamic> toJson() => {
        'titleKey': titleKey,
        'item': item.toJson(),
        'season': ?season,
        'episode': ?episode,
        'position': position,
        'duration': duration,
        'updatedAt': updatedAt.toIso8601String(),
        if (candidate != null) 'candidate': candidate!.toJson(),
      };

  static WatchProgress? fromJson(Map<String, dynamic> json) {
    final item = MediaSummary.fromJson((json['item'] as Map?)?.cast<String, dynamic>() ?? const {});
    final updated = DateTime.tryParse(json['updatedAt'] as String? ?? '');
    if (item == null || updated == null) return null;
    return WatchProgress(
      titleKey: json['titleKey'] as String? ?? item.key,
      item: item,
      season: (json['season'] as num?)?.toInt(),
      episode: (json['episode'] as num?)?.toInt(),
      position: (json['position'] as num?)?.toDouble() ?? 0,
      duration: (json['duration'] as num?)?.toDouble() ?? 0,
      updatedAt: updated,
      candidate: TorrentCandidate.fromJson((json['candidate'] as Map?)?.cast<String, dynamic>()),
    );
  }
}

/// A row of "Continue watching": the place to resume, or the next episode.
class ContinueItem {
  final WatchProgress progress;

  /// Set for "next episode"; null means resume [progress] itself.
  final int? nextSeason;
  final int? nextEpisode;
  const ContinueItem(this.progress, {this.nextSeason, this.nextEpisode});

  bool get isNext => nextEpisode != null;
}

/// History, the watchlist and the profile, kept on this computer.
class Library extends ChangeNotifier {
  Library._();
  static final instance = Library._();

  static const historyLimit = 300;

  final _history = <String, WatchProgress>{};
  final _watchlist = <MediaSummary>[];
  String name = '';
  DateTime? since;
  bool _loaded = false;
  Timer? _saveTimer;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final json = await Storage.read('library');
    for (final raw in (json?['history'] as List? ?? const []).whereType<Map>()) {
      final progress = WatchProgress.fromJson(raw.cast<String, dynamic>());
      if (progress != null) _history[progress.id] = progress;
    }
    for (final raw in (json?['watchlist'] as List? ?? const []).whereType<Map>()) {
      final item = MediaSummary.fromJson(raw.cast<String, dynamic>());
      if (item != null) _watchlist.add(item);
    }
    name = json?['name'] as String? ?? '';
    since = DateTime.tryParse(json?['since'] as String? ?? '') ?? DateTime.now();
    if (json == null) _scheduleSave();
    notifyListeners();
  }

  /// Saves are batched: progress arrives every few seconds while watching.
  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), save);
  }

  Future<void> save() async {
    _saveTimer?.cancel();
    await Storage.write('library', {
      'name': name,
      'since': (since ?? DateTime.now()).toIso8601String(),
      'history': _history.values.map((p) => p.toJson()).toList(),
      'watchlist': _watchlist.map((i) => i.toJson()).toList(),
    });
  }

  // MARK: History

  void record(WatchProgress progress) {
    _history[progress.id] = progress;
    if (_history.length > historyLimit) {
      final oldest = _history.values.toList()..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
      for (final entry in oldest.take(_history.length - historyLimit)) {
        _history.remove(entry.id);
      }
    }
    // A started title leaves "Watch later".
    _watchlist.removeWhere((i) => i.key == progress.titleKey);
    notifyListeners();
    _scheduleSave();
  }

  void removeTitle(String titleKey) {
    _history.removeWhere((_, p) => p.titleKey == titleKey);
    notifyListeners();
    _scheduleSave();
  }

  WatchProgress? progress(String titleKey, {int? season, int? episode}) =>
      _history[WatchProgress.idFor(titleKey, season, episode)];

  /// The latest entry of a title: for a series — its last watched episode.
  WatchProgress? latest(String titleKey) {
    WatchProgress? best;
    for (final p in _history.values) {
      if (p.titleKey == titleKey && (best == null || p.updatedAt.isAfter(best.updatedAt))) best = p;
    }
    return best;
  }

  List<WatchProgress> get diary => _history.values.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  List<ContinueItem> continueWatching({int limit = 20}) {
    final latestPerTitle = <String, WatchProgress>{};
    for (final p in _history.values) {
      final current = latestPerTitle[p.titleKey];
      if (current == null || p.updatedAt.isAfter(current.updatedAt)) latestPerTitle[p.titleKey] = p;
    }
    final sorted = latestPerTitle.values.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final items = <ContinueItem>[];
    for (final p in sorted) {
      if (!p.isFinished) {
        if (p.position >= 30) items.add(ContinueItem(p));
      } else if (p.isSeries) {
        items.add(ContinueItem(p, nextSeason: p.season, nextEpisode: p.episode! + 1));
      }
      if (items.length >= limit) break;
    }
    return items;
  }

  /// Seconds watched in all, and finished movies and episodes.
  ({double seconds, int movies, int episodes}) get stats {
    var seconds = 0.0;
    var movies = 0, episodes = 0;
    for (final p in _history.values) {
      seconds += p.isFinished ? p.duration : p.position;
      if (p.isFinished) p.isSeries ? episodes++ : movies++;
    }
    return (seconds: seconds, movies: movies, episodes: episodes);
  }

  // MARK: Watchlist

  List<MediaSummary> get watchlist => List.unmodifiable(_watchlist);

  bool inWatchlist(MediaSummary item) => _watchlist.any((i) => i.key == item.key);

  /// Returns whether the title is in the list now.
  bool toggleWatchlist(MediaSummary item) {
    final had = inWatchlist(item);
    if (had) {
      _watchlist.removeWhere((i) => i.key == item.key);
    } else {
      _watchlist.insert(0, item);
    }
    notifyListeners();
    _scheduleSave();
    return !had;
  }

  // MARK: Profile

  void rename(String value) {
    name = value.trim();
    notifyListeners();
    _scheduleSave();
  }
}

/// The episode after [episode], moving to the next season when this one is
/// over; null after the last episode of the show.
(int, int)? nextEpisodeAfter(int season, int episode, {int? episodesInSeason, int? lastSeason}) {
  if (episodesInSeason != null && episode > episodesInSeason) {
    if (lastSeason != null && season >= lastSeason) return null;
    return (season + 1, 1);
  }
  return (season, episode);
}
