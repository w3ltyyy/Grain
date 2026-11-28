import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../core/storage.dart';
import '../data/models.dart';
import '../release/core.dart';
import '../release/ranker.dart';

// The viewer's library: profiles, history, Watch later and the memory of
// chosen voices. Kept in the same JSON as Grain for iPhone and Mac
// (LibrarySync.Profile), so sync passes it between them unchanged.

/// `movie:27205`, `tv:1396` — like the Apple apps.
String titleKeyOf(MediaSummary item) => '${item.kind.name}:${item.id}';

Map<String, dynamic> appleMedia(MediaSummary item) => {
      'id': item.id,
      'kind': item.kind.name,
      'title': item.title,
      'originalTitle': item.originalTitle,
      'overview': item.overview,
      'posterPath': ?item.posterPath,
      'backdropPath': ?item.backdropPath,
      'date': ?item.date,
      'voteAverage': item.voteAverage,
      'genreIDs': item.genreIds,
      'voteCount': item.voteCount,
    };

MediaSummary? mediaFromApple(Object? json) {
  if (json is! Map) return null;
  final kind = json['kind'] == 'tv' ? MediaKind.tv : (json['kind'] == 'movie' ? MediaKind.movie : null);
  final id = json['id'];
  if (kind == null || id is! int) return null;
  return MediaSummary(
    id: id,
    kind: kind,
    title: json['title'] as String? ?? '',
    originalTitle: json['originalTitle'] as String? ?? '',
    overview: json['overview'] as String? ?? '',
    posterPath: json['posterPath'] as String?,
    backdropPath: json['backdropPath'] as String?,
    date: json['date'] as String?,
    voteAverage: (json['voteAverage'] as num?)?.toDouble() ?? 0,
    voteCount: (json['voteCount'] as num?)?.toInt() ?? 0,
    genreIds: (json['genreIDs'] as List? ?? const []).whereType<int>().toList(),
  );
}

Map<String, double> _dates(Object? json) => {
      if (json is Map)
        for (final e in json.entries)
          if (e.value is num) '${e.key}': (e.value as num).toDouble(),
    };

// MARK: - Progress

/// Where the viewer stopped in a movie or an episode
/// (GrainLibrary/WatchHistory.swift).
class WatchProgress {
  final String titleKey;
  final MediaSummary? item;
  final String title;
  final int? season;
  final int? episode;
  final double position;
  final double duration;
  final DateTime updatedAt;
  final TorrentCandidate candidate;
  final String? voice;

  const WatchProgress({
    required this.titleKey,
    required this.item,
    required this.title,
    this.season,
    this.episode,
    required this.position,
    required this.duration,
    required this.updatedAt,
    required this.candidate,
    this.voice,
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
        'id': id,
        'titleKey': titleKey,
        if (item != null) 'item': appleMedia(item!),
        'title': title,
        'season': ?season,
        'episode': ?episode,
        'position': position,
        'duration': duration,
        'updatedAt': appleDate(updatedAt),
        'candidate': candidate.toJson(),
        'voice': ?voice,
      };

  static WatchProgress? fromJson(Object? json) {
    if (json is! Map) return null;
    final candidate = TorrentCandidate.fromJson(json['candidate']);
    final updated = readAppleDate(json['updatedAt']);
    final key = json['titleKey'] as String?;
    if (candidate == null || updated == null || key == null) return null;
    final item = mediaFromApple(json['item']);
    return WatchProgress(
      titleKey: key,
      item: item,
      title: json['title'] as String? ?? item?.title ?? '',
      season: (json['season'] as num?)?.toInt(),
      episode: (json['episode'] as num?)?.toInt(),
      position: (json['position'] as num?)?.toDouble() ?? 0,
      duration: (json['duration'] as num?)?.toDouble() ?? 0,
      updatedAt: updated,
      candidate: candidate,
      voice: json['voice'] as String?,
    );
  }
}

/// A row of "Continue watching": the place to resume, or the next episode.
class ContinueItem {
  final WatchProgress progress;
  final int? nextSeason;
  final int? nextEpisode;
  const ContinueItem(this.progress, {this.nextSeason, this.nextEpisode});

  bool get isNext => nextEpisode != null;
}

/// The episode after [episode] (already +1), moving to the next season
/// when this one is over; null after the last episode of the show.
(int, int)? nextEpisodeAfter(int season, int episode, {int? episodesInSeason, int? lastSeason}) {
  if (episodesInSeason != null && episode > episodesInSeason) {
    if (lastSeason != null && season >= lastSeason) return null;
    return (season + 1, 1);
  }
  return (season, episode);
}

// MARK: - Choice memory

/// The voice and quality chosen for a title, what the viewer tends to
/// choose, and the release that worked (App/Sources/Support/ChoiceMemory.swift).
class Choice {
  final String voiceKey;
  final QualityTier tier;
  final DateTime? at;
  const Choice(this.voiceKey, this.tier, {this.at});

  Map<String, dynamic> toJson() => {'voiceKey': voiceKey, 'tier': tier.index, if (at != null) 'at': appleDate(at!)};

  static Choice? fromJson(Object? json) {
    if (json is! Map || json['voiceKey'] is! String) return null;
    return Choice(json['voiceKey'] as String, QualityTier.fromRaw(json['tier']) ?? QualityTier.fullHD,
        at: readAppleDate(json['at']));
  }
}

class ChoiceMemory {
  final Map<String, Choice> perTitle;
  final Map<String, int> learned;
  Map<String, TorrentCandidate>? pinned;

  ChoiceMemory({Map<String, Choice>? perTitle, Map<String, int>? learned, this.pinned})
      : perTitle = perTitle ?? {},
        learned = learned ?? {};

  Choice? choice(String title) => perTitle[title];
  TorrentCandidate? pinnedSource(String title) => pinned?[title];

  void pin(TorrentCandidate candidate, String title) => (pinned ??= {})[title] = candidate;

  void record(Choice choice, String title, {required bool deliberate}) {
    // The general taste grows only when the choice is new for the title:
    // twenty episodes in a row with LostFilm are one choice, not twenty.
    if (perTitle[title]?.voiceKey != choice.voiceKey) {
      if (deliberate && WatchOptionsBuilder.isTaste(choice.voiceKey)) {
        learned[choice.voiceKey] = (learned[choice.voiceKey] ?? 0) + 1;
      }
      pinned?.remove(title);
    }
    perTitle[title] = Choice(choice.voiceKey, choice.tier, at: DateTime.now());
  }

  void merge(ChoiceMemory other) {
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    for (final e in other.perTitle.entries) {
      final mine = perTitle[e.key];
      if (mine != null && !(e.value.at ?? epoch).isAfter(mine.at ?? epoch)) continue;
      perTitle[e.key] = e.value;
      final source = other.pinned?[e.key];
      if (source != null) (pinned ??= {})[e.key] = source;
    }
    for (final e in other.learned.entries) {
      if (!WatchOptionsBuilder.isTaste(e.key)) continue;
      learned[e.key] = math.max(learned[e.key] ?? 0, e.value);
    }
  }

  void prefer(String voiceKey) => learned[voiceKey] = math.max(learned[voiceKey] ?? 0, 2);

  void forget(String title) {
    perTitle.remove(title);
    pinned?.remove(title);
  }

  Map<String, dynamic> toJson() => {
        'perTitle': {for (final e in perTitle.entries) e.key: e.value.toJson()},
        'learned': learned,
        if (pinned != null) 'pinned': {for (final e in pinned!.entries) e.key: e.value.toJson()},
      };

  static ChoiceMemory fromJson(Object? json) {
    if (json is! Map) return ChoiceMemory();
    final pinnedJson = json['pinned'];
    return ChoiceMemory(
      perTitle: {
        for (final e in (json['perTitle'] as Map? ?? const {}).entries)
          if (Choice.fromJson(e.value) case final choice?) '${e.key}': choice,
      },
      learned: {
        for (final e in (json['learned'] as Map? ?? const {}).entries)
          if (e.value is int && WatchOptionsBuilder.isTaste('${e.key}')) '${e.key}': e.value as int,
      },
      pinned: pinnedJson is Map
          ? {
              for (final e in pinnedJson.entries)
                if (TorrentCandidate.fromJson(e.value) case final c?) '${e.key}': c,
            }
          : null,
    );
  }
}

// MARK: - Profiles

/// The look of a viewer's circle: an emoji on a patterned color
/// (Shared/ProfileLook.swift).
class ProfileLook {
  final String emoji;
  final int pattern;
  final int color;
  const ProfileLook(this.emoji, this.pattern, this.color);

  static const emojis = [
    '🍿', '🎬', '🦊', '🐼', '👻', '🤖', '👽', '🐸', '🐙', '🦖', '🐱', '🐶',
    '🐵', '🐯', '🐨', '🦉', '🐧', '🦄', '🦁', '🐰', '🐻', '🐮', '🦈', '🐢',
    '😎', '🤠', '🥷', '🧙', '🦸', '🧛', '🤡', '😺', '🌵', '🌙', '⭐️', '🔥',
    '🍕', '🍩', '🍒', '🥑', '🍉', '🌮', '🚀', '🎸', '🎮', '🎩', '🛸', '🏄',
  ];
  static const patternCount = 8;
  static const colorCount = 10;

  /// The same look for the same id on every device (FNV-1a, like Swift).
  static ProfileLook generated(String seed) {
    var hash = BigInt.parse('cbf29ce484222325', radix: 16);
    final prime = BigInt.parse('100000001b3', radix: 16);
    final mask = (BigInt.one << 64) - BigInt.one;
    for (final byte in utf8.encode(seed)) {
      hash = ((hash ^ BigInt.from(byte)) * prime) & mask;
    }
    int mod(BigInt value, int n) => (value % BigInt.from(n)).toInt();
    return ProfileLook(emojis[mod(hash, emojis.length)], mod(hash >> 16, patternCount), mod(hash >> 32, colorCount));
  }

  static ProfileLook random({List<ProfileLook> avoiding = const []}) {
    final rng = math.Random();
    final free = emojis.where((e) => !avoiding.any((l) => l.emoji == e)).toList();
    final colors = [for (var i = 0; i < colorCount; i++) i].where((c) => !avoiding.any((l) => l.color == c)).toList();
    return ProfileLook(
      free.isEmpty ? emojis.first : free[rng.nextInt(free.length)],
      rng.nextInt(patternCount),
      colors.isEmpty ? rng.nextInt(colorCount) : colors[rng.nextInt(colors.length)],
    );
  }

  Map<String, dynamic> toJson() => {'emoji': emoji, 'pattern': pattern, 'color': color};

  static ProfileLook? fromJson(Object? json) {
    if (json is! Map || json['emoji'] is! String) return null;
    return ProfileLook(json['emoji'] as String, (json['pattern'] as num?)?.toInt() ?? 0, (json['color'] as num?)?.toInt() ?? 0);
  }
}

class ViewerProfile {
  final String id;
  String name;
  int tint;
  DateTime? renamedAt;
  ProfileLook? customLook;

  /// Age limit for a child; null for an adult.
  int? ageLimit;

  ViewerProfile({required this.id, required this.name, this.tint = 0, this.renamedAt, this.customLook, this.ageLimit});

  static const main = 'main';
  static const defaultName = 'Зритель';

  ProfileLook get look => customLook ?? ProfileLook.generated(id);
  bool get hasDefaultName => name.isEmpty || name == defaultName;
  bool get isChild => ageLimit != null;
}

/// One viewer's library, as LibrarySync.Profile writes it.
class ProfileData {
  final Map<String, WatchProgress> history;
  final List<(MediaSummary, DateTime)> watchlist;
  ChoiceMemory memory;
  final Map<String, double> removedHistory;
  final Map<String, double> removedWatchlist;

  ProfileData({
    Map<String, WatchProgress>? history,
    List<(MediaSummary, DateTime)>? watchlist,
    ChoiceMemory? memory,
    Map<String, double>? removedHistory,
    Map<String, double>? removedWatchlist,
  })  : history = history ?? {},
        watchlist = watchlist ?? [],
        memory = memory ?? ChoiceMemory(),
        removedHistory = removedHistory ?? {},
        removedWatchlist = removedWatchlist ?? {};

  static ProfileData fromJson(Map json) {
    final history = <String, WatchProgress>{};
    final entries = (json['history'] as Map?)?['entries'];
    if (entries is Map) {
      for (final value in entries.values) {
        final p = WatchProgress.fromJson(value);
        if (p != null) history[p.id] = p;
      }
    }
    final watchlist = <(MediaSummary, DateTime)>[];
    for (final e in ((json['watchlist'] as Map?)?['entries'] as List? ?? const [])) {
      if (e is! Map) continue;
      final item = mediaFromApple(e['item']);
      final added = readAppleDate(e['addedAt']);
      if (item != null && added != null) watchlist.add((item, added));
    }
    return ProfileData(
      history: history,
      watchlist: watchlist,
      memory: ChoiceMemory.fromJson(json['memory']),
      removedHistory: _dates(json['removedHistory']),
      removedWatchlist: _dates(json['removedWatchlist']),
    );
  }

  Map<String, dynamic> toJson() => {
        'history': {
          'entries': {for (final p in history.values) p.id: p.toJson()},
        },
        'watchlist': {
          'entries': [
            for (final (item, added) in watchlist) {'item': appleMedia(item), 'addedAt': appleDate(added)},
          ],
        },
        'memory': memory.toJson(),
        'removedHistory': removedHistory,
        'removedWatchlist': removedWatchlist,
      };

  /// Removals older than 90 days are forgotten.
  void prune() {
    final horizon = appleDate(DateTime.now().subtract(const Duration(days: 90)));
    removedHistory.removeWhere((_, at) => at <= horizon);
    removedWatchlist.removeWhere((_, at) => at <= horizon);
  }
}

/// One viewer as LibrarySync.Profile: what goes into a snapshot.
Map<String, dynamic> profileJson(ViewerProfile p, ProfileData data) => {
      'name': p.name,
      'tint': p.tint,
      if (p.renamedAt != null) 'renamedAt': appleDate(p.renamedAt!),
      if (p.customLook != null) 'look': p.customLook!.toJson(),
      'ageLimit': p.ageLimit ?? -1,
      ...data.toJson(),
    };

// MARK: - Library

/// Profiles and their libraries on this computer.
class Library extends ChangeNotifier {
  Library._();
  static final instance = Library._();

  static const historyLimit = 300;

  final profiles = <ViewerProfile>[];
  final _data = <String, ProfileData>{};

  /// Removed viewers with the time: the removal travels between devices.
  final deletedProfiles = <String, double>{};

  /// Viewers hidden on this device only.
  final hiddenProfiles = <String>{};
  String activeProfile = ViewerProfile.main;
  DateTime? since;

  /// Bumped on every change sync should carry.
  int revision = 0;

  /// Called after a change worth syncing.
  VoidCallback? onChange;

  bool _loaded = false;
  Timer? _saveTimer;

  ViewerProfile get current => profiles.firstWhere((p) => p.id == activeProfile, orElse: () => profiles.first);
  ProfileData get _active => _data.putIfAbsent(activeProfile, ProfileData.new);
  ProfileData dataOf(String id) => _data.putIfAbsent(id, ProfileData.new);

  List<ViewerProfile> get visibleProfiles =>
      profiles.where((p) => p.id == activeProfile || !hiddenProfiles.contains(p.id)).toList();

  /// "Viewer" in the interface language for the default name.
  String displayName(ViewerProfile p) => p.hasDefaultName ? (_defaultNameLocalized?.call() ?? p.name) : p.name;
  static String Function()? _defaultNameLocalized;
  static set defaultNameLocalized(String Function() f) => _defaultNameLocalized = f;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final json = await Storage.read('library');
    for (final raw in (json?['profiles'] as List? ?? const []).whereType<Map>()) {
      final id = raw['id'] as String?;
      if (id == null) continue;
      profiles.add(ViewerProfile(
        id: id,
        name: raw['name'] as String? ?? ViewerProfile.defaultName,
        tint: (raw['tint'] as num?)?.toInt() ?? 0,
        renamedAt: readAppleDate(raw['renamedAt']),
        customLook: ProfileLook.fromJson(raw['look']),
        ageLimit: (raw['ageLimit'] as num?)?.toInt(),
      ));
      final data = raw['library'];
      if (data is Map) _data[id] = ProfileData.fromJson(data);
    }
    if (profiles.isEmpty) profiles.add(ViewerProfile(id: ViewerProfile.main, name: ViewerProfile.defaultName));
    deletedProfiles.addAll(_dates(json?['deletedProfiles']));
    hiddenProfiles.addAll((json?['hiddenProfiles'] as List? ?? const []).whereType<String>());
    final active = json?['activeProfile'] as String?;
    activeProfile = profiles.any((p) => p.id == active) ? active! : profiles.first.id;
    since = readAppleDate(json?['since']) ?? DateTime.now();
    if (json == null) _scheduleSave();
    notifyListeners();
  }

  void _changed({bool sync = true}) {
    revision++;
    notifyListeners();
    _scheduleSave();
    if (sync) onChange?.call();
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), save);
  }

  Future<void> save() async {
    _saveTimer?.cancel();
    await Storage.write('library', {
      'since': appleDate(since ?? DateTime.now()),
      'activeProfile': activeProfile,
      'deletedProfiles': deletedProfiles,
      'hiddenProfiles': hiddenProfiles.toList(),
      'profiles': [
        for (final p in profiles)
          {
            'id': p.id,
            'name': p.name,
            'tint': p.tint,
            if (p.renamedAt != null) 'renamedAt': appleDate(p.renamedAt!),
            if (p.customLook != null) 'look': p.customLook!.toJson(),
            'ageLimit': ?p.ageLimit,
            'library': dataOf(p.id).toJson(),
          },
      ],
    });
  }

  // MARK: Profiles

  void switchProfile(String id) {
    if (!profiles.any((p) => p.id == id) || id == activeProfile) return;
    activeProfile = id;
    _changed();
  }

  ViewerProfile addProfile(String name, {ProfileLook? look, int? ageLimit}) {
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36).substring(2);
    final profile = ViewerProfile(
      id: id,
      name: name.trim().isEmpty ? ViewerProfile.defaultName : name.trim(),
      tint: profiles.length,
      renamedAt: DateTime.now(),
      customLook: look ?? ProfileLook.random(avoiding: profiles.map((p) => p.look).toList()),
      ageLimit: ageLimit,
    );
    profiles.add(profile);
    _changed();
    return profile;
  }

  void editProfile(String id, {String? name, ProfileLook? look}) {
    final profile = profiles.where((p) => p.id == id).firstOrNull;
    if (profile == null) return;
    if (name != null) profile.name = name.trim().isEmpty ? ViewerProfile.defaultName : name.trim();
    if (look != null) profile.customLook = look;
    profile.renamedAt = DateTime.now();
    _changed();
  }

  void deleteProfile(String id) {
    if (id == ViewerProfile.main) return;
    profiles.removeWhere((p) => p.id == id);
    _data.remove(id);
    deletedProfiles[id] = appleDate(DateTime.now());
    if (activeProfile == id) activeProfile = ViewerProfile.main;
    _changed();
  }

  void setHidden(String id, bool hidden) {
    hidden ? hiddenProfiles.add(id) : hiddenProfiles.remove(id);
    _changed(sync: false);
  }

  // MARK: History

  void record(WatchProgress progress) {
    final data = _active;
    data.history[progress.id] = progress;
    if (data.history.length > historyLimit) {
      final oldest = data.history.values.toList()..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
      for (final entry in oldest.take(data.history.length - historyLimit)) {
        data.history.remove(entry.id);
      }
    }
    // A started title leaves Watch later.
    if (data.watchlist.any((e) => titleKeyOf(e.$1) == progress.titleKey)) {
      data.watchlist.removeWhere((e) => titleKeyOf(e.$1) == progress.titleKey);
      data.removedWatchlist[progress.titleKey] = appleDate(DateTime.now());
    }
    _changed();
  }

  void removeTitle(String titleKey) {
    final data = _active;
    data.history.removeWhere((_, p) => p.titleKey == titleKey);
    data.removedHistory[titleKey] = appleDate(DateTime.now());
    data.memory.forget(titleKey);
    _changed();
  }

  WatchProgress? progress(String titleKey, {int? season, int? episode}) =>
      _active.history[WatchProgress.idFor(titleKey, season, episode)];

  /// The latest entry of a title: for a series — its last watched episode.
  WatchProgress? latest(String titleKey) {
    WatchProgress? best;
    for (final p in _active.history.values) {
      if (p.titleKey == titleKey && (best == null || p.updatedAt.isAfter(best.updatedAt))) best = p;
    }
    return best;
  }

  List<WatchProgress> get diary => _active.history.values.where((p) => p.item != null).toList()
    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  List<ContinueItem> continueWatching({int limit = 20}) {
    final latestPerTitle = <String, WatchProgress>{};
    for (final p in _active.history.values) {
      final current = latestPerTitle[p.titleKey];
      if (current == null || p.updatedAt.isAfter(current.updatedAt)) latestPerTitle[p.titleKey] = p;
    }
    final sorted = latestPerTitle.values.where((p) => p.item != null).toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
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

  ({double seconds, int movies, int episodes}) get stats {
    var seconds = 0.0;
    var movies = 0, episodes = 0;
    for (final p in _active.history.values) {
      seconds += p.isFinished ? p.duration : p.position;
      if (p.isFinished) p.isSeries ? episodes++ : movies++;
    }
    return (seconds: seconds, movies: movies, episodes: episodes);
  }

  // MARK: Watch later

  List<MediaSummary> get watchlist => _active.watchlist.map((e) => e.$1).toList();

  bool inWatchlist(MediaSummary item) => _active.watchlist.any((e) => titleKeyOf(e.$1) == titleKeyOf(item));

  bool toggleWatchlist(MediaSummary item) {
    final data = _active;
    final key = titleKeyOf(item);
    final had = inWatchlist(item);
    if (had) {
      data.watchlist.removeWhere((e) => titleKeyOf(e.$1) == key);
      data.removedWatchlist[key] = appleDate(DateTime.now());
    } else {
      data.watchlist.insert(0, (item, DateTime.now()));
    }
    _changed();
    return !had;
  }

  // MARK: Choices

  ChoiceMemory get memory => _active.memory;

  void recordChoice(String titleKey, String voiceKey, QualityTier tier, {bool deliberate = false}) {
    memory.record(Choice(voiceKey, tier), titleKey, deliberate: deliberate);
    _changed();
  }

  void pin(TorrentCandidate candidate, String titleKey) {
    memory.pin(candidate, titleKey);
    _changed();
  }

  void preferVoice(String voiceKey) {
    memory.prefer(voiceKey);
    _changed();
  }

  // MARK: Sync

  /// Every viewer in LibrarySync.Profile form.
  Map<String, Map<String, dynamic>> get syncProfiles => {for (final p in profiles) p.id: profileJson(p, dataOf(p.id))};

  void absorbDeleted(Map<String, double> deleted) {
    var changed = false;
    for (final e in deleted.entries) {
      if ((deletedProfiles[e.key] ?? 0) < e.value) deletedProfiles[e.key] = e.value;
    }
    for (final id in deletedProfiles.keys.toList()) {
      if (id == ViewerProfile.main || !profiles.any((p) => p.id == id)) continue;
      profiles.removeWhere((p) => p.id == id);
      _data.remove(id);
      if (activeProfile == id) activeProfile = ViewerProfile.main;
      changed = true;
    }
    if (changed) _changed(sync: false);
  }

  /// Another device's viewers, merged in: the newer entry wins, removals
  /// travel with their time (AppModel.absorb).
  void absorb(Map others) {
    for (final e in others.entries) {
      final id = '${e.key}';
      final other = e.value;
      if (other is! Map || deletedProfiles.containsKey(id)) continue;
      final name = other['name'] as String?;
      final renamed = readAppleDate(other['renamedAt']);
      final look = ProfileLook.fromJson(other['look']);
      final limit = (other['ageLimit'] as num?)?.toInt();
      final local = profiles.where((p) => p.id == id).firstOrNull;
      if (local != null) {
        final localIsDefault = local.renamedAt == null && local.hasDefaultName;
        final remoteIsReal = name != null && name.isNotEmpty && name != ViewerProfile.defaultName;
        if ((renamed != null && renamed.isAfter(local.renamedAt ?? DateTime(1970))) || (localIsDefault && remoteIsReal)) {
          if (name != null) local.name = name;
          if (other['tint'] is int) local.tint = other['tint'] as int;
          if (look != null) local.customLook = look;
          if (limit != null) local.ageLimit = limit < 0 ? null : limit;
          local.renamedAt = renamed;
        }
      } else {
        profiles.add(ViewerProfile(
          id: id,
          name: name ?? ViewerProfile.defaultName,
          tint: (other['tint'] as num?)?.toInt() ?? profiles.length,
          renamedAt: renamed,
          customLook: look,
          ageLimit: limit == null || limit < 0 ? null : limit,
        ));
      }
      _mergeData(dataOf(id), ProfileData.fromJson(other));
    }
    _changed(sync: false);
  }

  void _mergeData(ProfileData mine, ProfileData theirs) {
    for (final e in theirs.removedHistory.entries) {
      mine.removedHistory[e.key] = math.max(mine.removedHistory[e.key] ?? 0, e.value);
    }
    for (final e in theirs.removedWatchlist.entries) {
      mine.removedWatchlist[e.key] = math.max(mine.removedWatchlist[e.key] ?? 0, e.value);
    }
    mine.prune();
    // History: per entry the newer wins; removed titles stay removed.
    for (final p in theirs.history.values) {
      final gone = mine.removedHistory[p.titleKey];
      if (gone != null && gone >= appleDate(p.updatedAt)) continue;
      final current = mine.history[p.id];
      if (current != null && !p.updatedAt.isAfter(current.updatedAt)) continue;
      mine.history[p.id] = p;
    }
    mine.history.removeWhere((_, p) {
      final gone = mine.removedHistory[p.titleKey];
      return gone != null && appleDate(p.updatedAt) <= gone;
    });
    if (mine.history.length > historyLimit) {
      final oldest = mine.history.values.toList()..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
      for (final entry in oldest.take(mine.history.length - historyLimit)) {
        mine.history.remove(entry.id);
      }
    }
    // Watch later: union, minus removals newer than the addition.
    final byKey = {for (final e in mine.watchlist) titleKeyOf(e.$1): e};
    for (final e in theirs.watchlist) {
      byKey.putIfAbsent(titleKeyOf(e.$1), () => e);
    }
    final merged = byKey.entries
        .where((e) => mine.removedWatchlist[e.key] == null || appleDate(e.value.$2) > mine.removedWatchlist[e.key]!)
        .map((e) => e.value)
        .toList()
      ..sort((a, b) => b.$2.compareTo(a.$2));
    mine.watchlist
      ..clear()
      ..addAll(merged);
    mine.memory.merge(theirs.memory);
  }
}
