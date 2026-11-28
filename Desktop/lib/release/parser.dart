// A port of GrainRelease's parser (ReleaseParser, VoiceExtractor,
// TokenScanner, Patterns, Dictionaries). Golden-tested against the Swift
// original on the same corpus of real release names.

import 'dart:math' as math;

import 'core.dart';

// MARK: - Token scanner

bool _isWordRune(int r) =>
    (r >= 0x30 && r <= 0x39) ||
    (r >= 0x41 && r <= 0x5A) ||
    (r >= 0x61 && r <= 0x7A) ||
    (r >= 0x0400 && r <= 0x052F) ||
    (r >= 0x00C0 && r <= 0x024F);

String _normalize(String text) => text.toLowerCase().replaceAll('ё', 'е').replaceAll(' ', ' ');

/// Finds dictionary words on word boundaries: "ts" in "hits" is no telesync.
class TokenScanner {
  final String normalized;
  final List<int> _runes;

  TokenScanner(String title)
      : normalized = _normalize(title),
        _runes = _normalize(title).runes.toList();

  bool has(String token) => firstIndex(token) != null;
  bool hasAny(List<String> tokens) => tokens.any(has);

  int? firstIndex(String token) {
    final needle = token.toLowerCase().runes.toList();
    if (needle.isEmpty || _runes.length < needle.length) return null;
    for (var start = 0; start <= _runes.length - needle.length; start++) {
      if (_runes[start] != needle[0]) continue;
      var matched = true;
      for (var k = 1; k < needle.length; k++) {
        if (_runes[start + k] != needle[k]) {
          matched = false;
          break;
        }
      }
      if (!matched) continue;
      if (_boundary(start - 1) && _boundary(start + needle.length)) return start;
    }
    return null;
  }

  bool _boundary(int index) => index < 0 || index >= _runes.length || !_isWordRune(_runes[index]);

  T? firstMatch<T>(List<(String, T)> pairs) {
    for (final (token, value) in pairs) {
      if (has(token)) return value;
    }
    return null;
  }

  List<(String, T)> allMatches<T>(List<(String, T)> pairs) => pairs.where((p) => has(p.$1)).toList();
}

// MARK: - Patterns

/// ICU's \b treats Cyrillic as word characters; Dart's does not. These
/// stand in for \b next to a word character.
const _notAfterWord = r'(?<![\p{L}\p{M}\p{Nd}_])';
const _notBeforeWord = r'(?![\p{L}\p{M}\p{Nd}_])';

RegExp _re(String pattern, {bool ignoreCase = true}) => RegExp(pattern, caseSensitive: !ignoreCase, unicode: true);

class Patterns {
  static final year = _re(r'(?<![\d])(18[5-9]\d|19\d\d|20[0-4]\d)(?![\d])', ignoreCase: false);
  static final seasonLatin = _re('${_notAfterWord}s(\\d{1,2})(?:\\s*[-–—]\\s*s?(\\d{1,2}))?(?!\\d)');
  static final seasonBefore = _re(r'(\d{1,2})(?:\s*[-–—]\s*(\d{1,2}))?\s*сезон');
  static final seasonAfter = _re(r'сезон[ыиіy]*[\s:]*(\d{1,2})(?:\s*[-–—]\s*(\d{1,2}))?');
  static final seasonWord = _re('${_notAfterWord}seasons?[\\s._:]*(\\d{1,2})(?:\\s*[-–—]\\s*(\\d{1,2}))?(?!\\d)');
  static final seasonList = _re(r'сезон[ыиі]?\s*:\s*(\d{1,2}(?:\s*[,–—-]\s*\d{1,2})+)');
  static final seasonCross = _re(r'(?<![\d.])(\d{1,3})\s*[xх]\s*(\d{2,3})(?:\s*[-–—]\s*(\d{2,3}))?(?![\d])');
  static final episodeLatin = _re('${_notAfterWord}s\\d{1,2}\\s*e(\\d{1,3})(?:\\s*[-–—]\\s*e?(\\d{1,3}))?$_notBeforeWord');
  static final episodeAfter = _re(r'сери[ияйії]*[\s:]*(\d{1,3})(?:\s*[-–—]\s*(\d{1,3}))?');
  static final episodeRangeBefore = _re(r'(?<![\d])(\d{1,3})\s*[-–—]\s*(\d{1,3})\s*сери');
  static final episodeOutOf = _re(r'\((\d{1,3})(?:\s*[-–—]\s*(\d{1,3}))?\s*(?:из|iз|з|of)\s*\d{1,3}\)');

  static final fileSeasonEpisode = _re(r's(\d{1,2})[ ._-]*e(\d{1,3})|(?<![\d])(\d{1,2})x(\d{1,3})(?![\d])');
  static final fileBareEpisode = _re('(?:${_notAfterWord}ep?(\\d{1,3})$_notBeforeWord|сери[яи]\\s*(\\d{1,3})|(?<![\\d])(\\d{1,3})\\s*сери[яи]|'
      'серія\\s*(\\d{1,3})|эпизод\\s*(\\d{1,3})|(?<![\\d])(\\d{1,3})\\s*эпизод|\\[(\\d{1,3})\\])');
  static final leadingNumber = _re(r'^(\d{1,3})(?=[ ._\-)\]])', ignoreCase: false);
  static final folderSeason = _re(r'(?:^|[^a-zа-я])s(?:eason)?[ ._-]*(\d{1,2})(?![\d])|сезон[ыи]?\s*(\d{1,2})|(?<![\d])(\d{1,2})\s*сезон');
  static final standaloneNumber = _re(r'(?<![\d])(\d{3,4})(?![\d])', ignoreCase: false);

  static List<List<int?>> captures(RegExp regex, String text) => regex
      .allMatches(text)
      .map((m) => [for (var i = 1; i <= m.groupCount; i++) m.group(i) == null ? null : int.tryParse(m.group(i)!)])
      .toList();

  static (int?, int)? seasonEpisode(String name) {
    final all = captures(fileSeasonEpisode, name);
    if (all.isEmpty) return null;
    final groups = all.first;
    if (groups[0] != null && groups[1] != null) return (groups[0], groups[1]!);
    if (groups.length > 3 && groups[2] != null && groups[3] != null) return (groups[2], groups[3]!);
    return null;
  }

  static int? _firstGroup(RegExp regex, String text) {
    final all = captures(regex, text);
    return all.isEmpty ? null : all.first.whereType<int>().firstOrNull;
  }

  static int? bareEpisode(String name) => _firstGroup(fileBareEpisode, name);
  static int? season(String text) => _firstGroup(folderSeason, text);
  static int? leadingEpisode(String name) => _firstGroup(leadingNumber, name);
  static List<String> standaloneNumbers(String text) => standaloneNumber.allMatches(text).map((m) => m.group(1)!).toList();
}

// MARK: - Dictionaries

class Dictionaries {
  static const resolutions = [
    ('2160p', Resolution.uhd2160), ('2160', Resolution.uhd2160),
    ('1080p', Resolution.fhd1080), ('1080i', Resolution.fhd1080), ('1080', Resolution.fhd1080),
    ('720p', Resolution.hd720), ('720', Resolution.hd720),
    ('480p', Resolution.sd480), ('480', Resolution.sd480),
    ('4k', Resolution.uhd2160), ('uhd', Resolution.uhd2160),
    ('fullhd', Resolution.fhd1080), ('full hd', Resolution.fhd1080), ('fhd', Resolution.fhd1080),
    ('sd', Resolution.sd480),
  ];

  static const sources = [
    ('bdremux', Source.bdRemux), ('bd remux', Source.bdRemux),
    ('blu-ray remux', Source.bdRemux), ('bluray remux', Source.bdRemux), ('remux', Source.bdRemux),
    ('blu-ray', Source.bluRay), ('bluray', Source.bluRay), ('blu ray', Source.bluRay),
    ('hybridrip', Source.bdRip), ('bdrip', Source.bdRip), ('bd-rip', Source.bdRip), ('brrip', Source.bdRip),
    ('web-dlrip', Source.webDLRip), ('webdlrip', Source.webDLRip), ('web dlrip', Source.webDLRip),
    ('web-dl', Source.webDL), ('webdl', Source.webDL), ('web dl', Source.webDL),
    ('webrip', Source.webRip), ('web-rip', Source.webRip),
    ('hdtvrip', Source.hdtvRip), ('hdtv-rip', Source.hdtvRip),
    ('hdtv', Source.hdtv),
    ('hdrip', Source.hdRip), ('hd-rip', Source.hdRip),
    ('dvdrip', Source.dvdRip), ('dvd-rip', Source.dvdRip),
    ('dvd5', Source.dvd), ('dvd9', Source.dvd), ('dvd', Source.dvd),
    ('satrip', Source.satRip), ('tvrip', Source.tvRip),
    ('vhsrip', Source.vhsRip), ('vhs-rip', Source.vhsRip),
    ('telesync', Source.telesync), ('hdts', Source.telesync), ('ts', Source.telesync),
    ('camrip', Source.cam), ('hdcam', Source.cam), ('cam', Source.cam),
  ];

  static const codecs = [
    ('h.265', VideoCodec.h265), ('h265', VideoCodec.h265), ('x265', VideoCodec.h265), ('hevc', VideoCodec.h265),
    ('h.264', VideoCodec.h264), ('h264', VideoCodec.h264), ('x264', VideoCodec.h264), ('avc', VideoCodec.h264),
    ('av1', VideoCodec.av1), ('vc-1', VideoCodec.vc1), ('vc1', VideoCodec.vc1),
    ('mpeg-2', VideoCodec.mpeg2), ('mpeg2', VideoCodec.mpeg2),
    ('xvid', VideoCodec.xvid), ('divx', VideoCodec.divx),
  ];

  static const dynamicRanges = [
    ('hdr10+', DynamicRange.hdr10plus), ('hdr10plus', DynamicRange.hdr10plus),
    ('hdr10', DynamicRange.hdr10), ('hlg', DynamicRange.hlg), ('hdr', DynamicRange.hdr10),
    ('dolby vision', DynamicRange.dolbyVision), ('dovi', DynamicRange.dolbyVision), ('dv', DynamicRange.dolbyVision),
    ('sdr', DynamicRange.sdr),
  ];

  static const flags = [
    ('imax', ReleaseFlag.imax),
    ('open matte', ReleaseFlag.openMatte), ('openmatte', ReleaseFlag.openMatte),
    ("director's cut", ReleaseFlag.directorsCut), ('directors cut', ReleaseFlag.directorsCut),
    ('режиссерская версия', ReleaseFlag.directorsCut), ('режиссерская', ReleaseFlag.directorsCut),
    ('extended cut', ReleaseFlag.extendedCut), ('extended', ReleaseFlag.extendedCut),
    ('расширенная версия', ReleaseFlag.extendedCut),
    ('theatrical', ReleaseFlag.theatricalCut),
    ('3d', ReleaseFlag.threeD),
    ('трилогия', ReleaseFlag.collection), ('дилогия', ReleaseFlag.collection), ('тетралогия', ReleaseFlag.collection),
    ('пенталогия', ReleaseFlag.collection), ('антология', ReleaseFlag.collection), ('коллекция', ReleaseFlag.collection),
    ('лицензия', ReleaseFlag.licensed),
    ('10-bit', ReleaseFlag.tenBit), ('10bit', ReleaseFlag.tenBit), ('10 bit', ReleaseFlag.tenBit),
    ('remastered', ReleaseFlag.remastered), ('ремастеринг', ReleaseFlag.remastered),
  ];

  static const cyrillicVoiceCodes = {
    'дб': VoiceKind.dubbing, 'дуб': VoiceKind.dubbing, 'дубляж': VoiceKind.dubbing,
    'пм': VoiceKind.multiVoice, 'пд': VoiceKind.twoVoice, 'по': VoiceKind.singleVoice,
    'лм': VoiceKind.amateurMulti, 'лд': VoiceKind.amateurTwo, 'ло': VoiceKind.amateurSingle,
    'ап': VoiceKind.author, 'ст': VoiceKind.subtitles, 'суб': VoiceKind.subtitles,
    'ориг': VoiceKind.original, 'оригинал': VoiceKind.original,
  };

  static const latinVoiceCodes = {
    'd': VoiceKind.dubbing, 'dub': VoiceKind.dubbing,
    'p': VoiceKind.multiVoice, 'p1': VoiceKind.multiVoice, 'mvo': VoiceKind.multiVoice,
    'p2': VoiceKind.twoVoice, 'dvo': VoiceKind.twoVoice,
    'a': VoiceKind.author, 'avo': VoiceKind.author,
    'l': VoiceKind.amateurMulti, 'l1': VoiceKind.amateurSingle, 'l2': VoiceKind.amateurTwo,
    'vo': VoiceKind.singleVoice,
    'sub': VoiceKind.subtitles, 'original': VoiceKind.original, 'orig': VoiceKind.original,
    'р': VoiceKind.multiVoice,
    'оригинал': VoiceKind.original, 'ориг': VoiceKind.original, 'суб': VoiceKind.subtitles,
  };

  static const englishVoiceCodes = {
    'dub': VoiceKind.dubbing, 'mvo': VoiceKind.multiVoice, 'dvo': VoiceKind.twoVoice,
    'avo': VoiceKind.author, 'vo': VoiceKind.singleVoice, 'sub': VoiceKind.subtitles,
    'subs': VoiceKind.subtitles, 'original': VoiceKind.original,
  };

  static const studios = [
    ('red head sound', VoiceKind.dubbing),
    ('lostfilm', VoiceKind.multiVoice), ('lost film', VoiceKind.multiVoice),
    ('newstudio', VoiceKind.multiVoice), ('new studio', VoiceKind.multiVoice),
    ('alexfilm', VoiceKind.multiVoice), ('baibako', VoiceKind.multiVoice),
    ('coldfilm', VoiceKind.multiVoice), ('amedia', VoiceKind.multiVoice),
    ('hdrezka', VoiceKind.multiVoice), ('резка', VoiceKind.multiVoice),
    ('tvshows', VoiceKind.multiVoice), ('flarrow films', VoiceKind.multiVoice),
    ('jaskier', VoiceKind.multiVoice), ('sunshine studio', VoiceKind.multiVoice),
    ('кураж-бамбей', VoiceKind.singleVoice), ('кураж бамбей', VoiceKind.singleVoice),
    ('кубик в кубе', VoiceKind.twoVoice),
    ('viruseproject', VoiceKind.twoVoice),
    ('сыендук', VoiceKind.singleVoice), ('гоблин', VoiceKind.author), ('пучков', VoiceKind.author),
    ('пифагор', VoiceKind.dubbing), ('мосфильм', VoiceKind.dubbing), ('невафильм', VoiceKind.dubbing),
    ('sdi media', VoiceKind.dubbing), ('кпк', VoiceKind.multiVoice),
    ('foxcrime', VoiceKind.multiVoice), ('fox', VoiceKind.dubbing),
    ('кравец', VoiceKind.multiVoice), ('kravec', VoiceKind.multiVoice),
    ('videofilm', VoiceKind.multiVoice), ('voize', VoiceKind.multiVoice),
    ('мосфильм-мастер', VoiceKind.dubbing), ('селена интернешнл', VoiceKind.dubbing),
    ('позитив-мультимедиа', VoiceKind.dubbing), ('украина', VoiceKind.multiVoice),
    ('linefilm', VoiceKind.multiVoice), ('line film', VoiceKind.multiVoice),
    ('novamedia', VoiceKind.multiVoice), ('новамедиа', VoiceKind.multiVoice), ('новамедия', VoiceKind.multiVoice),
    ('gears media', VoiceKind.multiVoice), ('omskbird', VoiceKind.multiVoice),
    ('ideafilm', VoiceKind.multiVoice), ('le-production', VoiceKind.multiVoice),
    ('lizard cinema', VoiceKind.multiVoice), ('anilibria', VoiceKind.multiVoice),
    ('bravo records', VoiceKind.dubbing), ('rudub', VoiceKind.dubbing),
    ('kerob', VoiceKind.singleVoice), ('goblin', VoiceKind.author), ('рентв', VoiceKind.multiVoice),
  ];

  static const voicePhrases = [
    ('профессиональный многоголосый', VoiceKind.multiVoice),
    ('многоголосый закадровый', VoiceKind.multiVoice), ('мног. закадровый', VoiceKind.multiVoice),
    ('многоголосый', VoiceKind.multiVoice), ('многоголосая', VoiceKind.multiVoice),
    ('двухголосый закадровый', VoiceKind.twoVoice), ('двухголосый', VoiceKind.twoVoice),
    ('одноголосый закадровый', VoiceKind.singleVoice), ('одноголосый', VoiceKind.singleVoice),
    ('дублированный', VoiceKind.dubbing), ('дубляж', VoiceKind.dubbing), ('дублляж', VoiceKind.dubbing),
    ('авторский', VoiceKind.author), ('любительский', VoiceKind.amateurMulti),
    ('субтитры', VoiceKind.subtitles),
  ];

  static const authors = [
    'гаврилов', 'живов', 'володарский', 'михалев', 'михалёв', 'горчаков',
    'сербин', 'визгунов', 'карцев', 'дольский', 'кашкин', 'чадов',
    'яковлев', 'рябов', 'либергал', 'дохалов', 'марченко', 'królik',
  ];
}

/// Swift's String.capitalized: each word gets an upper-case first letter
/// and lower-case rest.
String capitalized(String s) {
  final buffer = StringBuffer();
  var startOfWord = true;
  for (final rune in s.runes) {
    final ch = String.fromCharCode(rune);
    final isLetter = ch.toLowerCase() != ch.toUpperCase() || (rune >= 0x30 && rune <= 0x39);
    if (isLetter) {
      buffer.write(startOfWord ? ch.toUpperCase() : ch.toLowerCase());
      startOfWord = false;
    } else {
      buffer.write(ch);
      startOfWord = true;
    }
  }
  return buffer.toString();
}

String _trimSpaces(String s) => s.replaceAll(RegExp(r'^[ \t]+|[ \t]+$'), '');

// MARK: - Voices

typedef _Studios = List<(String, VoiceKind)>;

class VoiceExtractor {
  const VoiceExtractor();

  List<VoiceTrack> call(String title, Tracker tracker) {
    final present = TokenScanner(title).allMatches(Dictionaries.studios);
    final found = switch (tracker.dialect) {
      TitleDialect.cyrillicCodes => _fromCyrillicSegment(title, present),
      TitleDialect.latinCodes => _fromPipeSegments(title, present),
      TitleDialect.englishAbbreviations => _fromBracketTail(title, present),
      TitleDialect.trailingStudios => _fromTrailingStudios(title, present),
      TitleDialect.ukrainian => _fromUkrainian(title),
      TitleDialect.studioOnly => [VoiceTrack(VoiceKind.multiVoice, studio: tracker.label)],
    };
    final merged = _attachStudios(found, present);
    return merged.isEmpty ? _fallback(title, present) : _dedupe(merged);
  }

  List<VoiceTrack> _fromCyrillicSegment(String title, _Studios present) {
    final parts = title.split(' / ').map(_trimSpaces).toList();
    final yearIndex = parts.indexWhere(_isYearSegment);
    if (yearIndex < 0 || yearIndex + 1 >= parts.length) return [];
    return parts.skip(yearIndex + 1).take(2).expand((segment) {
      return _splitCodes(segment).map((chunk) {
        final (code, paren) = _splitParenthetical(chunk);
        final kind = Dictionaries.cyrillicVoiceCodes[code];
        if (kind == null) return null;
        return VoiceTrack(
          kind,
          studio: paren == null ? null : _knownStudio(paren, present),
          author: paren == null ? null : _knownAuthor(paren),
        );
      }).whereType<VoiceTrack>();
    }).toList();
  }

  List<VoiceTrack> _fromPipeSegments(String title, _Studios present) {
    return title.split(RegExp('[|@]')).skip(1).expand((segment) {
      return _splitCodes(segment).map((chunk) {
        final (code, paren) = _splitParenthetical(chunk);
        final kind = Dictionaries.latinVoiceCodes[code];
        if (kind != null) {
          return VoiceTrack(
            kind,
            studio: paren == null ? null : _knownStudio(paren, present),
            author: paren == null ? null : _knownAuthor(paren),
          );
        }
        final named = _studioNamed(code, present);
        if (named != null) return VoiceTrack(named.$2, studio: named.$1);
        return null;
      }).whereType<VoiceTrack>();
    }).toList();
  }

  static final _yearGroup = RegExp(r'^\s*(19|20)\d\d');

  List<VoiceTrack> _fromBracketTail(String title, _Studios present) {
    final close = title.lastIndexOf(']');
    if (close < 0) return [];
    var tail = title.substring(close + 1);
    if (_trimSpaces(tail).isEmpty) {
      final open = title.substring(0, close).lastIndexOf('[');
      if (open >= 0) {
        final group = title.substring(open + 1, close);
        if (!_yearGroup.hasMatch(group)) tail = group;
      }
    }
    return _splitCodes(tail).map((chunk) {
      final phrase = TokenScanner(chunk).firstMatch(Dictionaries.voicePhrases);
      if (phrase != null) return VoiceTrack(phrase);
      final author = _knownAuthor(chunk);
      if (author != null) return VoiceTrack(VoiceKind.author, author: author);
      if (chunk == 'англ' || chunk == 'eng') return const VoiceTrack(VoiceKind.original, language: Language.en);
      final (raw, paren) = _splitParenthetical(chunk);
      final words = raw.split(' ').where((w) => w.isNotEmpty);
      final code = words.where((w) => Dictionaries.englishVoiceCodes.containsKey(w)).firstOrNull;
      if (code == null) return null;
      final kind = Dictionaries.englishVoiceCodes[code]!;
      final language = _languageHint(raw) ?? _languageHint(paren ?? '') ?? Language.ru;
      return VoiceTrack(
        kind,
        studio: paren == null ? null : _knownStudio(paren, present),
        author: paren == null ? null : _knownAuthor(paren),
        language: kind == VoiceKind.original ? Language.en : language,
      );
    }).whereType<VoiceTrack>().toList();
  }

  List<VoiceTrack> _fromTrailingStudios(String title, _Studios present) {
    final close = title.lastIndexOf(']');
    if (close < 0) return [];
    final tail = _stripParentheses(title.substring(close + 1));
    if (tail.isEmpty) return [];
    return _splitCodes(tail).map((chunk) {
      final named = _studioNamed(chunk, present);
      if (named != null) return VoiceTrack(named.$2, studio: named.$1);
      final author = _knownAuthor(chunk);
      if (author != null) return VoiceTrack(VoiceKind.author, author: author);
      return null;
    }).whereType<VoiceTrack>().toList();
  }

  String _stripParentheses(String s) {
    final result = StringBuffer();
    var depth = 0;
    for (final rune in s.runes) {
      final ch = String.fromCharCode(rune);
      if (ch == '(' || ch == '[') {
        depth++;
      } else if (ch == ')' || ch == ']') {
        depth = math.max(0, depth - 1);
      } else if (depth == 0) {
        result.write(ch);
      }
    }
    return result.toString().trim();
  }

  List<VoiceTrack> _fromUkrainian(String title) {
    final scanner = TokenScanner(title);
    final tracks = <VoiceTrack>[];
    final audio = TokenScanner(title.split('|').first);
    if (audio.has('ukr')) tracks.add(const VoiceTrack(VoiceKind.dubbing, language: Language.uk));
    if (audio.has('rus')) tracks.add(const VoiceTrack(VoiceKind.multiVoice, language: Language.ru));
    if (audio.has('eng')) tracks.add(const VoiceTrack(VoiceKind.original, language: Language.en));
    if (scanner.has('sub')) tracks.add(const VoiceTrack(VoiceKind.subtitles, language: Language.uk));
    return tracks;
  }

  static final _ukrainian = RegExp(r'(^|[^a-zа-я])(\d+\s*[xх]\s*)?(ukr|укр)(аин[а-я]*)?(?![a-zа-я])');

  List<VoiceTrack> _fallback(String title, _Studios present) {
    final scanner = TokenScanner(title);
    final tracks = <VoiceTrack>[];
    for (final (token, kind) in const [
      ('dub', VoiceKind.dubbing),
      ('mvo', VoiceKind.multiVoice),
      ('dvo', VoiceKind.twoVoice),
      ('avo', VoiceKind.author),
    ]) {
      if (scanner.has(token)) tracks.add(VoiceTrack(kind));
    }
    final phrase = scanner.firstMatch(Dictionaries.voicePhrases);
    if (phrase != null && !tracks.any((t) => t.kind == phrase)) tracks.add(VoiceTrack(phrase));
    for (final (name, kind) in present) {
      tracks.add(VoiceTrack(kind, studio: _displayStudio(name)));
    }
    final author = _knownAuthor(releaseTail(title));
    if (author != null && !tracks.any((t) => t.kind == VoiceKind.author)) {
      tracks.add(VoiceTrack(VoiceKind.author, author: author));
    }
    if (tracks.isEmpty && scanner.hasAny(const ['лицензия', 'itunes'])) tracks.add(const VoiceTrack(VoiceKind.dubbing));
    if (_ukrainian.hasMatch(scanner.normalized) && !tracks.any((t) => t.language == Language.uk)) {
      tracks.add(const VoiceTrack(VoiceKind.multiVoice, language: Language.uk));
    }
    return _dedupe(tracks);
  }

  List<VoiceTrack> _attachStudios(List<VoiceTrack> tracks, _Studios present) {
    if (tracks.isEmpty || present.isEmpty) return tracks;
    final result = [...tracks];
    for (final (name, kind) in present) {
      final display = _displayStudio(name);
      final index = result.indexWhere((t) => t.kind == kind && t.studio == null && t.author == null);
      if (index >= 0) {
        result[index] = result[index].withStudio(display);
      } else if (!result.any((t) => t.studio == display)) {
        result.add(VoiceTrack(kind, studio: display));
      }
    }
    return result;
  }

  List<VoiceTrack> _dedupe(List<VoiceTrack> tracks) {
    final seen = <VoiceTrack>{};
    return stableSorted(tracks.where(seen.add), (a, b) => a.kind.defaultPriority.compareTo(b.kind.defaultPriority));
  }

  static final _multiplier = RegExp(r'^\d+\s*[xх]\s*');

  List<String> _splitCodes(String segment) => _splitTopLevel(segment)
      .map((p) => p.toLowerCase().replaceAll('ё', 'е').trim())
      .where((p) => p.isNotEmpty)
      .map((p) => p.replaceFirst(_multiplier, ''))
      .toList();

  List<String> _splitTopLevel(String segment) {
    final parts = <String>[];
    var current = StringBuffer();
    var depth = 0;
    for (final rune in segment.runes) {
      final ch = String.fromCharCode(rune);
      if (ch == '(' || ch == '[') {
        depth++;
        current.write(ch);
      } else if (ch == ')' || ch == ']') {
        depth = math.max(0, depth - 1);
        current.write(ch);
      } else if (ch == ',' || ch == '+' || ch == '/') {
        if (depth == 0) {
          parts.add(current.toString());
          current = StringBuffer();
        } else {
          current.write(ch);
        }
      } else {
        current.write(ch);
      }
    }
    parts.add(current.toString());
    return parts;
  }

  (String, String?) _splitParenthetical(String s) {
    final open = s.indexOf('(');
    final close = s.lastIndexOf(')');
    if (open < 0 || close < 0 || open >= close) return (_trimSpaces(s), null);
    return (_trimSpaces(s.substring(0, open)), s.substring(open + 1, close));
  }

  String? _knownStudio(String s, _Studios present) {
    final scanner = TokenScanner(s);
    final hit = present.where((p) => scanner.has(p.$1)).firstOrNull;
    return hit == null ? null : _displayStudio(hit.$1);
  }

  static String releaseTail(String title) {
    final start = title.indexOf(RegExp(r'[\[|]'));
    return start < 0 ? '' : title.substring(start);
  }

  String? _knownAuthor(String s) {
    final scanner = TokenScanner(s);
    final hit = Dictionaries.authors.where(scanner.has).firstOrNull;
    return hit == null ? null : capitalized(hit);
  }

  (String, VoiceKind)? _studioNamed(String chunk, _Studios present) {
    if (present.isEmpty) return null;
    final scanner = TokenScanner(chunk);
    final hit = present.where((p) => scanner.has(p.$1)).firstOrNull;
    return hit == null ? null : (_displayStudio(hit.$1), hit.$2);
  }

  Language? _languageHint(String s) {
    final scanner = TokenScanner(s);
    if (scanner.hasAny(const ['ukr', 'укр'])) return Language.uk;
    if (scanner.hasAny(const ['eng', 'англ'])) return Language.en;
    if (scanner.hasAny(const ['rus', 'рус'])) return Language.ru;
    return null;
  }

  String _displayStudio(String key) => switch (key) {
        'lostfilm' || 'lost film' => 'LostFilm',
        'newstudio' || 'new studio' => 'NewStudio',
        'red head sound' => 'Red Head Sound',
        'кубик в кубе' => 'Кубик в Кубе',
        'кураж-бамбей' || 'кураж бамбей' => 'Кураж-Бамбей',
        'hdrezka' || 'резка' => 'HDrezka',
        'sdi media' => 'SDI Media',
        'sunshine studio' => 'Sunshine Studio',
        'flarrow films' => 'Flarrow Films',
        'кпк' => 'КПК',
        'goblin' => 'Гоблин',
        'linefilm' || 'line film' => 'LineFilm',
        'novamedia' || 'новамедиа' || 'новамедия' => 'Novamedia',
        'omskbird' => 'OMSKBIRD',
        'ideafilm' => 'IdeaFilm',
        'le-production' => 'LE-Production',
        'anilibria' => 'AniLibria',
        'rudub' => 'RuDub',
        _ => capitalized(key),
      };

  bool _isYearSegment(String s) {
    final parts = s.split(RegExp('[-–—,]')).map(_trimSpaces).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty || parts.length > 6) return false;
    return parts.every((part) {
      if (part.length != 4) return false;
      final value = int.tryParse(part);
      return value != null && value >= 1900 && value <= 2100;
    });
  }
}

// MARK: - Parser

class ReleaseParser {
  const ReleaseParser();

  static const _voices = VoiceExtractor();

  ParsedRelease parse(String title, Tracker tracker, {ParseHints hints = ParseHints.none}) {
    final scanner = TokenScanner(title);
    final voiceTracks = _voices(title, tracker);
    final (seasons, episodes) = _parseSeries(title);
    final years = _parseYears(title);
    final flags = <ReleaseFlag>{
      for (final (token, flag) in Dictionaries.flags)
        if (scanner.has(token)) flag,
    };
    if (years.length > 1) flags.add(ReleaseFlag.collection);
    final subtitleLanguages = voiceTracks.where((t) => t.kind == VoiceKind.subtitles).map((t) => t.language).toSet();
    final source = scanner.firstMatch(Dictionaries.sources);
    final (resolution, confidence) = _parseResolution(
      scanner,
      source,
      hints,
      _episodesInRelease(seasons, episodes, hints),
    );
    return ParsedRelease(
      resolution: resolution,
      resolutionConfidence: confidence,
      source: source,
      videoCodec: scanner.firstMatch(Dictionaries.codecs),
      dynamicRange: scanner.firstMatch(Dictionaries.dynamicRanges),
      voices: voiceTracks,
      hasSubtitles: subtitleLanguages.isNotEmpty || scanner.hasAny(const ['субтитры', 'субтитри']),
      subtitleLanguages: subtitleLanguages,
      seasons: seasons,
      episodes: episodes,
      year: years.firstOrNull,
      years: years,
      flags: flags,
      language: _parseLanguage(tracker, voiceTracks),
    );
  }

  (Resolution?, Confidence?) _parseResolution(TokenScanner scanner, Source? source, ParseHints hints, int episodesInRelease) {
    final explicit = scanner.firstMatch(Dictionaries.resolutions);
    if (explicit != null) return (explicit, Confidence.explicit);
    final bitrate = hints.withEpisodes(episodesInRelease).bitrateMbps;
    if (bitrate != null) {
      final estimate = resolutionForBitrate(bitrate, scanner.firstMatch(Dictionaries.codecs));
      return (_clamp(estimate, source), Confidence.inferred);
    }
    return switch (source) {
      Source.bdRemux || Source.bluRay => (Resolution.fhd1080, Confidence.inferred),
      Source.dvdRip || Source.dvd || Source.vhsRip || Source.satRip || Source.tvRip || Source.cam || Source.telesync =>
        (Resolution.sd480, Confidence.inferred),
      _ => (null, null),
    };
  }

  static double codecEfficiency(VideoCodec? codec) => switch (codec) {
        VideoCodec.h265 || VideoCodec.av1 => 2.1,
        VideoCodec.xvid || VideoCodec.divx || VideoCodec.mpeg2 => 0.7,
        _ => 1.0,
      };

  static Resolution resolutionForBitrate(double mbps, VideoCodec? codec) {
    final value = mbps * codecEfficiency(codec);
    if (value >= 50) return Resolution.uhd2160;
    if (value >= 11) return Resolution.fhd1080;
    if (value >= 3) return Resolution.hd720;
    return Resolution.sd480;
  }

  Resolution _clamp(Resolution estimate, Source? source) => switch (source) {
        Source.bdRemux || Source.bluRay => estimate.raw >= 1080 ? estimate : Resolution.fhd1080,
        Source.dvdRip || Source.dvd || Source.vhsRip || Source.satRip || Source.tvRip => Resolution.sd480,
        Source.cam || Source.telesync => estimate.raw <= 720 ? estimate : Resolution.hd720,
        _ => estimate,
      };

  int _episodesInRelease(List<int> seasons, (int, int)? episodes, ParseHints hints) {
    if (hints.episodeCount != null) return math.max(1, hints.episodeCount!);
    if (episodes != null) return math.max(1, episodes.$2 - episodes.$1 + 1);
    if (seasons.isNotEmpty) return seasons.length * 10;
    return 1;
  }

  (List<int>, (int, int)?) _parseSeries(String title) {
    var seasons = <int>[];
    for (final pattern in [Patterns.seasonLatin, Patterns.seasonWord, Patterns.seasonBefore, null, Patterns.seasonAfter]) {
      if (pattern == null) {
        seasons = _seasonList(title);
        if (seasons.isNotEmpty) break;
        continue;
      }
      for (final groups in Patterns.captures(pattern, title)) {
        final from = groups.firstOrNull;
        if (from == null) continue;
        final to = groups.length > 1 ? (groups[1] ?? from) : from;
        if (from < 1 || to < from || to > 60) continue;
        for (var s = from; s <= to; s++) {
          seasons.add(s);
        }
      }
      if (seasons.isNotEmpty) break;
    }
    (int, int)? episodes;
    outer:
    for (final pattern in [Patterns.episodeLatin, Patterns.episodeOutOf, Patterns.episodeAfter, Patterns.episodeRangeBefore]) {
      for (final groups in Patterns.captures(pattern, title)) {
        final from = groups.firstOrNull;
        if (from == null) continue;
        final to = groups.length > 1 ? (groups[1] ?? from) : from;
        if (from < 1 || to < from || to > 999) continue;
        episodes = (from, to);
        break outer;
      }
    }
    if (seasons.isEmpty || episodes == null) {
      final cross = Patterns.captures(Patterns.seasonCross, title).firstOrNull;
      if (cross != null && cross[0] != null && cross[1] != null) {
        final season = cross[0]!, from = cross[1]!;
        if (season >= 1 && season <= 60 && from >= 1) {
          final to = cross.length > 2 ? (cross[2] ?? from) : from;
          if (seasons.isEmpty) seasons = [season];
          if (episodes == null && to >= from && seasons.length == 1 && seasons.first == season) episodes = (from, to);
        }
      }
    }
    return (seasons.toSet().toList()..sort(), episodes);
  }

  List<int> _seasonList(String title) {
    final match = Patterns.seasonList.firstMatch(title);
    final body = match?.group(1);
    if (body == null) return [];
    final result = <int>[];
    for (final part in body.split(',')) {
      final bounds = part
          .split(RegExp('[-–—]'))
          .where((p) => p.isNotEmpty)
          .map((p) => int.tryParse(_trimSpaces(p)))
          .whereType<int>()
          .toList();
      if (bounds.isEmpty || bounds.first < 1 || bounds.first > 60) continue;
      final from = bounds.first;
      final to = bounds.length > 1 ? bounds[1] : from;
      if (to < from || to > 60) continue;
      for (var s = from; s <= to; s++) {
        result.add(s);
      }
    }
    return result;
  }

  List<int> _parseYears(String title) {
    final seen = <int>{};
    final years = Patterns.captures(Patterns.year, title).map((g) => g.firstOrNull).whereType<int>().where(seen.add).toList()
      ..sort();
    return years;
  }

  Language _parseLanguage(Tracker tracker, List<VoiceTrack> voices) {
    final audible = voices.where((v) => v.kind != VoiceKind.subtitles).toList();
    if (audible.any((v) => v.language == Language.ru)) return Language.ru;
    if (audible.any((v) => v.language == Language.uk)) return Language.uk;
    if (tracker.dialect == TitleDialect.ukrainian) return Language.uk;
    if (audible.isNotEmpty && audible.every((v) => v.kind == VoiceKind.original)) return Language.en;
    return Language.ru;
  }
}
