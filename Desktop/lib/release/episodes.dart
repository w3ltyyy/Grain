// A port of GrainRelease's EpisodeMatcher: which file in a release is which
// episode.

import 'core.dart';
import 'parser.dart';

/// Finder-like order: case-insensitive, numbers by value ("2" before "10").
int naturalCompare(String a, String b) {
  final x = a.toLowerCase(), y = b.toLowerCase();
  var i = 0, j = 0;
  bool digit(int c) => c >= 0x30 && c <= 0x39;
  while (i < x.length && j < y.length) {
    final cx = x.codeUnitAt(i), cy = y.codeUnitAt(j);
    if (digit(cx) && digit(cy)) {
      var ei = i, ej = j;
      while (ei < x.length && digit(x.codeUnitAt(ei))) {
        ei++;
      }
      while (ej < y.length && digit(y.codeUnitAt(ej))) {
        ej++;
      }
      final nx = BigInt.parse(x.substring(i, ei)), ny = BigInt.parse(y.substring(j, ej));
      final c = nx.compareTo(ny);
      if (c != 0) return c;
      i = ei;
      j = ej;
      continue;
    }
    if (cx != cy) return cx.compareTo(cy);
    i++;
    j++;
  }
  return (x.length - i).compareTo(y.length - j);
}

class EpisodeEntry {
  final int? season;
  final int episode;
  final TorrentFile video;
  final List<TorrentFile> audioTracks;
  final List<TorrentFile> subtitles;
  const EpisodeEntry(this.season, this.episode, this.video, this.audioTracks, this.subtitles);
}

class MediaLayout {
  final List<EpisodeEntry> episodes;
  final List<TorrentFile> extras;
  final List<TorrentFile> unmatched;
  final Confidence? confidence;
  const MediaLayout(this.episodes, this.extras, this.unmatched, this.confidence);
}

class EpisodeMatcher {
  const EpisodeMatcher();

  MediaLayout match(List<TorrentFile> files, {int? expectedEpisodeCount}) {
    final videos = files.where((f) => f.isPlayableVideo).toList();
    final extras = videos.where(isExtra).toList();
    final candidates = stableSorted(videos.where((f) => !isExtra(f)), (a, b) => naturalCompare(a.path, b.path));
    var entries = <(int?, int, TorrentFile)>[];
    var unmatched = <TorrentFile>[];
    for (final file in candidates) {
      final n = number(file);
      if (n != null) {
        entries.add((n.$1, n.$2, file));
      } else {
        unmatched.add(file);
      }
    }
    var confidence = entries.isEmpty ? null : Confidence.explicit;
    if (entries.isEmpty && expectedEpisodeCount != null && candidates.length == expectedEpisodeCount) {
      final season = candidates.map(seasonFromFolders).whereType<int>().firstOrNull;
      entries = [for (var i = 0; i < candidates.length; i++) (season, i + 1, candidates[i])];
      unmatched = [];
      confidence = Confidence.inferred;
    }
    final audio = files.where((f) => f.isExternalAudio).toList();
    final subtitles = files.where((f) => f.isSubtitle).toList();
    final episodes = stableSorted(
      entries.map((e) => EpisodeEntry(e.$1, e.$2, e.$3, _companions(e.$3, audio), _companions(e.$3, subtitles))),
      (a, b) {
        final s = (a.season ?? 0).compareTo(b.season ?? 0);
        return s != 0 ? s : a.episode.compareTo(b.episode);
      },
    );
    return MediaLayout(episodes, extras, unmatched, confidence);
  }

  (int?, int)? number(TorrentFile file) {
    final name = file.name;
    final folderSeason = seasonFromFolders(file);
    final found = Patterns.seasonEpisode(name);
    if (found != null) return (found.$1 ?? folderSeason, found.$2);
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final nameSeason = Patterns.season(stem);
    if (folderSeason != null) {
      final combined = _combinedNumber(name, folderSeason);
      if (combined != null) return (folderSeason, combined);
    }
    final bare = Patterns.bareEpisode(name);
    if (bare != null) return (nameSeason ?? folderSeason, bare);
    final season = folderSeason ?? nameSeason;
    final leading = Patterns.leadingEpisode(name);
    if (season != null && leading != null && leading >= 1 && leading <= 99) return (season, leading);
    return null;
  }

  /// The file of one episode, or null when the release does not hold it.
  TorrentFile? file(int season, int episode, MediaLayout layout, List<TorrentFile> files) {
    final exact = layout.episodes.where((e) => e.season == season && e.episode == episode).firstOrNull;
    if (exact != null) return exact.video;
    final seasonless = layout.episodes.where((e) => e.season == null && e.episode == episode).toList();
    final otherSeasons = layout.episodes.map((e) => e.season).whereType<int>().toSet()..remove(season);
    if (seasonless.length == 1 && otherSeasons.isEmpty) return seasonless.first.video;
    final inFolder = stableSorted(
      files.where((f) => f.isPlayableVideo && !isExtra(f) && seasonFromFolders(f) == season),
      (a, b) => naturalCompare(a.path, b.path),
    );
    final numbered = layout.episodes.map((e) => e.video.id).toSet();
    if (inFolder.isNotEmpty && inFolder.every((f) => !numbered.contains(f.id)) && episode <= inFolder.length) {
      return inFolder[episode - 1];
    }
    return null;
  }

  int? _combinedNumber(String name, int season) {
    final prefix = '$season';
    for (final match in Patterns.standaloneNumbers(name)) {
      if (match.length != prefix.length + 2 || !match.startsWith(prefix)) continue;
      final episode = int.tryParse(match.substring(match.length - 2));
      if (episode == null || episode < 1 || episode > 99) continue;
      return episode;
    }
    return null;
  }

  int? seasonFromFolders(TorrentFile file) {
    final components = file.path.split('/').where((p) => p.isNotEmpty).toList();
    if (components.isNotEmpty) components.removeLast();
    for (final component in components.reversed) {
      final season = Patterns.season(component);
      if (season != null) return season;
      if (component.length <= 2) {
        final bare = int.tryParse(component);
        if (bare != null && bare >= 1 && bare <= 60) return bare;
      }
    }
    return null;
  }

  static const _extraFolders = [
    'bonus', 'bonuses', 'extra', 'extras', 'featurette', 'featurettes',
    'special', 'specials', 'deleted', 'behind the scenes', 'making of',
    'доп', 'дополнительные', 'бонус', 'бонусы', 'допматериалы',
    'материалы', 'трейлер', 'trailer', 'sample', 'proof',
  ];

  bool isExtra(TorrentFile file) {
    if (file.looksLikeSample) return true;
    final lowered = file.path.toLowerCase();
    final parts = lowered.split('/').where((p) => p.isNotEmpty).toList();
    final name = parts.isEmpty ? lowered : parts.removeLast();
    for (final folder in parts) {
      if (_extraFolders.any(folder.contains)) return true;
    }
    return _extraFolders.any(name.startsWith);
  }

  List<TorrentFile> _companions(TorrentFile video, List<TorrentFile> files) {
    final base = _baseName(video.path);
    return files.where((f) {
      final candidate = _baseName(f.path);
      return candidate == base || candidate.startsWith(base) || base.startsWith(candidate);
    }).toList();
  }

  String _baseName(String path) {
    final name = path.split('/').last;
    final dot = name.lastIndexOf('.');
    return (dot > 0 ? name.substring(0, dot) : name).toLowerCase().trim();
  }
}
