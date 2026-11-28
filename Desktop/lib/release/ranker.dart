// A port of GrainRelease's Ranker, WatchOptions and GrainIndexers'
// Deduplicator: what Grain picks by itself and how the choice sheet groups
// releases by voice and quality.

import 'dart:math' as math;

import '../core/l10n.dart';
import 'core.dart';

class Ranker {
  const Ranker();

  List<TorrentCandidate> rank(List<TorrentCandidate> candidates, [RankingPreferences p = RankingPreferences.standard]) {
    final scored = candidates.where((c) => p.allowScreeners || !c.parsed.isScreener).map((c) => (c, score(c, p))).toList();
    return stableSorted(scored, (a, b) => b.$2.compareTo(a.$2)).map((s) => s.$1).toList();
  }

  double score(TorrentCandidate c, [RankingPreferences p = RankingPreferences.standard, DateTime? now]) {
    final r = c.parsed;
    var total = 0.0;
    total += _voice(r, p) * 3.0;
    total += _resolution(r, p) * 2.5;
    total += (r.source?.tier ?? 50) / 100 * 2.0;
    total += _health(c) * 2.6;
    total += _size(c, p) * 1.2;
    final overshoot = _oversize(c, p);
    if (overshoot != null) total += -overshoot * 4.0;
    total += _studio(r, p) * 1.0;
    total += _freshness(c, now ?? DateTime.now()) * 0.5;
    total += c.tracker.trust * 0.3;
    final scarcity = _scarcity(c);
    if (scarcity != null) total += -scarcity * 1.5;
    if (c.health == Health.unknown) total += -0.3 * 1.5;
    final risk = _displayRisk(r, p);
    if (risk != null) total += -risk * 3.0;
    if (r.isScreener) total += -1 * 5.0;
    if (r.language != p.language && r.language != Language.ru) total += -1 * 1.0;
    if (r.flags.contains(ReleaseFlag.collection)) total += -1 * 0.5;
    return total;
  }

  double _voice(ParsedRelease r, RankingPreferences p) {
    final keys = r.voiceKeys;
    if (p.voiceOrder.isEmpty) return 0.3;
    if (keys.any((k) => k.group == VoiceGroup.unknown)) return 0.25;
    final count = math.max(1, p.voiceOrder.length);
    for (var i = 0; i < p.voiceOrder.length; i++) {
      if (keys.any((k) => k.matches(p.voiceOrder[i], p.language))) return 1 - i / count;
    }
    for (var i = 0; i < p.voiceOrder.length; i++) {
      if (keys.any((k) => k.group == p.voiceOrder[i])) return (1 - i / count) * 0.5;
    }
    return 0;
  }

  double? _displayRisk(ParsedRelease r, RankingPreferences p) => switch (r.dynamicRange) {
        DynamicRange.dolbyVision => 1,
        DynamicRange.hdr10 || DynamicRange.hdr10plus || DynamicRange.hlg => p.avoidsHDR ? 0.35 : null,
        _ => null,
      };

  double _resolution(ParsedRelease r, RankingPreferences p) {
    final resolution = r.resolution;
    if (resolution == null) return 0.4;
    double value;
    final wanted = p.preferredResolution ?? (p.compactScreen ? Resolution.fhd1080 : null);
    if (wanted != null) {
      final a = resolution.index, b = wanted.index;
      value = a >= b ? 1 - (a - b) * 0.15 : 1 - (b - a) * 0.35;
    } else {
      value = switch (resolution) {
        Resolution.uhd2160 => 1.0,
        Resolution.fhd1080 => 0.85,
        Resolution.hd720 => 0.5,
        Resolution.sd480 => 0.15,
      };
    }
    value = value.clamp(0, 1).toDouble();
    return r.resolutionConfidence == Confidence.inferred ? 0.5 + (value - 0.5) * 0.6 : value;
  }

  double _health(TorrentCandidate c) {
    if (c.health == Health.unknown) return 0.3;
    final peers = c.effectivePeers;
    final enough = enoughPeers(c);
    final toEnough = math.min(1.0, math.log(1 + peers) / math.log(1 + enough));
    final surplus = (math.log(1 + peers) / math.ln10 / (math.log(500) / math.ln10)).clamp(0.0, 1.0);
    return toEnough * 0.85 + surplus * 0.15;
  }

  static double enoughPeers(TorrentCandidate c) => (c.watchedBytes / 1e9 * 3).clamp(6.0, 40.0);

  double? _scarcity(TorrentCandidate c) {
    if (c.health == Health.unknown || c.seeders >= 60) return null;
    final gigabytes = math.max(1.0, c.watchedBytes / 1e9);
    final perGigabyte = c.effectivePeers / gigabytes;
    if (perGigabyte >= 4) return null;
    return math.min(1, 1 - perGigabyte / 4);
  }

  double _size(TorrentCandidate c, RankingPreferences p) {
    final budget = p.maxSizeBytes;
    if (budget == null || budget <= 0) return 0.7;
    final ratio = c.watchedBytes / budget;
    return ratio <= 1 ? 1 : math.max(0, 1 - (ratio - 1) * 1.5);
  }

  double? _oversize(TorrentCandidate c, RankingPreferences p) {
    final budget = p.maxSizeBytes;
    if (budget == null || budget <= 0) return null;
    final ratio = c.watchedBytes / budget;
    if (ratio <= 1) return null;
    return math.min(1, ratio - 1);
  }

  double _studio(ParsedRelease r, RankingPreferences p) {
    if (p.favoriteStudios.isEmpty) return 0;
    final studios = r.voices.map((v) => v.studio).whereType<String>().toSet();
    return studios.intersection(p.favoriteStudios).isEmpty ? 0 : 1;
  }

  double _freshness(TorrentCandidate c, DateTime now) {
    final published = c.publishedAt;
    if (published == null) return 0.5;
    final years = now.difference(published).inMilliseconds / 1000 / (365 * 24 * 3600);
    return (1 - years / 3).clamp(0.0, 1.0);
  }
}

// MARK: - Watch options

/// One line in the voice list: a studio ("LostFilm") or a kind of
/// translation ("Официальный дубляж").
class VoiceIdentity {
  final String key;
  final String label;
  final VoiceGroup group;
  final Language language;

  const VoiceIdentity._(this.key, this.label, this.group, this.language);

  factory VoiceIdentity.of(VoiceTrack track) {
    final language = track.kind == VoiceKind.original ? Language.en : track.language;
    final suffix = language == Language.uk ? ' (укр.)' : '';
    final name = _displayName(track.studio, track.author);
    if (name != null) {
      return VoiceIdentity._(
        'studio:${name.toLowerCase()}${language == Language.uk ? ':uk' : ''}',
        name + suffix,
        track.kind.group,
        language,
      );
    }
    return VoiceIdentity._('type:${_genericKind(track.kind)}:${language.name}', _genericLabel(track.kind) + suffix, track.kind.group, language);
  }

  static const unknown = VoiceIdentity._('type:unknown', 'Озвучка не указана', VoiceGroup.unknown, Language.ru);
  static const russianOriginal = VoiceIdentity._('type:native:ru', 'Русский оригинал', VoiceGroup.original, Language.ru);

  bool get isNamed => key.startsWith('studio:');

  /// The label in the interface language.
  String get displayLabel {
    if (label.endsWith(' (укр.)')) return tr(label.substring(0, label.length - 7)) + tr(' (укр.)');
    return tr(label);
  }

  static String? labelForKey(String key) {
    final parts = key.split(':');
    if (parts.length < 2) return null;
    final suffix = parts.last == 'uk' ? ' (укр.)' : '';
    if (parts[0] == 'studio') {
      const known = {
        'lostfilm': 'LostFilm', 'hdrezka': 'HDrezka', 'newstudio': 'NewStudio', 'coldfilm': 'ColdFilm',
        'jaskier': 'Jaskier', 'amedia': 'Amedia', 'kerob': 'Kerob', 'foxcrime': 'FOX Crime',
      };
      final raw = parts[1];
      return (known[raw] ?? (raw.isEmpty ? raw : raw[0].toUpperCase() + raw.substring(1))) + suffix;
    }
    final name = switch (parts[1]) {
      'dubbing' => 'Официальный дубляж',
      'multi' => 'Закадровый многоголосый',
      'two' => 'Закадровый двухголосый',
      'single' => 'Закадровый одноголосый',
      'author' => 'Авторский перевод',
      'amateur' => 'Любительский перевод',
      'original' => 'Оригинал',
      'subtitles' => 'Субтитры',
      'native' => 'Русский оригинал',
      _ => null,
    };
    return name == null ? null : name + suffix;
  }

  /// More than half of the letters are Cyrillic.
  static bool isRussianTitle(String title) {
    final letters = title.runes.where((r) {
      final ch = String.fromCharCode(r);
      return ch.toLowerCase() != ch.toUpperCase();
    }).toList();
    if (letters.isEmpty) return false;
    final cyrillic = letters.where((r) => r >= 0x0400 && r <= 0x04FF).length;
    return cyrillic / letters.length > 0.5;
  }

  static String? _displayName(String? studio, String? author) {
    final raw = studio ?? author;
    if (raw == null) return null;
    return switch (raw.toLowerCase()) {
      'пучков' || 'дмитрий пучков' || 'гоблин' => 'Гоблин',
      'hdrezka' || 'hdrezka studio' || 'резка' => 'HDrezka',
      'foxcrime' => 'FOX Crime',
      _ => raw,
    };
  }

  static String _genericKind(VoiceKind kind) => switch (kind) {
        VoiceKind.dubbing => 'dubbing',
        VoiceKind.multiVoice => 'multi',
        VoiceKind.twoVoice => 'two',
        VoiceKind.singleVoice => 'single',
        VoiceKind.author => 'author',
        VoiceKind.amateurMulti || VoiceKind.amateurTwo || VoiceKind.amateurSingle => 'amateur',
        VoiceKind.original => 'original',
        VoiceKind.subtitles => 'subtitles',
      };

  static String _genericLabel(VoiceKind kind) => switch (kind) {
        VoiceKind.dubbing => 'Официальный дубляж',
        VoiceKind.multiVoice => 'Закадровый многоголосый',
        VoiceKind.twoVoice => 'Закадровый двухголосый',
        VoiceKind.singleVoice => 'Закадровый одноголосый',
        VoiceKind.author => 'Авторский перевод',
        VoiceKind.amateurMulti || VoiceKind.amateurTwo || VoiceKind.amateurSingle => 'Любительский перевод',
        VoiceKind.original => 'Оригинал',
        VoiceKind.subtitles => 'Субтитры',
      };

  @override
  bool operator ==(Object other) => other is VoiceIdentity && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

enum QualityTier {
  unknown,
  sd,
  hd,
  fullHD,
  uhd;

  static QualityTier of(Resolution? resolution) => switch (resolution) {
        Resolution.uhd2160 => uhd,
        Resolution.fhd1080 => fullHD,
        Resolution.hd720 => hd,
        Resolution.sd480 => sd,
        null => unknown,
      };

  static QualityTier? fromRaw(Object? raw) => raw is int && raw >= 0 && raw < values.length ? values[raw] : null;

  String get label => switch (this) {
        uhd => '4K',
        fullHD => 'Full HD',
        hd => 'HD',
        sd => 'SD',
        unknown => tr('Не указано'),
      };
}

class QualityOption {
  final QualityTier tier;
  final TorrentCandidate best;
  final List<TorrentCandidate> alternatives;
  final bool isPinned;

  const QualityOption(this.tier, this.best, this.alternatives, {this.isPinned = false});

  List<TorrentCandidate> get all => [best, ...alternatives];
  int get peakSeeders => all.map((c) => c.seeders).fold(0, math.max);

  Health get health {
    for (final level in const [Health.strong, Health.ok, Health.weak, Health.unknown]) {
      if (all.any((c) => c.health == level)) return level;
    }
    return Health.unknown;
  }

  QualityOption startingWith(TorrentCandidate candidate) => QualityOption(
        tier,
        candidate,
        all.where((c) => c.infoHash != candidate.infoHash).toList(),
        isPinned: isPinned && candidate.infoHash == best.infoHash,
      );
}

class VoiceOption {
  final VoiceIdentity identity;
  final List<QualityOption> tiers;
  final QualityTier recommendedTier;
  final int releaseCount;

  const VoiceOption(this.identity, this.tiers, this.recommendedTier, this.releaseCount);

  QualityTier? get bestTier => tiers.firstOrNull?.tier;
  int get peakSeeders => tiers.map((t) => t.peakSeeders).fold(0, math.max);

  QualityOption? tier(QualityTier tier) => tiers.where((t) => t.tier == tier).firstOrNull;

  /// The chosen quality has almost no seeders, another one is alive.
  QualityOption? livelierTier(QualityOption than) {
    if (than.health != Health.weak && than.health != Health.unknown) return null;
    final alive = tiers.where((t) => t.tier != than.tier && (t.health == Health.ok || t.health == Health.strong)).toList();
    if (alive.isEmpty) return null;
    return alive.reduce((a, b) => b.peakSeeders > a.peakSeeders ? b : a);
  }
}

class WatchOptions {
  final List<VoiceOption> voices;
  const WatchOptions(this.voices);

  (VoiceOption, QualityOption)? get recommended {
    final voice = voices.firstOrNull;
    if (voice == null) return null;
    final tier = voice.tier(voice.recommendedTier) ?? voice.tiers.firstOrNull;
    return tier == null ? null : (voice, tier);
  }

  VoiceOption? voice(String key) => voices.where((v) => v.identity.key == key).firstOrNull;
  bool get isEmpty => voices.isEmpty;
}

class WatchOptionsBuilder {
  final Ranker ranker;
  const WatchOptionsBuilder([this.ranker = const Ranker()]);

  WatchOptions build(
    List<TorrentCandidate> candidates, {
    RankingPreferences preferences = RankingPreferences.standard,
    String? remembered,
    Map<String, int> learned = const {},
    int? season,
    int? episode,
    TorrentCandidate? pinned,
    bool nativeRussian = false,
  }) {
    var pool = _filter(candidates, preferences, season);
    if (season != null && episode != null) pool = pool.where((c) => covers(c, season, episode)).toList();
    if (pinned != null &&
        !pool.any((c) => c.infoHash == pinned.infoHash) &&
        (season == null || pinned.parsed.seasons.contains(season)) &&
        (season == null || episode == null || covers(pinned, season, episode))) {
      pool.add(pinned);
    }
    final byVoice = <VoiceIdentity, List<TorrentCandidate>>{};
    for (final candidate in pool) {
      for (final identity in _identities(candidate, nativeRussian)) {
        byVoice.putIfAbsent(identity, () => []).add(candidate);
      }
    }
    final built = byVoice.entries.map((e) => _makeVoice(e.key, e.value, preferences, pinned?.infoHash)).toList();
    final taste = {
      for (final e in learned.entries)
        if (isTaste(e.key)) e.key: e.value,
    };
    final context = _OrderContext(
      remembered,
      taste,
      preferences,
      nativeRussian,
      built.any((v) => isProfessional(v.identity, preferences.language) && isAlive(v)),
    );
    final orders = {for (final v in built) v.identity.key: _order(v, context)};
    final voices = stableSorted(built, (a, b) {
      final x = orders[a.identity.key]!, y = orders[b.identity.key]!;
      for (var i = 0; i < x.length; i++) {
        if (x[i] != y[i]) return x[i].compareTo(y[i]);
      }
      return a.identity.label.compareTo(b.identity.label);
    });
    return WatchOptions(voices);
  }

  List<TorrentCandidate> _filter(List<TorrentCandidate> candidates, RankingPreferences p, int? season) {
    final visible = candidates.where((c) => p.allowScreeners || !c.parsed.isScreener).toList();
    if (season == null) return visible;
    final withSeason = visible.where((c) => c.parsed.seasons.contains(season)).toList();
    return withSeason.isEmpty ? visible.where((c) => c.parsed.seasons.isEmpty).toList() : withSeason;
  }

  Set<VoiceIdentity> _identities(TorrentCandidate candidate, bool nativeRussian) {
    final audible = candidate.parsed.voices.where((v) => v.kind != VoiceKind.subtitles).toList();
    if (audible.isEmpty) {
      const original = VoiceTrack(VoiceKind.original, language: Language.en);
      if (candidate.parsed.voices.isNotEmpty) return {VoiceIdentity.of(original)};
      if (nativeRussian) return {VoiceIdentity.russianOriginal};
      return isInternational(candidate) ? {VoiceIdentity.of(original)} : {VoiceIdentity.unknown};
    }
    return audible.map(VoiceIdentity.of).toSet();
  }

  static bool isInternational(TorrentCandidate c) {
    if (c.tracker.dialect != TitleDialect.latinCodes || c.tracker.trust > 0.6) return false;
    return !c.title.runes.any((r) => r >= 0x0400 && r <= 0x04FF);
  }

  VoiceOption _makeVoice(VoiceIdentity identity, List<TorrentCandidate> items, RankingPreferences p, InfoHash? pinned) {
    final ranked = ranker.rank(items, p);
    final byTier = <QualityTier, List<TorrentCandidate>>{};
    for (final c in ranked) {
      byTier.putIfAbsent(QualityTier.of(c.parsed.resolution), () => []).add(c);
    }
    final tiers = byTier.entries.map((e) {
      final list = e.value;
      final index = pinned == null ? -1 : list.indexWhere((c) => c.infoHash == pinned);
      if (index >= 0) {
        final rest = [...list];
        final chosen = rest.removeAt(index);
        return QualityOption(e.key, chosen, rest, isPinned: true);
      }
      return QualityOption(e.key, list.first, list.skip(1).toList());
    }).toList()
      ..sort((a, b) => b.tier.index.compareTo(a.tier.index));
    final recommended = tiers.where((t) => t.isPinned).firstOrNull?.tier ??
        (ranked.isEmpty ? QualityTier.unknown : QualityTier.of(ranked.first.parsed.resolution));
    return VoiceOption(identity, tiers, recommended, items.length);
  }

  /// A season pack holds every episode; a release with an episode range in
  /// its name holds only those.
  static bool covers(TorrentCandidate c, int season, int episode) {
    final seasons = c.parsed.seasons;
    final range = c.parsed.episodes;
    if (!(seasons.length == 1 && seasons.first == season) || range == null) return true;
    return episode >= range.$1 && episode <= range.$2;
  }

  static bool isTaste(String key) => !(key.startsWith('type:unknown') || key.startsWith('type:native:'));

  static bool isProfessional(VoiceIdentity identity, [Language language = Language.ru]) {
    if (language == Language.en) return identity.group == VoiceGroup.original;
    return switch (identity.group) {
      VoiceGroup.unknown || VoiceGroup.original || VoiceGroup.subtitles => false,
      _ => !identity.key.startsWith('type:amateur'),
    };
  }

  static bool isAlive(VoiceOption voice) => voice.tiers.any((t) => t.health == Health.ok || t.health == Health.strong);

  List<int> _order(VoiceOption voice, _OrderContext c) {
    final identity = voice.identity;
    final isRemembered = identity.key == c.remembered && identity != VoiceIdentity.unknown ? 0 : 1;
    final raw = c.learned[identity.key] ?? 0;
    final taste = raw >= 2 ? raw : 0;
    final int band;
    if (c.nativeRussian && identity == VoiceIdentity.russianOriginal) {
      band = -1;
    } else if (identity.group == VoiceGroup.unknown) {
      band = 3;
    } else if (taste > 0) {
      band = 0;
    } else if (c.preferences.language == Language.en) {
      band = identity.group == VoiceGroup.original ? 0 : 2;
    } else if (identity.group == VoiceGroup.original ||
        identity.group == VoiceGroup.subtitles ||
        identity.language != c.preferences.language) {
      band = 2;
    } else if (identity.key.startsWith('type:amateur')) {
      band = 1;
    } else {
      band = 0;
    }
    final classIndex = c.preferences.voiceOrder.indexOf(identity.group);
    final classRank = classIndex < 0 ? c.preferences.voiceOrder.length : classIndex;
    final dead = c.anyHealthy && !isAlive(voice) ? 1 : 0;
    return [isRemembered, dead, band, -taste, -voice.releaseCount, classRank, -voice.peakSeeders];
  }
}

class _OrderContext {
  final String? remembered;
  final Map<String, int> learned;
  final RankingPreferences preferences;
  final bool nativeRussian;
  final bool anyHealthy;
  const _OrderContext(this.remembered, this.learned, this.preferences, this.nativeRussian, this.anyHealthy);
}

// MARK: - Deduplication

/// The same release from several sources becomes one, with the best
/// description and the most seeders.
class Deduplicator {
  final bool mergesLookalikes;
  const Deduplicator({this.mergesLookalikes = true});

  List<TorrentCandidate> call(List<TorrentCandidate> candidates) {
    final exact = _mergeBy(candidates, (c) => c.infoHash.value, (_, _) => true);
    if (!mergesLookalikes) return exact;
    return _mergeBy(exact, _lookalikeKey, (key, group) => group.length > 1 && _isSpecific(group.first));
  }

  List<TorrentCandidate> _mergeBy(
    List<TorrentCandidate> candidates,
    String Function(TorrentCandidate) keyOf,
    bool Function(String, List<TorrentCandidate>) shouldMerge,
  ) {
    final order = <String>[];
    final groups = <String, List<TorrentCandidate>>{};
    for (final c in candidates) {
      final key = keyOf(c);
      if (!groups.containsKey(key)) order.add(key);
      groups.putIfAbsent(key, () => []).add(c);
    }
    return [
      for (final key in order) shouldMerge(key, groups[key]!) ? _merge(groups[key]!) : groups[key]!.first,
    ];
  }

  TorrentCandidate _merge(List<TorrentCandidate> group) {
    var best = group.first;
    for (final c in group.skip(1)) {
      if (_informativeness(c) > _informativeness(best)) best = c;
    }
    final merged = best.copy()
      ..seeders = group.map((c) => c.seeders).fold(0, math.max)
      ..leechers = group.map((c) => c.leechers).fold(0, math.max);
    final dates = group.map((c) => c.publishedAt).whereType<DateTime>().toList()..sort();
    merged.publishedAt = dates.firstOrNull;
    final mirrors = group.map((c) => c.tracker).toSet()..remove(best.tracker);
    merged.mirrors = mirrors.toList()..sort((a, b) => a.raw.compareTo(b.raw));
    return merged;
  }

  double _informativeness(TorrentCandidate c) {
    var score = c.tracker.trust;
    if (c.parsed.resolutionConfidence == Confidence.explicit) score += 1;
    if (c.parsed.source != null) score += 0.5;
    if (c.parsed.videoCodec != null) score += 0.3;
    return score + c.parsed.voices.length * 0.4;
  }

  static String _lookalikeKey(TorrentCandidate c) {
    final groups = c.parsed.voiceGroups.map((g) => g.name).toList()..sort();
    return '${c.sizeBytes ~/ 1000000}|${c.parsed.resolution?.raw}|${c.parsed.source?.name}|${groups.join(',')}';
  }

  static bool _isSpecific(TorrentCandidate c) => c.parsed.resolution != null && c.parsed.source != null && c.sizeBytes ~/ 1000000 > 0;
}
