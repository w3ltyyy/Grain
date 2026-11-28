import 'dart:math' as math;

/// What a release name tells: resolution, picture, source, voice, seasons.
///
/// A port of GrainRelease from the Apple apps, trimmed to what choosing a
/// release needs. Words are matched on token boundaries, so "ts" in "hits"
/// is not a telesync.
enum Resolution {
  sd480(480),
  hd720(720),
  fhd1080(1080),
  uhd2160(2160);

  final int lines;
  const Resolution(this.lines);

  String get label => lines == 2160 ? '4K' : '${lines}p';
}

enum DynamicRange { sdr, hdr10, hdr10plus, hlg, dolbyVision }

/// Where the video came from, with a quality tier from 0 to 100.
enum VideoSource {
  bdRemux(100, 'BDRemux'),
  bluRay(95, 'Blu-ray'),
  webDL(85, 'WEB-DL'),
  bdRip(80, 'BDRip'),
  webRip(72, 'WEBRip'),
  webDLRip(68, 'WEB-DLRip'),
  hdtv(60, 'HDTV'),
  hdRip(55, 'HDRip'),
  hdtvRip(50, 'HDTVRip'),
  dvd(45, 'DVD'),
  dvdRip(40, 'DVDRip'),
  satRip(35, 'SATRip'),
  tvRip(30, 'TVRip'),
  vhsRip(15, 'VHSRip'),
  telesync(5, 'TS'),
  cam(0, 'CAMRip');

  final int tier;
  final String label;
  const VideoSource(this.tier, this.label);

  bool get isScreener => this == telesync || this == cam;
}

/// Voice kinds, as release names write them.
enum VoiceKind {
  dubbing,
  multiVoice,
  twoVoice,
  singleVoice,
  author,
  amateurMulti,
  amateurTwo,
  amateurSingle,
  original,
  subtitles,
}

/// Coarse groups the viewer chooses between.
enum VoiceGroup { dubbing, multiVoice, author, amateur, original, unknown }

VoiceGroup groupOf(VoiceKind kind) => switch (kind) {
      VoiceKind.dubbing => VoiceGroup.dubbing,
      VoiceKind.multiVoice || VoiceKind.twoVoice || VoiceKind.singleVoice => VoiceGroup.multiVoice,
      VoiceKind.author => VoiceGroup.author,
      VoiceKind.amateurMulti || VoiceKind.amateurTwo || VoiceKind.amateurSingle => VoiceGroup.amateur,
      VoiceKind.original || VoiceKind.subtitles => VoiceGroup.original,
    };

class ParsedRelease {
  Resolution? resolution;

  /// The name said it, rather than it being inferred from size and length.
  bool resolutionExplicit = false;
  DynamicRange dynamicRange = DynamicRange.sdr;
  VideoSource? source;
  bool hevc = false;
  final voices = <VoiceKind>{};
  final studios = <String>{};
  List<int> seasons = [];
  (int, int)? episodes;
  bool collection = false;
  bool hasRussian = false;

  /// Stereo 3D (half side-by-side / over-under): unwatchable on a flat screen.
  bool threeD = false;

  bool get isScreener => source?.isScreener ?? false;

  Set<VoiceGroup> get voiceGroups => voices.isEmpty ? {VoiceGroup.unknown} : voices.map(groupOf).toSet();
}

class ReleaseParser {
  static const _resolutions = [
    ('2160p', Resolution.uhd2160), ('2160', Resolution.uhd2160), ('4k', Resolution.uhd2160), ('uhd', Resolution.uhd2160),
    ('1080p', Resolution.fhd1080), ('1080i', Resolution.fhd1080), ('1080', Resolution.fhd1080),
    ('fullhd', Resolution.fhd1080), ('fhd', Resolution.fhd1080),
    ('720p', Resolution.hd720), ('720', Resolution.hd720),
    ('480p', Resolution.sd480), ('480', Resolution.sd480), ('sd', Resolution.sd480),
  ];

  static const _sources = [
    ('bdremux', VideoSource.bdRemux), ('bd remux', VideoSource.bdRemux), ('blu-ray remux', VideoSource.bdRemux),
    ('bluray remux', VideoSource.bdRemux), ('remux', VideoSource.bdRemux),
    ('blu-ray', VideoSource.bluRay), ('bluray', VideoSource.bluRay), ('blu ray', VideoSource.bluRay),
    ('hybridrip', VideoSource.bdRip), ('bdrip', VideoSource.bdRip), ('bd-rip', VideoSource.bdRip), ('brrip', VideoSource.bdRip),
    ('web-dlrip', VideoSource.webDLRip), ('webdlrip', VideoSource.webDLRip),
    ('web-dl', VideoSource.webDL), ('webdl', VideoSource.webDL), ('web dl', VideoSource.webDL),
    ('webrip', VideoSource.webRip), ('web-rip', VideoSource.webRip),
    ('hdtvrip', VideoSource.hdtvRip), ('hdtv', VideoSource.hdtv),
    ('hdrip', VideoSource.hdRip), ('dvdrip', VideoSource.dvdRip), ('dvd5', VideoSource.dvd), ('dvd9', VideoSource.dvd),
    ('dvd', VideoSource.dvd), ('satrip', VideoSource.satRip), ('tvrip', VideoSource.tvRip), ('vhsrip', VideoSource.vhsRip),
    ('telesync', VideoSource.telesync), ('hdts', VideoSource.telesync), ('ts', VideoSource.telesync),
    ('camrip', VideoSource.cam), ('hdcam', VideoSource.cam), ('cam', VideoSource.cam),
  ];

  static const _dynamicRanges = [
    ('hdr10+', DynamicRange.hdr10plus), ('hdr10plus', DynamicRange.hdr10plus), ('hdr10', DynamicRange.hdr10),
    ('hlg', DynamicRange.hlg), ('hdr', DynamicRange.hdr10),
    ('dolby vision', DynamicRange.dolbyVision), ('dovi', DynamicRange.dolbyVision), ('dv', DynamicRange.dolbyVision),
  ];

  static const _voiceCodes = {
    'дб': VoiceKind.dubbing, 'дуб': VoiceKind.dubbing, 'дубляж': VoiceKind.dubbing,
    'пм': VoiceKind.multiVoice, 'пд': VoiceKind.twoVoice, 'по': VoiceKind.singleVoice,
    'лм': VoiceKind.amateurMulti, 'лд': VoiceKind.amateurTwo, 'ло': VoiceKind.amateurSingle,
    'ап': VoiceKind.author, 'ст': VoiceKind.subtitles, 'суб': VoiceKind.subtitles,
    'ориг': VoiceKind.original, 'оригинал': VoiceKind.original,
    'd': VoiceKind.dubbing, 'dub': VoiceKind.dubbing,
    'p': VoiceKind.multiVoice, 'mvo': VoiceKind.multiVoice, 'p2': VoiceKind.twoVoice, 'dvo': VoiceKind.twoVoice,
    'a': VoiceKind.author, 'avo': VoiceKind.author, 'l': VoiceKind.amateurMulti,
    'l1': VoiceKind.amateurSingle, 'l2': VoiceKind.amateurTwo, 'vo': VoiceKind.singleVoice,
    'sub': VoiceKind.subtitles, 'subs': VoiceKind.subtitles, 'original': VoiceKind.original,
    'orig': VoiceKind.original, 'р': VoiceKind.multiVoice,
  };

  static const _voicePhrases = [
    ('многоголосый', VoiceKind.multiVoice), ('многоголосая', VoiceKind.multiVoice),
    ('двухголосый', VoiceKind.twoVoice), ('одноголосый', VoiceKind.singleVoice),
    ('дублированный', VoiceKind.dubbing), ('дубляж', VoiceKind.dubbing),
    ('авторский', VoiceKind.author), ('любительский', VoiceKind.amateurMulti), ('субтитры', VoiceKind.subtitles),
  ];

  static const _studios = [
    ('red head sound', VoiceKind.dubbing), ('lostfilm', VoiceKind.multiVoice), ('lost film', VoiceKind.multiVoice),
    ('newstudio', VoiceKind.multiVoice), ('alexfilm', VoiceKind.multiVoice), ('baibako', VoiceKind.multiVoice),
    ('coldfilm', VoiceKind.multiVoice), ('amedia', VoiceKind.multiVoice), ('hdrezka', VoiceKind.multiVoice),
    ('tvshows', VoiceKind.multiVoice), ('jaskier', VoiceKind.multiVoice), ('кураж-бамбей', VoiceKind.singleVoice),
    ('кубик в кубе', VoiceKind.twoVoice), ('сыендук', VoiceKind.singleVoice), ('гоблин', VoiceKind.author),
    ('пифагор', VoiceKind.dubbing), ('мосфильм', VoiceKind.dubbing), ('невафильм', VoiceKind.dubbing),
    ('кравец', VoiceKind.multiVoice), ('linefilm', VoiceKind.multiVoice), ('novamedia', VoiceKind.multiVoice),
    ('ideafilm', VoiceKind.multiVoice), ('anilibria', VoiceKind.multiVoice), ('rudub', VoiceKind.dubbing),
  ];

  static final _authors = ['гаврилов', 'живов', 'володарский', 'михалев', 'михалёв', 'горчаков', 'сербин', 'визгунов'];

  static final _seasonLatin = RegExp(r'\bs(\d{1,2})(?:\s*[-–—]\s*s?(\d{1,2}))?(?!\d)', caseSensitive: false);
  static final _seasonBefore = RegExp(r'(\d{1,2})(?:\s*[-–—]\s*(\d{1,2}))?\s*сезон', caseSensitive: false);
  static final _seasonAfter = RegExp(r'сезон[ыиіy]*[\s:]*(\d{1,2})(?:\s*[-–—]\s*(\d{1,2}))?', caseSensitive: false);
  static final _seasonWord = RegExp(r'\bseasons?[\s._:]*(\d{1,2})(?:\s*[-–—]\s*(\d{1,2}))?(?!\d)', caseSensitive: false);
  static final _episodeLatin = RegExp(r'\bs\d{1,2}\s*e(\d{1,3})(?:\s*[-–—]\s*e?(\d{1,3}))?\b', caseSensitive: false);
  static final _episodeAfter = RegExp(r'сери[ияйії]*[\s:]*(\d{1,3})(?:\s*[-–—]\s*(\d{1,3}))?', caseSensitive: false);
  static final _episodeOutOf = RegExp(r'\((\d{1,3})(?:\s*[-–—]\s*(\d{1,3}))?\s*(?:из|of)\s*\d{1,3}\)', caseSensitive: false);

  /// Tokens: lowercase words split on anything but letters, digits, + and -.
  static List<String> _tokens(String text) =>
      text.toLowerCase().split(RegExp(r'[^a-zа-яё0-9+\-]+')).where((t) => t.isNotEmpty).toList();

  static bool _hasPhrase(String lower, List<String> tokens, String phrase) {
    if (!phrase.contains(' ') && !phrase.contains('-')) return tokens.contains(phrase);
    return RegExp('(^|[^a-zа-яё0-9])${RegExp.escape(phrase)}(\$|[^a-zа-яё0-9])').hasMatch(lower);
  }

  ParsedRelease parse(String title, {int sizeBytes = 0, int? runtimeMinutes, int? episodeCount}) {
    final result = ParsedRelease();
    final lower = title.toLowerCase();
    final tokens = _tokens(title);

    for (final (word, resolution) in _resolutions) {
      if (_hasPhrase(lower, tokens, word)) {
        result.resolution = resolution;
        result.resolutionExplicit = true;
        break;
      }
    }
    for (final (word, source) in _sources) {
      if (_hasPhrase(lower, tokens, word)) {
        result.source = source;
        break;
      }
    }
    for (final (word, range) in _dynamicRanges) {
      if (_hasPhrase(lower, tokens, word)) {
        result.dynamicRange = range;
        break;
      }
    }
    result.hevc = ['hevc', 'h265', 'x265', 'h.265'].any(lower.contains);

    // Voices: codes like "Dub", "MVO", "П", phrases, studios and authors.
    for (final token in tokens) {
      final kind = _voiceCodes[token];
      if (kind != null) result.voices.add(kind);
    }
    for (final (phrase, kind) in _voicePhrases) {
      if (lower.contains(phrase)) result.voices.add(kind);
    }
    for (final (studio, kind) in _studios) {
      if (lower.contains(studio)) {
        result.voices.add(kind);
        result.studios.add(studio);
      }
    }
    if (_authors.any(lower.contains)) result.voices.add(VoiceKind.author);
    result.hasRussian = RegExp('[а-яё]').hasMatch(lower);
    result.threeD = tokens.contains('3d') || lower.contains('halfou') || lower.contains('half-ou') ||
        lower.contains('halfsbs') || lower.contains('half-sbs') || RegExp(r'\b3[dд]\b').hasMatch(lower);
    result.collection = ['трилогия', 'дилогия', 'тетралогия', 'антология', 'коллекция', 'collection'].any(lower.contains);

    _seasons(title, result);
    _episodes(title, result);

    // No resolution in the name: infer it from the bitrate — size per minute.
    if (result.resolution == null && sizeBytes > 0 && runtimeMinutes != null && runtimeMinutes > 0) {
      final perEpisode = sizeBytes / math.max(1, episodeCount ?? 1);
      final megabytesPerMinute = perEpisode / 1e6 / runtimeMinutes;
      result.resolution = megabytesPerMinute > 90
          ? Resolution.uhd2160
          : megabytesPerMinute > 22
              ? Resolution.fhd1080
              : megabytesPerMinute > 9
                  ? Resolution.hd720
                  : Resolution.sd480;
    }
    return result;
  }

  void _seasons(String title, ParsedRelease result) {
    for (final pattern in [_seasonLatin, _seasonBefore, _seasonAfter, _seasonWord]) {
      final match = pattern.firstMatch(title);
      if (match == null) continue;
      final first = int.parse(match.group(1)!);
      final last = match.group(2) == null ? first : int.parse(match.group(2)!);
      if (first <= 0 || last < first || last - first > 40) continue;
      result.seasons = [for (var s = first; s <= last; s++) s];
      return;
    }
  }

  void _episodes(String title, ParsedRelease result) {
    for (final pattern in [_episodeLatin, _episodeAfter, _episodeOutOf]) {
      final match = pattern.firstMatch(title);
      if (match == null) continue;
      final first = int.parse(match.group(1)!);
      final last = match.group(2) == null ? first : int.parse(match.group(2)!);
      if (last >= first) {
        result.episodes = (first, last);
        return;
      }
    }
  }
}

/// A release found in one of the user's sources.
class TorrentCandidate {
  final String infoHash;
  final String title;
  final String tracker;
  final String magnet;
  final int sizeBytes;
  final int seeders;
  final int leechers;
  final ParsedRelease parsed;
  final String sourceName;

  TorrentCandidate({
    required this.infoHash,
    required this.title,
    required this.tracker,
    required this.magnet,
    required this.sizeBytes,
    required this.seeders,
    required this.leechers,
    required this.parsed,
    required this.sourceName,
  });

  /// Saved with the watch history: resuming uses the same release.
  Map<String, dynamic> toJson() => {
        'infoHash': infoHash,
        'title': title,
        'tracker': tracker,
        'magnet': magnet,
        'size': sizeBytes,
        'seeders': seeders,
        'leechers': leechers,
        'source': sourceName,
      };

  static TorrentCandidate? fromJson(Map<String, dynamic>? json) {
    if (json == null || json['infoHash'] is! String || json['magnet'] is! String) return null;
    final title = json['title'] as String? ?? '';
    final size = (json['size'] as num?)?.toInt() ?? 0;
    return TorrentCandidate(
      infoHash: json['infoHash'] as String,
      title: title,
      tracker: json['tracker'] as String? ?? '',
      magnet: json['magnet'] as String,
      sizeBytes: size,
      seeders: (json['seeders'] as num?)?.toInt() ?? 0,
      leechers: (json['leechers'] as num?)?.toInt() ?? 0,
      parsed: ReleaseParser().parse(title, sizeBytes: size),
      sourceName: json['source'] as String? ?? '',
    );
  }

  static final _hash = RegExp(r'^[0-9a-fA-F]{40}$');
  static final _magnetHash = RegExp(r'xt=urn:btih:([0-9a-zA-Z]{32,40})', caseSensitive: false);

  static String? normalizeHash(String? raw) {
    if (raw == null) return null;
    final value = raw.trim();
    if (_hash.hasMatch(value)) return value.toLowerCase();
    if (value.length == 32) return _base32ToHex(value);
    return null;
  }

  static String? hashFromMagnet(String? magnet) {
    final match = magnet == null ? null : _magnetHash.firstMatch(magnet);
    return normalizeHash(match?.group(1));
  }

  static String? _base32ToHex(String input) {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    var bits = '';
    for (final c in input.toUpperCase().split('')) {
      final index = alphabet.indexOf(c);
      if (index < 0) return null;
      bits += index.toRadixString(2).padLeft(5, '0');
    }
    final buffer = StringBuffer();
    for (var i = 0; i + 4 <= bits.length; i += 4) {
      buffer.write(int.parse(bits.substring(i, i + 4), radix: 2).toRadixString(16));
    }
    return buffer.toString().substring(0, 40);
  }

  static String magnetFor(String hash, String name, {List<String> trackers = const []}) {
    final buffer = StringBuffer('magnet:?xt=urn:btih:$hash&dn=${Uri.encodeQueryComponent(name)}');
    for (final tracker in trackers) {
      buffer.write('&tr=${Uri.encodeQueryComponent(tracker)}');
    }
    return buffer.toString();
  }
}

/// What the viewer prefers. Desktop screens are big: 4K is welcome as long
/// as it fits the size limit.
class RankingPreferences {
  final List<VoiceGroup> voiceOrder;
  final Resolution preferredResolution;
  final int maxSizeBytes;

  const RankingPreferences({
    required this.voiceOrder,
    this.preferredResolution = Resolution.uhd2160,
    this.maxSizeBytes = 40 * 1000 * 1000 * 1000,
  });

  static RankingPreferences forLanguage(bool russian, {int maxSizeGb = 40}) => RankingPreferences(
        voiceOrder: russian
            ? const [VoiceGroup.dubbing, VoiceGroup.multiVoice, VoiceGroup.author, VoiceGroup.amateur, VoiceGroup.original]
            : const [VoiceGroup.original, VoiceGroup.dubbing, VoiceGroup.multiVoice],
        maxSizeBytes: maxSizeGb * 1000 * 1000 * 1000,
      );
}

/// Orders releases: voice first, then picture, source and health; size over
/// the limit and screeners are pushed down.
class Ranker {
  const Ranker();

  List<TorrentCandidate> rank(List<TorrentCandidate> candidates, RankingPreferences p) {
    final scored = candidates.where((c) => !c.parsed.isScreener).map((c) => (c, score(c, p))).toList()
      ..sort((a, b) => b.$2.compareTo(a.$2));
    return scored.map((s) => s.$1).toList();
  }

  double score(TorrentCandidate c, RankingPreferences p) {
    final r = c.parsed;
    var total = 0.0;
    total += 3.0 * _voice(r, p);
    total += 2.5 * _resolution(r, p);
    total += 2.0 * ((r.source?.tier ?? 50) / 100);
    total += 2.6 * _health(c);
    if (c.sizeBytes > p.maxSizeBytes) {
      total -= 4.0 * math.min(1, (c.sizeBytes - p.maxSizeBytes) / p.maxSizeBytes + 0.3);
    }
    if (c.seeders > 0 && c.seeders < 3) total -= 1.5 * 0.6;
    if (c.seeders == 0) total -= 1.5;
    if (r.dynamicRange == DynamicRange.dolbyVision) total -= 3.0 * 0.5;
    if (r.collection) total -= 0.5;
    if (r.threeD) total -= 4.0;
    return total;
  }

  double _voice(ParsedRelease r, RankingPreferences p) {
    final groups = r.voiceGroups;
    if (groups.contains(VoiceGroup.unknown)) return r.hasRussian ? 0.4 : 0.25;
    for (var i = 0; i < p.voiceOrder.length; i++) {
      if (groups.contains(p.voiceOrder[i])) return 1 - i / p.voiceOrder.length;
    }
    return 0;
  }

  double _resolution(ParsedRelease r, RankingPreferences p) {
    final resolution = r.resolution;
    if (resolution == null) return 0.4;
    final value = switch (resolution) {
      Resolution.uhd2160 => 1.0,
      Resolution.fhd1080 => 0.9,
      Resolution.hd720 => 0.55,
      Resolution.sd480 => 0.2,
    };
    // An inferred resolution is a guess: trust it a little less.
    return r.resolutionExplicit ? value : value * 0.85;
  }

  double _health(TorrentCandidate c) {
    if (c.seeders <= 0) return 0;
    return math.min(1, math.log(c.seeders + 1) / math.log(200));
  }
}
