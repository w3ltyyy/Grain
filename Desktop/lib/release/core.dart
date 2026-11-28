// A port of GrainCore from the Apple apps: the same models, rules and the
// same JSON, so a release saved on a Mac or an iPhone reads here and back.

import 'dart:math' as math;

import '../core/l10n.dart';

/// Apple's JSONEncoder writes dates as seconds since 2001-01-01.
const _appleEpochMs = 978307200000;

double appleDate(DateTime date) => (date.millisecondsSinceEpoch - _appleEpochMs) / 1000;

DateTime fromAppleDate(num seconds) =>
    DateTime.fromMillisecondsSinceEpoch((seconds * 1000).round() + _appleEpochMs);

DateTime? readAppleDate(Object? value) => value is num ? fromAppleDate(value) : null;

/// A stable sort: Swift's sort keeps equal elements in order, Dart's does not.
List<T> stableSorted<T>(Iterable<T> items, int Function(T a, T b) compare) {
  final list = items.toList();
  if (list.length < 2) return list;
  final buffer = List<T>.of(list);
  void merge(int lo, int mid, int hi) {
    var i = lo, j = mid, k = lo;
    while (i < mid && j < hi) {
      buffer[k++] = compare(list[j], list[i]) < 0 ? list[j++] : list[i++];
    }
    while (i < mid) {
      buffer[k++] = list[i++];
    }
    while (j < hi) {
      buffer[k++] = list[j++];
    }
    for (var m = lo; m < hi; m++) {
      list[m] = buffer[m];
    }
  }

  for (var width = 1; width < list.length; width *= 2) {
    for (var lo = 0; lo < list.length - width; lo += width * 2) {
      merge(lo, lo + width, math.min(lo + width * 2, list.length));
    }
  }
  return list;
}

// MARK: - Quality

enum Resolution {
  sd480(480, '480p'),
  hd720(720, '720p'),
  fhd1080(1080, '1080p'),
  uhd2160(2160, '2160p');

  final int raw;
  final String label;
  const Resolution(this.raw, this.label);

  static Resolution? fromRaw(Object? value) => values.where((r) => r.raw == value).firstOrNull;
}

enum Source {
  bdRemux(100, 'BDRemux'),
  bluRay(95, 'Blu-ray'),
  bdRip(85, 'BDRip'),
  webDL(82, 'WEB-DL'),
  webDLRip(70, 'WEB-DLRip'),
  webRip(68, 'WEBRip'),
  hdRip(60, 'HDRip'),
  hdtv(55, 'HDTV'),
  hdtvRip(55, 'HDTVRip'),
  dvdRip(38, 'DVDRip'),
  dvd(40, 'DVD'),
  satRip(30, 'SATRip'),
  tvRip(28, 'TVRip'),
  vhsRip(12, 'VHSRip'),
  telesync(5, 'TS'),
  cam(0, 'CAMRip');

  final int tier;
  final String label;
  const Source(this.tier, this.label);

  bool get isScreener => this == cam || this == telesync;
}

enum VideoCodec {
  h264('H.264'),
  h265('HEVC'),
  av1('AV1'),
  vc1('VC-1'),
  mpeg2('MPEG-2'),
  xvid('XviD'),
  divx('DivX');

  final String label;
  const VideoCodec(this.label);
}

enum DynamicRange {
  sdr('SDR'),
  hdr10('HDR10'),
  hdr10plus('HDR10+'),
  dolbyVision('Dolby Vision'),
  hlg('HLG');

  final String label;
  const DynamicRange(this.label);
}

enum Confidence { explicit, inferred }

T? _byName<T extends Enum>(List<T> values, Object? name) => values.where((v) => v.name == name).firstOrNull;

// MARK: - Voice

enum Language {
  ru,
  uk,
  en,
  other;

  String get label => switch (this) {
        ru => tr('Русский'),
        uk => tr('Украинский'),
        en => tr('Английский'),
        other => tr('Другой'),
      };
}

enum VoiceGroup {
  dubbing,
  multi,
  two,
  single,
  author,
  original,
  subtitles,
  unknown;

  int get order => index;

  String get label => switch (this) {
        dubbing => tr('Дубляж'),
        multi => tr('Многоголосый'),
        two => tr('Двухголосый'),
        single => tr('Одноголосый'),
        author => tr('Авторский'),
        original => tr('Оригинал'),
        subtitles => tr('Субтитры'),
        unknown => tr('Озвучка не указана'),
      };
}

enum VoiceKind {
  dubbing(0),
  multiVoice(1),
  twoVoice(2),
  singleVoice(4),
  amateurMulti(3),
  amateurTwo(6),
  amateurSingle(7),
  author(5),
  original(8),
  subtitles(9);

  final int defaultPriority;
  const VoiceKind(this.defaultPriority);

  VoiceGroup get group => switch (this) {
        dubbing => VoiceGroup.dubbing,
        multiVoice || amateurMulti => VoiceGroup.multi,
        twoVoice || amateurTwo => VoiceGroup.two,
        singleVoice || amateurSingle => VoiceGroup.single,
        author => VoiceGroup.author,
        original => VoiceGroup.original,
        subtitles => VoiceGroup.subtitles,
      };
}

class VoiceTrack {
  final VoiceKind kind;
  final String? studio;
  final String? author;
  final Language language;

  const VoiceTrack(this.kind, {this.studio, this.author, this.language = Language.ru});

  VoiceTrack withStudio(String? value) => VoiceTrack(kind, studio: value, author: author, language: language);

  @override
  bool operator ==(Object other) =>
      other is VoiceTrack && other.kind == kind && other.studio == studio && other.author == author && other.language == language;

  @override
  int get hashCode => Object.hash(kind, studio, author, language);

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'studio': ?studio,
        'author': ?author,
        'language': language.name,
      };

  static VoiceTrack? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = _byName(VoiceKind.values, json['kind']);
    if (kind == null) return null;
    return VoiceTrack(
      kind,
      studio: json['studio'] as String?,
      author: json['author'] as String?,
      language: _byName(Language.values, json['language']) ?? Language.ru,
    );
  }
}

/// A voice group with its language: the top level of the old source screen.
class VoiceKey implements Comparable<VoiceKey> {
  final VoiceGroup group;
  final Language language;
  const VoiceKey(this.group, this.language);

  factory VoiceKey.of(VoiceKind kind, Language language) =>
      VoiceKey(kind.group, kind == VoiceKind.original ? Language.en : language);

  bool matches(VoiceGroup wanted, Language preferred) {
    if (group != wanted) return false;
    return group == VoiceGroup.original || group == VoiceGroup.subtitles || group == VoiceGroup.unknown || language == preferred;
  }

  @override
  int compareTo(VoiceKey other) =>
      group == other.group ? language.name.compareTo(other.language.name) : group.order.compareTo(other.group.order);

  @override
  bool operator ==(Object other) => other is VoiceKey && other.group == group && other.language == language;

  @override
  int get hashCode => Object.hash(group, language);
}

// MARK: - Tracker

enum TitleDialect { cyrillicCodes, latinCodes, englishAbbreviations, trailingStudios, ukrainian, studioOnly }

class Tracker {
  final String raw;
  Tracker(String value) : raw = value.toLowerCase();

  static final rutracker = Tracker('rutracker');

  TitleDialect get dialect => switch (raw) {
        'kinozal' => TitleDialect.cyrillicCodes,
        'rutracker' => TitleDialect.englishAbbreviations,
        'nnmclub' => TitleDialect.trailingStudios,
        'toloka' || 'mazepa' => TitleDialect.ukrainian,
        'lostfilm' || 'baibako' => TitleDialect.studioOnly,
        _ => TitleDialect.latinCodes,
      };

  double get trust => switch (raw) {
        'rutracker' => 1.0,
        'nnmclub' || 'rutor' => 0.9,
        'kinozal' || 'lostfilm' || 'baibako' => 0.85,
        'bitru' || 'megapeer' || 'torrentby' => 0.7,
        'toloka' || 'mazepa' => 0.65,
        _ => 0.6,
      };

  String get label => switch (raw) {
        'rutracker' => 'RuTracker',
        'rutor' => 'Rutor',
        'kinozal' => 'Кинозал',
        'nnmclub' => 'NNM-Club',
        'bitru' => 'BitRu',
        'megapeer' => 'MegaPeer',
        'toloka' => 'Toloka',
        'mazepa' => 'Mazepa',
        'lostfilm' => 'LostFilm',
        'baibako' => 'BaibaKo',
        'torrentby' => 'Torrent.by',
        'selezen' => 'Selezen',
        _ => raw,
      };

  @override
  bool operator ==(Object other) => other is Tracker && other.raw == raw;

  @override
  int get hashCode => raw.hashCode;
}

// MARK: - Info hash

class InfoHash {
  /// 40 hex digits, upper case, like the Apple apps keep it.
  final String value;
  const InfoHash._(this.value);

  static final _hex = RegExp(r'^[0-9A-F]{40}$');
  static const _base32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  static InfoHash? parse(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim().toUpperCase();
    if (trimmed.length == 40 && _hex.hasMatch(trimmed)) return InfoHash._(trimmed);
    if (trimmed.length == 32) {
      final bits = StringBuffer();
      for (final ch in trimmed.split('')) {
        final index = _base32.indexOf(ch);
        if (index < 0) return null;
        bits.write(index.toRadixString(2).padLeft(5, '0'));
      }
      final all = bits.toString();
      final hex = StringBuffer();
      for (var i = 0; i < 160; i += 4) {
        hex.write(int.parse(all.substring(i, i + 4), radix: 2).toRadixString(16).toUpperCase());
      }
      return InfoHash._(hex.toString());
    }
    return null;
  }

  static InfoHash? fromMagnet(String? magnet) {
    if (magnet == null) return null;
    final at = magnet.toLowerCase().indexOf('btih:');
    if (at < 0) return null;
    final tail = magnet.substring(at + 5);
    final end = tail.indexOf(RegExp(r'[&/\s]'));
    return parse(end < 0 ? tail : tail.substring(0, end));
  }

  /// Lower case, as the engine and magnet links write it.
  String get lower => value.toLowerCase();

  @override
  bool operator ==(Object other) => other is InfoHash && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

// MARK: - Parsed release

enum ReleaseFlag { imax, extendedCut, directorsCut, theatricalCut, threeD, collection, licensed, tenBit, openMatte, remastered }

class ParsedRelease {
  Resolution? resolution;
  Confidence? resolutionConfidence;
  Source? source;
  VideoCodec? videoCodec;
  DynamicRange? dynamicRange;
  List<VoiceTrack> voices;
  bool hasSubtitles;
  Set<Language> subtitleLanguages;
  List<int> seasons;

  /// Inclusive episode range, or null.
  (int, int)? episodes;
  int? year;
  List<int> years;
  Set<ReleaseFlag> flags;
  Language language;

  ParsedRelease({
    this.resolution,
    this.resolutionConfidence,
    this.source,
    this.videoCodec,
    this.dynamicRange,
    this.voices = const [],
    this.hasSubtitles = false,
    this.subtitleLanguages = const {},
    this.seasons = const [],
    this.episodes,
    this.year,
    this.years = const [],
    this.flags = const {},
    this.language = Language.ru,
  });

  bool get isScreener => source?.isScreener ?? false;
  bool get isSeries => seasons.isNotEmpty || episodes != null;
  Set<VoiceGroup> get voiceGroups => voices.map((v) => v.kind.group).toSet();

  Set<VoiceKey> get voiceKeys =>
      voices.isEmpty ? {const VoiceKey(VoiceGroup.unknown, Language.ru)} : voices.map((v) => VoiceKey.of(v.kind, v.language)).toSet();

  bool containsGroup(VoiceGroup group) => voices.any((v) => v.kind.group == group);

  int get episodeCount => episodes == null ? 0 : episodes!.$2 - episodes!.$1 + 1;

  /// "1080p · BDRip · HEVC"; an inferred resolution is marked "≈".
  String get shortLabel {
    final res = resolution == null ? null : (resolutionConfidence == Confidence.inferred ? '≈${resolution!.label}' : resolution!.label);
    return [res, source?.label, videoCodec?.label].whereType<String>().join(' · ');
  }

  Map<String, dynamic> toJson() => {
        if (resolution != null) 'resolution': resolution!.raw,
        if (resolutionConfidence != null) 'resolutionConfidence': resolutionConfidence!.name,
        if (source != null) 'source': source!.name,
        if (videoCodec != null) 'videoCodec': videoCodec!.name,
        if (dynamicRange != null) 'dynamicRange': dynamicRange!.name,
        'voices': voices.map((v) => v.toJson()).toList(),
        'hasSubtitles': hasSubtitles,
        'subtitleLanguages': subtitleLanguages.map((l) => l.name).toList(),
        'seasons': seasons,
        if (episodes != null) 'episodes': [episodes!.$1, episodes!.$2],
        'year': ?year,
        'years': years,
        'flags': flags.map((f) => f.name).toList(),
        'language': language.name,
      };

  static ParsedRelease fromJson(Object? json) {
    if (json is! Map) return ParsedRelease();
    final range = json['episodes'];
    return ParsedRelease(
      resolution: Resolution.fromRaw(json['resolution']),
      resolutionConfidence: _byName(Confidence.values, json['resolutionConfidence']),
      source: _byName(Source.values, json['source']),
      videoCodec: _byName(VideoCodec.values, json['videoCodec']),
      dynamicRange: _byName(DynamicRange.values, json['dynamicRange']),
      voices: (json['voices'] as List? ?? const []).map(VoiceTrack.fromJson).whereType<VoiceTrack>().toList(),
      hasSubtitles: json['hasSubtitles'] == true,
      subtitleLanguages:
          (json['subtitleLanguages'] as List? ?? const []).map((l) => _byName(Language.values, l)).whereType<Language>().toSet(),
      seasons: (json['seasons'] as List? ?? const []).whereType<int>().toList(),
      episodes: range is List && range.length == 2 && range[0] is int && range[1] is int ? (range[0] as int, range[1] as int) : null,
      year: json['year'] as int?,
      years: (json['years'] as List? ?? const []).whereType<int>().toList(),
      flags: (json['flags'] as List? ?? const []).map((f) => _byName(ReleaseFlag.values, f)).whereType<ReleaseFlag>().toSet(),
      language: _byName(Language.values, json['language']) ?? Language.ru,
    );
  }
}

// MARK: - Candidate

enum Health { unknown, weak, ok, strong }

class TorrentCandidate {
  final InfoHash infoHash;
  String title;
  Tracker tracker;
  String magnet;
  int sizeBytes;
  int seeders;
  int leechers;
  DateTime? publishedAt;
  String? pageURL;
  ParsedRelease parsed;
  List<Tracker> mirrors;

  /// Which of the user's sources found it. Not synced.
  String sourceName;

  TorrentCandidate({
    required this.infoHash,
    required this.title,
    required this.tracker,
    required this.magnet,
    required this.sizeBytes,
    required this.seeders,
    required this.leechers,
    this.publishedAt,
    this.pageURL,
    required this.parsed,
    this.mirrors = const [],
    this.sourceName = '',
  });

  String get id => infoHash.value;

  TorrentCandidate copy() => TorrentCandidate(
        infoHash: infoHash,
        title: title,
        tracker: tracker,
        magnet: magnet,
        sizeBytes: sizeBytes,
        seeders: seeders,
        leechers: leechers,
        publishedAt: publishedAt,
        pageURL: pageURL,
        parsed: parsed,
        mirrors: mirrors,
        sourceName: sourceName,
      );

  Health get health {
    if (seeders <= 0 && leechers <= 0) return Health.unknown;
    if (seeders <= 0) return Health.weak;
    final peers = effectivePeers;
    if (peers < 10) return Health.weak;
    if (peers < 50) return Health.ok;
    return Health.strong;
  }

  double get effectivePeers => seeders <= 0 ? 0 : seeders + leechers / 3;

  /// The bytes one movie or one episode takes: a season pack shares its size.
  int get watchedBytes {
    final r = parsed;
    if (!r.isSeries) return sizeBytes;
    final int episodes;
    if (r.episodes != null && r.episodeCount > 1) {
      episodes = r.episodeCount;
    } else if (r.episodes == null) {
      episodes = math.max(1, r.seasons.length) * 10;
    } else {
      episodes = 1;
    }
    return sizeBytes ~/ episodes;
  }

  String get sizeLabel => sizeText(sizeBytes);

  Map<String, dynamic> toJson() => {
        'infoHash': {'value': infoHash.value},
        'title': title,
        'tracker': tracker.raw,
        'magnet': magnet,
        'sizeBytes': sizeBytes,
        'seeders': seeders,
        'leechers': leechers,
        if (publishedAt != null) 'publishedAt': appleDate(publishedAt!),
        'pageURL': ?pageURL,
        'parsed': parsed.toJson(),
        'mirrors': mirrors.map((m) => m.raw).toList(),
      };

  static TorrentCandidate? fromJson(Object? json) {
    if (json is! Map) return null;
    final hashField = json['infoHash'];
    final hash = InfoHash.parse(hashField is Map ? hashField['value'] as String? : hashField as String?);
    final magnet = json['magnet'] as String?;
    if (hash == null || magnet == null) return null;
    return TorrentCandidate(
      infoHash: hash,
      title: json['title'] as String? ?? '',
      tracker: Tracker(json['tracker'] as String? ?? ''),
      magnet: magnet,
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      seeders: (json['seeders'] as num?)?.toInt() ?? 0,
      leechers: (json['leechers'] as num?)?.toInt() ?? 0,
      publishedAt: readAppleDate(json['publishedAt']),
      pageURL: json['pageURL'] as String?,
      parsed: ParsedRelease.fromJson(json['parsed']),
      mirrors: (json['mirrors'] as List? ?? const []).whereType<String>().map(Tracker.new).toList(),
    );
  }

  static String magnetFor(InfoHash hash, String name, {List<String> trackers = const []}) {
    final buffer = StringBuffer('magnet:?xt=urn:btih:${hash.lower}&dn=${Uri.encodeQueryComponent(name)}');
    for (final tracker in trackers) {
      buffer.write('&tr=${Uri.encodeQueryComponent(tracker)}');
    }
    return buffer.toString();
  }
}

/// "14 ГБ", "1,4 ГБ", "650 МБ", like the Apple apps.
String sizeText(int bytes) {
  final gb = bytes / 1e9;
  final digits = gb >= 1 && gb < 10 ? 1 : 0;
  final value = (gb >= 1 ? gb : bytes / 1e6).toStringAsFixed(digits);
  final shown = L10n.isRu ? value.replaceAll('.', ',') : value;
  return gb >= 1 ? '$shown ${tr('ГБ')}' : '$shown ${tr('МБ')}';
}

// MARK: - Hints and preferences

class ParseHints {
  final int? sizeBytes;
  final int? runtimeMinutes;
  final int? episodeCount;
  const ParseHints({this.sizeBytes, this.runtimeMinutes, this.episodeCount});

  static const none = ParseHints();

  ParseHints withEpisodes(int count) => ParseHints(sizeBytes: sizeBytes, runtimeMinutes: runtimeMinutes, episodeCount: count);

  double? get bitrateMbps {
    final size = sizeBytes, runtime = runtimeMinutes;
    if (size == null || size <= 0 || runtime == null || runtime <= 0) return null;
    final seconds = (runtime * 60 * math.max(1, episodeCount ?? 1)).toDouble();
    return size * 8 / seconds / 1000000;
  }
}

class RankingPreferences {
  final List<VoiceGroup> voiceOrder;
  final Set<String> favoriteStudios;
  final Resolution? preferredResolution;
  final int? maxSizeBytes;
  final bool allowScreeners;
  final Language language;
  final bool compactScreen;
  final bool avoidsHDR;

  const RankingPreferences({
    this.voiceOrder = const [
      VoiceGroup.dubbing,
      VoiceGroup.multi,
      VoiceGroup.two,
      VoiceGroup.single,
      VoiceGroup.author,
      VoiceGroup.original,
      VoiceGroup.subtitles,
    ],
    this.favoriteStudios = const {},
    this.preferredResolution,
    this.maxSizeBytes,
    this.allowScreeners = false,
    this.language = Language.ru,
    this.compactScreen = false,
    this.avoidsHDR = false,
  });

  static const standard = RankingPreferences();

  /// A computer on a wired or Wi‑Fi network: up to 40 GB, like Grain for Mac.
  static const desktopBudget = 40000000000;
}

// MARK: - Files

class TorrentFile {
  final int id;
  final String path;
  final int length;
  const TorrentFile(this.id, this.path, this.length);

  String get name => path.split('/').last;

  String get fileExtension {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  bool get isPlayableVideo =>
      const ['mkv', 'mp4', 'avi', 'ts', 'm2ts', 'mov', 'm4v', 'webm', 'mpg', 'mpeg', 'wmv'].contains(fileExtension);

  bool get isSubtitle => const ['srt', 'ass', 'ssa', 'sub', 'vtt', 'idx'].contains(fileExtension);

  bool get isExternalAudio => const ['ac3', 'eac3', 'dts', 'mka', 'aac', 'flac', 'mp3', 'wav', 'dtshd'].contains(fileExtension);

  bool get looksLikeSample {
    final lowered = path.toLowerCase();
    if (lowered.contains('sample') || lowered.contains('сэмпл')) return true;
    return isPlayableVideo && length < (100 << 20);
  }
}
