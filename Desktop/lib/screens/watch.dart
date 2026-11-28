import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../core/l10n.dart';
import '../data/models.dart';
import '../data/tmdb.dart';
import '../engine/engine.dart';
import '../engine/torrserver.dart';
import '../library/library.dart';
import '../release/core.dart';
import '../release/episodes.dart';
import '../release/ranker.dart';
import '../sources/sources.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'player.dart';
import 'settings.dart';

// Watching, like Grain for iPhone and Mac: Watch searches the sources and
// either starts the remembered choice at once or opens the sheet with the
// best voice and quality; the sheet expands into every voice, quality and
// release. Preparation tries the chosen release, then the others of the
// same quality, then the same voice in other qualities.

/// Which episode to play; null for a movie.
class EpisodeTarget {
  final int season;
  final int episode;
  const EpisodeTarget(this.season, this.episode);

  String get label => fmt(tr('Сезон %d · Серия %d'), [season, episode]);
}

/// What Watch plays now: the unfinished episode, or the one after the last
/// finished; the first episode of season 1 before any history.
EpisodeTarget? nextTarget(TitleDetails details) {
  if (details.summary.kind != MediaKind.tv) return null;
  final seasons = details.seasons.where((s) => s.number > 0 && s.episodeCount > 0).toList();
  if (seasons.isEmpty) return details.seasons.isEmpty ? null : EpisodeTarget(details.seasons.first.number, 1);
  final latest = Library.instance.latest(titleKeyOf(details.summary));
  if (latest == null || !latest.isSeries) return EpisodeTarget(seasons.first.number, 1);
  if (!latest.isFinished) return EpisodeTarget(latest.season!, latest.episode!);
  final count = seasons.where((s) => s.number == latest.season).firstOrNull?.episodeCount;
  final next = nextEpisodeAfter(latest.season!, latest.episode! + 1, episodesInSeason: count, lastSeason: seasons.last.number);
  return next == null ? EpisodeTarget(seasons.first.number, 1) : EpisodeTarget(next.$1, next.$2);
}

IndexerQuery queryFor(TitleDetails details, {EpisodeTarget? target}) {
  final summary = details.summary;
  final season = target == null ? null : details.seasons.where((s) => s.number == target.season).firstOrNull;
  return IndexerQuery(
    imdbId: details.imdbId,
    tmdbId: summary.id,
    title: summary.title,
    originalTitle: summary.originalTitle,
    year: summary.year,
    season: target?.season,
    isSeries: summary.kind == MediaKind.tv,
    runtimeMinutes: details.runtime,
    episodesInSeason: season?.episodeCount,
  );
}

/// A computer: big screen, no cellular, the size limit from Settings.
RankingPreferences desktopPreferences() {
  final gb = AppSettings.instance.maxSizeGb;
  return RankingPreferences(
    language: L10n.isRu ? Language.ru : Language.en,
    maxSizeBytes: gb <= 0 ? null : gb * 1000000000,
    allowScreeners: AppSettings.instance.allowScreeners,
  );
}

class NoSourcesException implements Exception {
  const NoSourcesException();
}

/// Searches the user's sources and groups what is found.
Future<WatchOptions> findOptions(TitleDetails details, EpisodeTarget? target) async {
  await SourceStore.instance.load();
  final outcome = await SourceStore.instance.search(queryFor(details, target: target));
  if (outcome.noSources) throw const NoSourcesException();
  final key = titleKeyOf(details.summary);
  final memory = Library.instance.memory;
  final options = const WatchOptionsBuilder().build(
    outcome.candidates,
    preferences: desktopPreferences(),
    remembered: memory.choice(key)?.voiceKey,
    learned: memory.learned,
    season: target?.season,
    episode: target?.episode,
    pinned: memory.pinnedSource(key),
    nativeRussian: VoiceIdentity.isRussianTitle(details.summary.originalTitle),
  );
  if (options.isEmpty && outcome.errors.isNotEmpty) throw IndexerException(outcome.errors.first);
  return options;
}

final _optionsCache = <String, (DateTime, Future<WatchOptions>)>{};

/// The search, started early: when the title opens, not when Watch is
/// pressed. Reused for five minutes.
Future<WatchOptions> cachedOptions(TitleDetails details, EpisodeTarget? target) {
  final key = '${titleKeyOf(details.summary)}:${target?.season}:${target?.episode}';
  final hit = _optionsCache[key];
  if (hit != null && DateTime.now().difference(hit.$1) < const Duration(minutes: 5)) return hit.$2;
  final future = findOptions(details, target);
  _optionsCache[key] = (DateTime.now(), future);
  future.catchError((Object _) {
    _optionsCache.remove(key);
    return const WatchOptions([]);
  });
  return future;
}

/// Starts the search for what Watch will play, if sources are set.
Future<void> prefetchOptions(TitleDetails details) async {
  await SourceStore.instance.load();
  if (SourceStore.instance.enabled.isEmpty) return;
  unawaited(cachedOptions(details, nextTarget(details)).then((_) {}, onError: (_) {}));
}

/// Best releases of the same voice in other qualities: lower first — they
/// are lighter and faster — then higher.
List<TorrentCandidate> reservesFor(VoiceOption voice, QualityOption tier) {
  final index = voice.tiers.indexWhere((t) => t.tier == tier.tier);
  if (index < 0) return [];
  final lower = voice.tiers.skip(index + 1).map((t) => t.best);
  final higher = voice.tiers.take(index).toList().reversed.map((t) => t.best);
  return [...lower, ...higher].take(3).toList();
}

/// Watch on a title. [onState] reports searching and errors to the button.
Future<void> watchTitle(
  BuildContext context,
  TitleDetails details, {
  EpisodeTarget? target,
  bool forceSheet = false,
  Color? tint,
  void Function(String? searching, String? error)? onState,
}) async {
  onState?.call(tr('Ищем раздачи…'), null);
  final slow = Timer(const Duration(seconds: 8), () => onState?.call(tr('Источник отвечает долго…'), null));
  final WatchOptions options;
  try {
    options = await cachedOptions(details, target);
  } on NoSourcesException {
    slow.cancel();
    onState?.call(null, null);
    if (context.mounted) showPanel(context, (_) => const SourcesPanel());
    return;
  } catch (e) {
    slow.cancel();
    onState?.call(null, e is IndexerException ? e.message : tr('Источник не отвечает'));
    return;
  }
  slow.cancel();
  if (options.isEmpty) {
    onState?.call(
      null,
      target == null ? tr('Раздач не нашлось. Возможно, фильм ещё не вышел в хорошем качестве.') : tr('Раздач с этой серией не нашлось.'),
    );
    return;
  }
  onState?.call(null, null);
  if (!context.mounted) return;
  final key = titleKeyOf(details.summary);
  final remembered = Library.instance.memory.choice(key);
  // The choice was made before and that voice is here — start at once.
  if (!forceSheet && remembered != null && remembered.voiceKey != VoiceIdentity.unknown.key) {
    final voice = options.voice(remembered.voiceKey);
    final tier = voice == null ? null : (voice.tier(remembered.tier) ?? voice.tier(voice.recommendedTier));
    if (voice != null && tier != null) {
      startSession(context, details, voice, tier, target: target);
      return;
    }
  }
  String? notice;
  if (!forceSheet && remembered != null && options.voice(remembered.voiceKey) == null) {
    final label = VoiceIdentity.labelForKey(remembered.voiceKey);
    notice = fmt(tr('«%s» здесь не нашлось — выберите другой.'), [label == null ? tr('Прежний перевод') : tr(label)]);
  }
  await showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: tr('Закрыть'),
    barrierColor: const Color(0x8C000000),
    transitionDuration: GMotion.base,
    pageBuilder: (dialogContext, _, _) => Center(
      child: WatchSheet(
        details: details,
        options: options,
        target: target,
        expanded: forceSheet,
        notice: notice,
        tint: tint,
        initial: remembered,
        onStart: (voice, tier, {deliberate = false}) {
          Navigator.of(dialogContext).pop();
          startSession(context, details, voice, tier, target: target, deliberate: deliberate);
        },
      ),
    ),
    transitionBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(parent: animation, curve: GMotion.emphasized);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(curved), child: child),
      );
    },
  );
}

/// Remembers the choice and opens preparation.
void startSession(
  BuildContext context,
  TitleDetails details,
  VoiceOption voice,
  QualityOption tier, {
  EpisodeTarget? target,
  bool deliberate = false,
}) {
  Library.instance.recordChoice(titleKeyOf(details.summary), voice.identity.key, tier.tier, deliberate: deliberate);
  _openPreparation(
    context,
    WatchSession(
      details,
      target: target,
      candidate: tier.best,
      alternates: tier.alternatives,
      reserves: reservesFor(voice, tier),
      voice: voice.identity.label,
      quality: tier.tier,
    ),
  );
}

/// Resumes from history with the release watched last time; if it is gone,
/// searches again.
void resumeWatching(BuildContext context, TitleDetails details, {EpisodeTarget? target}) {
  final latest = Library.instance.latest(titleKeyOf(details.summary));
  final candidate = latest?.candidate;
  if (candidate == null || (target != null && !WatchOptionsBuilder.covers(candidate, target.season, target.episode))) {
    watchTitle(context, details, target: target);
    return;
  }
  _openPreparation(context, WatchSession(details, target: target, candidate: candidate, voice: latest?.voice, searchIfDead: true));
}

void _openPreparation(BuildContext context, WatchSession session) {
  Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
    opaque: false,
    transitionDuration: GMotion.gentle,
    reverseTransitionDuration: GMotion.base,
    pageBuilder: (_, _, _) => PreparingScreen(session: session),
    transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
  ));
}

// MARK: - Health

int healthLevel(int seeders, Health health) {
  if (health == Health.unknown) return 0;
  if (seeders < 5) return 1;
  if (seeders < 20) return 2;
  if (seeders < 80) return 3;
  return 4;
}

String healthLabel(int seeders, Health health) => switch (healthLevel(seeders, health)) {
      4 => tr('быстрый старт'),
      3 => tr('хорошая скорость'),
      2 => tr('средняя скорость'),
      1 => tr('мало сидов'),
      _ => tr('сиды неизвестны'),
    };

String seedersText(int n) => plural(n, 'сид', 'сида', 'сидов', en: 'seed', enMany: 'seeds');

/// Four bars: green when it starts fast, orange when slow.
class SignalBars extends StatelessWidget {
  final int level;
  final double size;
  final Color? tint;
  const SignalBars({super.key, required this.level, this.size = 14, this.tint});

  @override
  Widget build(BuildContext context) {
    final color = tint ?? (level >= 3 ? GColor.positive : level >= 1 ? GColor.warning : GColor.textTertiary);
    final width = size * 0.2;
    return SizedBox(
      width: width * 4 + size * 0.1 * 3,
      height: size,
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < 4; i++) ...[
          if (i > 0) SizedBox(width: size * 0.1),
          Container(
            width: width,
            height: size * (0.35 + i * 0.217),
            decoration: BoxDecoration(
              color: i < level ? color : color.withValues(alpha: 0.28),
              borderRadius: BorderRadius.circular(width / 2),
            ),
          ),
        ],
      ]),
    );
  }
}

/// "≈1,4 ГБ" for one episode of a season pack.
String episodeSize(TorrentCandidate c, bool isEpisode) {
  if (!isEpisode) return c.sizeLabel;
  final count = c.parsed.episodes != null ? c.parsed.episodeCount : c.parsed.seasons.length * 10;
  if (count <= 1) return c.sizeLabel;
  return '≈${sizeText(c.sizeBytes ~/ count)}';
}

// MARK: - Sheet

typedef StartChoice = void Function(VoiceOption voice, QualityOption tier, {bool deliberate});

class WatchSheet extends StatefulWidget {
  final TitleDetails details;
  final WatchOptions options;
  final EpisodeTarget? target;
  final bool expanded;
  final String? notice;
  final Color? tint;
  final Choice? initial;
  final StartChoice onStart;

  const WatchSheet({
    super.key,
    required this.details,
    required this.options,
    required this.onStart,
    this.target,
    this.expanded = false,
    this.notice,
    this.tint,
    this.initial,
  });

  @override
  State<WatchSheet> createState() => _WatchSheetState();
}

class _WatchSheetState extends State<WatchSheet> {
  late bool _expanded = widget.expanded || widget.notice != null;
  late String _voiceKey;
  late QualityTier _tier;
  bool _allVoices = false;
  bool _allReleases = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    // A remembered "Audio not specified" is not a choice: offer a clear one.
    final voice = (initial != null && initial.voiceKey != VoiceIdentity.unknown.key ? widget.options.voice(initial.voiceKey) : null) ??
        widget.options.voices.firstOrNull;
    _voiceKey = voice?.identity.key ?? '';
    _tier = (initial == null ? null : voice?.tier(initial.tier)?.tier) ?? voice?.recommendedTier ?? QualityTier.fullHD;
  }

  VoiceOption? get _voice => widget.options.voice(_voiceKey);

  QualityOption? get _selectedTier {
    final voice = _voice;
    if (voice == null) return null;
    return voice.tier(_tier) ?? voice.tier(voice.recommendedTier) ?? voice.tiers.firstOrNull;
  }

  bool get _isEpisode => widget.target != null;

  void _selectVoice(String key) => setState(() {
        _voiceKey = key;
        _allReleases = false;
        final voice = _voice;
        if (voice != null && voice.tier(_tier) == null) _tier = voice.recommendedTier;
      });

  void _start({bool deliberate = false, QualityOption? tier}) {
    final voice = _voice, chosen = tier ?? _selectedTier;
    if (voice == null || chosen == null) return;
    widget.onStart(voice, chosen, deliberate: deliberate || _expanded);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return Material(
      type: MaterialType.transparency,
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.enter): _start},
        child: Focus(
          autofocus: true,
          child: AnimatedContainer(
            duration: GMotion.base,
            curve: GMotion.emphasized,
            width: math.min(550, size.width - 40),
            constraints: BoxConstraints(maxHeight: math.min(_expanded ? 780 : 470, size.height - 60)),
            decoration: BoxDecoration(
              color: GColor.surface,
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: GColor.hairline),
              boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 60, offset: Offset(0, 24))],
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _frame(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        if (widget.notice != null) ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(GSpace.m),
                            decoration: BoxDecoration(
                              color: GColor.warning.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(GRadius.l),
                            ),
                            child: Row(children: [
                              const Icon(Icons.error_outline_rounded, size: 18, color: GColor.warning),
                              const SizedBox(width: 8),
                              Expanded(child: Text(widget.notice!, style: GText.callout.copyWith(color: GColor.warning))),
                            ]),
                          ),
                          const SizedBox(height: 22),
                        ],
                        AnimatedSize(
                          duration: GMotion.base,
                          curve: GMotion.emphasized,
                          alignment: Alignment.topCenter,
                          child: _expanded ? _expandedBody() : _summary(),
                        ),
                      ]),
                    ),
                  ]),
                ),
              ),
              _dock(),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _frame() {
    final item = widget.details.summary;
    return SizedBox(
      height: 150,
      child: Stack(fit: StackFit.expand, children: [
        RemoteImage(Tmdb.instance.image(item.backdropPath, ImageSize.backdropLarge)),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x40000000), Color(0x0D000000), Color(0xCC121214), GColor.surface],
              stops: [0, 0.35, 0.82, 1],
            ),
          ),
        ),
        Positioned(
          left: 20,
          right: 60,
          bottom: 2,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GText.title.copyWith(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.5)),
            if (widget.target != null) ...[
              const SizedBox(height: 3),
              Text(widget.target!.label, style: GText.callout.copyWith(fontSize: 14, fontWeight: FontWeight.w500)),
            ],
          ]),
        ),
        Positioned(
          top: 14,
          right: 14,
          child: Pressable(
            onTap: () => Navigator.of(context).maybePop(),
            tooltip: tr('Закрыть'),
            pressedScale: 0.9,
            child: Container(
              width: 32,
              height: 32,
              decoration: const BoxDecoration(color: Color(0xCC000000), shape: BoxShape.circle),
              child: const Icon(Icons.close_rounded, size: 18, color: GColor.onImage),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _summary() {
    final voice = _voice, chosen = _selectedTier;
    if (voice == null || chosen == null) return const SizedBox(width: double.infinity);
    final range = chosen.best.parsed.dynamicRange;
    final parts = [
      chosen.tier.label,
      if (range != null && range != DynamicRange.sdr) range.label,
      episodeSize(chosen.best, _isEpisode),
      healthLabel(chosen.peakSeeders, chosen.health),
    ];
    return Pressable(
      onTap: () => setState(() => _expanded = true),
      pressedScale: 0.99,
      child: SizedBox(
        width: double.infinity,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(voice.identity.displayLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GText.title.copyWith(fontSize: 26, fontWeight: FontWeight.w600, letterSpacing: -0.6)),
          const SizedBox(height: 6),
          Row(children: [
            SignalBars(level: healthLevel(chosen.peakSeeders, chosen.health), size: 13),
            const SizedBox(width: 8),
            Flexible(
              child: Text(parts.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GText.callout.copyWith(fontSize: 14, fontWeight: FontWeight.w500, fontFeatures: GText.tabular)),
            ),
          ]),
          const SizedBox(height: 44),
        ]),
      ),
    );
  }

  Widget _heading(String text, {int? total, bool all = false, VoidCallback? onToggle}) => Row(children: [
        Expanded(child: Text(text, style: GText.headline.copyWith(fontSize: 17, letterSpacing: -0.2))),
        if (onToggle != null)
          Pressable(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Text(all ? tr('Свернуть') : fmt(tr('Все %d'), [total ?? 0]),
                  style: GText.button.copyWith(fontSize: 13.5, color: GColor.textSecondary)),
            ),
          ),
      ]);

  Widget _expandedBody() {
    final voices = widget.options.voices;
    final shown = _allVoices ? [...voices] : voices.take(6).toList();
    final voice = _voice;
    if (voice != null && !shown.contains(voice)) shown.add(voice);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _heading(tr('Озвучка'),
          total: voices.length, all: _allVoices, onToggle: voices.length > 6 ? () => setState(() => _allVoices = !_allVoices) : null),
      const SizedBox(height: 10),
      for (var i = 0; i < shown.length; i++) Padding(padding: const EdgeInsets.only(bottom: 2), child: _voiceRow(shown[i], i == 0)),
      const SizedBox(height: 26),
      _heading(tr('Качество')),
      const SizedBox(height: 10),
      _quality(),
      const SizedBox(height: 26),
      _releases(),
    ]);
  }

  Widget _voiceRow(VoiceOption item, bool isBest) {
    final selected = item.identity.key == _voiceKey;
    final best = item.bestTier?.label ?? '';
    final peak = item.peakSeeders;
    final subtitle = peak > 0 ? fmt(tr('до %s · %s'), [best, seedersText(peak)]) : fmt(tr('%s · сиды неизвестны'), [best]);
    final strongest = item.tiers.isEmpty ? null : item.tiers.reduce((a, b) => b.peakSeeders > a.peakSeeders ? b : a);
    return Hover(builder: (context, hovering) {
      return Pressable(
        onTap: () => _selectVoice(item.identity.key),
        pressedScale: 0.98,
        child: AnimatedContainer(
          duration: GMotion.fast,
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: selected ? GColor.raised : (hovering ? GColor.raised.withValues(alpha: 0.5) : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(GRadius.m + 2),
          ),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(
                    child: Text(item.identity.displayLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GText.headline.copyWith(fontSize: 16, fontWeight: selected ? FontWeight.w600 : FontWeight.w500)),
                  ),
                  if (isBest) ...[const SizedBox(width: 8), _Badge(tr('Лучший'))],
                ]),
                const SizedBox(height: 2),
                Text(subtitle, maxLines: 1, style: GText.caption.copyWith(fontSize: 13, fontWeight: FontWeight.w500, fontFeatures: GText.tabular)),
              ]),
            ),
            const SizedBox(width: 6),
            SignalBars(level: strongest == null ? 0 : healthLevel(strongest.peakSeeders, strongest.health), size: 14),
          ]),
        ),
      );
    });
  }

  Widget _quality() {
    final voice = _voice;
    if (voice == null) return const SizedBox.shrink();
    final selectedTier = _selectedTier?.tier;
    return Row(children: [
      for (var i = 0; i < voice.tiers.length; i++) ...[
        if (i > 0) const SizedBox(width: 8),
        Expanded(child: _tierChip(voice.tiers[i], voice.tiers[i].tier == selectedTier)),
      ],
    ]);
  }

  Widget _tierChip(QualityOption item, bool selected) {
    final text = selected ? GColor.onPrimary : GColor.textPrimary;
    return Pressable(
      onTap: () => setState(() {
        _tier = item.tier;
        _allReleases = false;
      }),
      child: AnimatedContainer(
        duration: GMotion.base,
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: BoxDecoration(color: selected ? GColor.primaryFill : GColor.raised, borderRadius: BorderRadius.circular(GRadius.m)),
        child: Column(children: [
          Text(item.tier.label, maxLines: 1, style: GText.headline.copyWith(fontSize: 16, fontWeight: FontWeight.w700, color: text)),
          const SizedBox(height: 4),
          Opacity(
            opacity: 0.85,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              SignalBars(level: healthLevel(item.peakSeeders, item.health), size: 9, tint: selected ? GColor.onPrimary : null),
              const SizedBox(width: 4),
              Flexible(
                child: Text(episodeSize(item.best, _isEpisode),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GText.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w500, color: text, fontFeatures: GText.tabular)),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _releases() {
    final chosen = _selectedTier;
    if (chosen == null) return const SizedBox.shrink();
    final all = chosen.all;
    final shown = _allReleases ? all.take(12).toList() : all.take(3).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _heading(fmt(tr('Раздачи %s'), [chosen.tier.label]),
          total: all.length, all: _allReleases, onToggle: all.length > 3 ? () => setState(() => _allReleases = !_allReleases) : null),
      const SizedBox(height: 10),
      for (final c in shown)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: _releaseRow(c, c.infoHash == chosen.best.infoHash, () => _start(deliberate: true, tier: chosen.startingWith(c))),
        ),
      const SizedBox(height: 4),
      Text(tr('Нажмите, чтобы запустить именно эту. Остальные станут запасными.'), style: GText.caption.copyWith(fontSize: 13)),
    ]);
  }

  Widget _releaseRow(TorrentCandidate c, bool isDefault, VoidCallback onTap) {
    final label = c.parsed.shortLabel;
    final range = c.parsed.dynamicRange;
    final title = [label.isEmpty ? c.sizeLabel : label, if (range != null && range != DynamicRange.sdr) range.label].join(' · ');
    var size = c.sizeLabel;
    if (c.parsed.episodes != null && c.parsed.episodeCount > 1) {
      size += fmt(tr(', %d сер.'), [c.parsed.episodeCount]);
    } else if (c.parsed.seasons.length > 1) {
      size += fmt(tr(', %d сез.'), [c.parsed.seasons.length]);
    }
    final seeds = c.health == Health.unknown ? tr('сиды неизвестны') : fmt(tr('%s · %d кач.'), [seedersText(c.seeders), c.leechers]);
    return Hover(builder: (context, hovering) {
      return Pressable(
        onTap: onTap,
        pressedScale: 0.98,
        tooltip: c.title,
        child: AnimatedContainer(
          duration: GMotion.fast,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: hovering ? const Color(0xFF27272B) : GColor.raised,
            borderRadius: BorderRadius.circular(GRadius.m + 2),
          ),
          child: Row(children: [
            SizedBox(width: 24, child: SignalBars(level: healthLevel(c.seeders, c.health), size: 15)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: GText.headline.copyWith(fontSize: 15)),
                const SizedBox(height: 3),
                Text([c.tracker.label, size, seeds].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GText.caption.copyWith(fontSize: 12.5, fontWeight: FontWeight.w500, fontFeatures: GText.tabular)),
              ]),
            ),
            const SizedBox(width: 6),
            if (isDefault)
              _Badge(tr('Основная'))
            else
              Container(
                width: 32,
                height: 32,
                decoration: const BoxDecoration(color: GColor.surface, shape: BoxShape.circle),
                child: const Icon(Icons.play_arrow_rounded, size: 18, color: GColor.textPrimary),
              ),
          ]),
        ),
      );
    });
  }

  Widget _dock() {
    final voice = _voice, chosen = _selectedTier;
    final livelier = voice != null && chosen != null ? voice.livelierTier(chosen) : null;
    final fill = widget.tint ?? GColor.primaryFill;
    final onFill = fill.computeLuminance() > 0.45 ? GColor.onPrimary : GColor.onImage;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
      color: GColor.surface,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (livelier != null) ...[
          Pressable(
            onTap: () => setState(() => _tier = livelier.tier),
            pressedScale: 0.98,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: GSpace.m, vertical: 9),
              decoration: BoxDecoration(color: GColor.warning.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20)),
              child: Row(children: [
                const Icon(Icons.speed_rounded, size: 15, color: GColor.warning),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    fmt(tr('Мало сидов. В %s — %s'), [livelier.tier.label, seedersText(livelier.peakSeeders)]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GText.caption.copyWith(color: GColor.warning),
                  ),
                ),
                Text(tr('Выбрать'), style: GText.caption.copyWith(color: GColor.textPrimary, fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
          const SizedBox(height: 12),
        ],
        Pressable(
          onTap: chosen == null ? null : _start,
          pressedScale: 0.98,
          child: AnimatedContainer(
            duration: GMotion.base,
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 22),
            decoration: BoxDecoration(color: chosen == null ? fill.withValues(alpha: 0.4) : fill, borderRadius: BorderRadius.circular(28)),
            child: Row(mainAxisAlignment: _expanded ? MainAxisAlignment.start : MainAxisAlignment.center, children: [
              Icon(Icons.play_arrow_rounded, size: 26, color: onFill),
              const SizedBox(width: 10),
              Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('Смотреть'), style: GText.button.copyWith(fontSize: 17, color: onFill)),
                if (_expanded && voice != null && chosen != null)
                  Text('${voice.identity.displayLabel} · ${chosen.tier.label}',
                      maxLines: 1,
                      style: GText.caption.copyWith(fontSize: 12, fontWeight: FontWeight.w500, color: onFill.withValues(alpha: 0.8))),
              ]),
              if (_expanded) ...[
                const Spacer(),
                if (chosen != null)
                  SignalBars(level: healthLevel(chosen.best.seeders, chosen.best.health), size: 16, tint: const Color(0xFF121212)),
              ],
            ]),
          ),
        ),
        if (!_expanded)
          Pressable(
            onTap: () => setState(() => _expanded = true),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(tr('Изменить перевод или качество'), style: GText.callout.copyWith(fontSize: 13.5, fontWeight: FontWeight.w500)),
                const SizedBox(width: 5),
                const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: GColor.textSecondary),
              ]),
            ),
          ),
      ]),
    );
  }
}

class _Badge extends StatelessWidget {
  final String text;
  const _Badge(this.text);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: GColor.hairlineStrong, borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: GText.caption.copyWith(fontSize: 11.5, fontWeight: FontWeight.w600, color: GColor.textPrimary)),
      );
}

// MARK: - Session

enum WatchStep { connecting, fetchingInfo, files, buffering, ready, failed }

/// Everything between the choice and the first frame: start the engine,
/// connect to the release, find the file, gather the start. A release that
/// does not come alive gives way to the next one.
class WatchSession extends ChangeNotifier {
  final TitleDetails details;
  final EpisodeTarget? target;
  final TorrentCandidate candidate;
  final List<TorrentCandidate> alternates;
  final List<TorrentCandidate> reserves;
  final String? voice;
  final QualityTier? quality;

  /// Resuming from history: if the old release is dead, search again.
  final bool searchIfDead;

  WatchSession(
    this.details, {
    this.target,
    required this.candidate,
    this.alternates = const [],
    this.reserves = const [],
    this.voice,
    this.quality,
    this.searchIfDead = false,
  });

  WatchStep step = WatchStep.connecting;
  String? failure;
  String? note;
  late TorrentCandidate current = candidate;
  EngineTorrent? stats;
  double progress = 0;
  Uri? stream;
  DateTime? stuckSince;
  bool _cancelled = false;
  bool _skip = false;
  String? _hash;
  http.Client? _preload;
  final _queue = <TorrentCandidate>[];

  /// The player owns the download now: closing preparation must not stop it.
  bool handedToPlayer = false;

  String get titleKey => titleKeyOf(details.summary);
  bool get hasRunnerUp => _queue.isNotEmpty;
  bool get isStuck => stuckSince != null && DateTime.now().difference(stuckSince!).inSeconds > 20;

  Future<void> run() async {
    _queue
      ..addAll(alternates.take(3))
      ..addAll(reserves);
    final TorrServerClient engine;
    try {
      engine = await Engine.instance.ensureRunning();
    } on EngineException catch (e) {
      return _fail(e.message == 'unsupported' ? tr('Встроенный движок недоступен в этой сборке') : tr('Движок не запустился'));
    } catch (_) {
      return _fail(tr('Движок не запустился'));
    }
    var next = candidate;
    var fromSameTier = true;
    var searched = false;
    while (!_cancelled) {
      current = next;
      final ok = await _tryCandidate(engine, next);
      if (ok || _cancelled) {
        if (ok && details.summary.kind == MediaKind.tv && fromSameTier) Library.instance.pin(next, titleKey);
        return;
      }
      final dead = _hash;
      if (dead != null) unawaited(engine.drop(dead).catchError((_) {}));
      if (_queue.isNotEmpty) {
        final previous = next;
        next = _queue.removeAt(0);
        fromSameTier = next == candidate || alternates.contains(next);
        note = QualityTier.of(previous.parsed.resolution) != QualityTier.of(next.parsed.resolution)
            ? fmt(tr('%s не отвечает — включаем %s'), [_qualityLabel(previous), _qualityLabel(next)])
            : tr('Взяли более живую раздачу с тем же переводом');
        continue;
      }
      if (searchIfDead && !searched) {
        searched = true;
        try {
          final options = await findOptions(details, target);
          final pick = options.recommended;
          if (pick != null && !_cancelled) {
            note = tr('Прежняя раздача не отвечает — нашли другую');
            _queue.addAll(pick.$2.alternatives.take(3));
            next = pick.$2.best;
            fromSameTier = true;
            continue;
          }
        } catch (_) {}
      }
      _fail(tr('Больше минуты ни одна раздача не ответила. Попробуйте другой перевод или качество — или выключите VPN, если он включён.'));
      return;
    }
  }

  static String _qualityLabel(TorrentCandidate c) {
    final label = QualityTier.of(c.parsed.resolution).label;
    return label == QualityTier.unknown.label ? tr('Выбранное качество') : label;
  }

  Future<bool> _tryCandidate(TorrServerClient engine, TorrentCandidate candidate) async {
    _skip = false;
    stuckSince = null;
    progress = 0;
    stats = null;
    _set(WatchStep.fetchingInfo);
    final EngineTorrent added;
    try {
      added = await engine.add(candidate.magnet, title: details.summary.title);
    } catch (_) {
      return false;
    }
    _hash = added.hash.isEmpty ? candidate.infoHash.lower : added.hash;
    // Metadata: the file list arrives once peers answer.
    var torrent = added;
    final deadline = DateTime.now().add(const Duration(seconds: 40));
    stuckSince = DateTime.now();
    while (!torrent.hasInfo && !_cancelled && !_skip && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 600));
      torrent = await engine.get(_hash!).catchError((_) => torrent);
      stats = torrent;
      if (torrent.totalPeers > 0 && step == WatchStep.fetchingInfo) step = WatchStep.files;
      notifyListeners();
    }
    if (_cancelled || _skip || !torrent.hasInfo) return false;
    final file = _pickFile(torrent.files);
    if (file == null) {
      note = target == null
          ? tr('В раздаче не нашлось видео')
          : fmt(tr('В раздаче не нашлась %s'), [target!.label.toLowerCase()]);
      return false;
    }

    _set(WatchStep.buffering);
    stuckSince = null;
    var preloaded = false;
    final connection = http.Client();
    _preload = connection;
    unawaited(engine.preload(_hash!, file, connection: connection).then((_) => preloaded = true));
    var lastBytes = 0;
    var lastChange = DateTime.now();
    while (!_cancelled && !_skip && !preloaded) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final now = await engine.get(_hash!).catchError((_) => stats ?? torrent);
      stats = now;
      if (now.preloadSize > 0) progress = math.min(1, now.preloadedBytes / now.preloadSize);
      if (progress >= 1) break;
      if (now.preloadedBytes > lastBytes) {
        lastBytes = now.preloadedBytes;
        lastChange = DateTime.now();
        stuckSince = null;
      } else {
        stuckSince ??= lastChange;
      }
      notifyListeners();
      // A minute without a single byte: this release is dead.
      if (DateTime.now().difference(lastChange).inSeconds > 60) return false;
    }
    connection.close();
    if (_cancelled) return true;
    if (_skip) return false;
    stream = engine.streamUrl(_hash!, file);
    progress = 1;
    _set(WatchStep.ready);
    return true;
  }

  EngineFile? _pickFile(List<EngineFile> engineFiles) {
    final files = [for (final f in engineFiles) TorrentFile(f.id, f.path, f.length)];
    const matcher = EpisodeMatcher();
    TorrentFile? chosen;
    final target = this.target;
    if (target == null) {
      final videos = files.where((f) => f.isPlayableVideo && !matcher.isExtra(f)).toList();
      final pool = videos.isEmpty ? files.where((f) => f.isPlayableVideo).toList() : videos;
      if (pool.isNotEmpty) chosen = pool.reduce((a, b) => b.length > a.length ? b : a);
    } else {
      final count = details.seasons.where((s) => s.number == target.season).firstOrNull?.episodeCount;
      final layout = matcher.match(files, expectedEpisodeCount: count);
      chosen = matcher.file(target.season, target.episode, layout, files);
    }
    if (chosen == null) return null;
    final id = chosen.id;
    return engineFiles.firstWhere((f) => f.id == id);
  }

  /// The viewer pressed "Another release".
  void skipToNext() {
    _skip = true;
    _preload?.close();
  }

  /// The viewer pressed "Reconnect": open the same release again.
  void reconnect() {
    _queue.insert(0, current);
    skipToNext();
  }

  void _set(WatchStep value) {
    step = value;
    notifyListeners();
  }

  void _fail(String message) {
    failure = message;
    _set(WatchStep.failed);
  }

  /// Leaving stops the download: nothing keeps eating the network.
  Future<void> cancel() async {
    _cancelled = true;
    _preload?.close();
    _preload = null;
    final hash = _hash;
    final client = Engine.instance.client;
    if (hash == null || client == null) return;
    await client.drop(hash).catchError((_) {});
    // The player's last reads can bring the torrent back for a moment.
    await Future<void>.delayed(const Duration(seconds: 2));
    await client.drop(hash).catchError((_) {});
  }
}

// MARK: - Preparation

/// The film's frame, its title, and what is happening now — like Grain for Mac.
class PreparingScreen extends StatefulWidget {
  final WatchSession session;
  const PreparingScreen({super.key, required this.session});

  @override
  State<PreparingScreen> createState() => _PreparingScreenState();
}

class _PreparingScreenState extends State<PreparingScreen> {
  WatchSession get session => widget.session;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    session.addListener(_changed);
    session.run();
    // Redraws "stuck" without new events from the engine.
    _tick = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted) setState(() {});
    });
  }

  void _changed() {
    if (!mounted) return;
    if (session.step == WatchStep.ready && !session.handedToPlayer) {
      session.handedToPlayer = true;
      _openPlayer();
      return;
    }
    setState(() {});
  }

  void _openPlayer() {
    final target = session.target;
    final summary = session.details.summary;
    final library = Library.instance;
    final key = session.titleKey;
    final saved = library.progress(key, season: target?.season, episode: target?.episode);
    final candidate = session.current;
    Navigator.of(context).pushReplacement(PageRouteBuilder(
      transitionDuration: GMotion.gentle,
      pageBuilder: (_, _, _) => PlayerScreen(
        request: PlaybackRequest(
          url: session.stream!,
          title: summary.title,
          subtitle: target?.label,
          startAt: saved?.resumePosition ?? Duration.zero,
          onProgress: (position, duration) {
            // A glance at the first seconds is not watching.
            if (position < 10 && saved == null) return;
            library.record(WatchProgress(
              titleKey: key,
              item: summary,
              title: summary.title,
              season: target?.season,
              episode: target?.episode,
              position: position,
              duration: duration,
              updatedAt: DateTime.now(),
              candidate: candidate,
              voice: session.voice,
            ));
          },
        ),
        onClose: session.cancel,
      ),
      transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
    ));
  }

  @override
  void dispose() {
    _tick?.cancel();
    session.removeListener(_changed);
    if (!session.handedToPlayer) session.cancel();
    super.dispose();
  }

  void _close() => Navigator.of(context).maybePop();

  String get _title => switch (session.step) {
        WatchStep.connecting => tr('Запускаем движок'),
        WatchStep.fetchingInfo => tr('Подключаемся к раздаче'),
        WatchStep.files => tr('Получаем список файлов'),
        WatchStep.buffering => tr('Загружаем начало'),
        WatchStep.ready => tr('Начинаем'),
        WatchStep.failed => tr('Не получилось'),
      };

  String get _detail {
    if (session.step == WatchStep.failed) return session.failure ?? '';
    if (session.isStuck) {
      return session.step == WatchStep.buffering
          ? tr('Загрузка стоит. Возможно, у раздачи не осталось сидов или VPN режет торренты.')
          : tr('Раздача не отвечает. Если включён VPN, он может блокировать торренты — выключите его или попробуйте другую раздачу.');
    }
    final stats = session.stats;
    final found = stats?.totalPeers ?? 0;
    String peers(int n) => plural(n, 'пир', 'пира', 'пиров', en: 'peer', enMany: 'peers');
    return switch (session.step) {
      WatchStep.connecting => tr('Пара секунд'),
      WatchStep.fetchingInfo || WatchStep.files =>
        found > 0 ? fmt(tr('Нашли %s — спрашиваем, что в раздаче'), [peers(found)]) : tr('Опрашиваем трекеры'),
      WatchStep.buffering => stats != null && stats.downloadSpeed > 0
          ? '${speedText(stats.downloadSpeed)} · ${peers(stats.activePeers)}'
          : tr('Подключаемся к пирам'),
      _ => '',
    };
  }

  /// 0…1 across the whole preparation, like the Mac percent.
  double get _overall => switch (session.step) {
        WatchStep.connecting => 0.03,
        WatchStep.fetchingInfo => 0.08,
        WatchStep.files => 0.12,
        WatchStep.buffering => 0.15 + session.progress * 0.85,
        WatchStep.ready => 1,
        WatchStep.failed => 0,
      };

  @override
  Widget build(BuildContext context) {
    final summary = session.details.summary;
    final failed = session.step == WatchStep.failed;
    final eyebrow = [
      if (session.voice != null) tr(session.voice!),
      if (session.quality != null && session.quality != QualityTier.unknown) session.quality!.label,
      if (session.target != null) session.target!.label,
    ].join(' · ');
    final stepIndex = switch (session.step) {
      WatchStep.connecting || WatchStep.fetchingInfo => 0,
      WatchStep.files => 1,
      _ => 2,
    };
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: GColor.ground,
          body: Stack(fit: StackFit.expand, children: [
            KenBurnsFrame(url: Tmdb.instance.image(summary.backdropPath, ImageSize.backdropLarge)),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x33000000), Color(0x00000000), Color(0xB3000000), Color(0xF2000000)],
                  stops: [0, 0.35, 0.72, 1],
                ),
              ),
            ),
            Positioned(
              top: mac ? 8 : 14,
              left: mac ? 92 : 16,
              child: GIconButton(Icons.chevron_left_rounded, size: 32, tooltip: tr('Назад'), onTap: _close),
            ),
            Positioned(
              left: 56,
              right: 56,
              bottom: 54,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    if (eyebrow.isNotEmpty) Text(eyebrow, style: GText.eyebrow.copyWith(color: GColor.onImageSecondary)),
                    const SizedBox(height: 10),
                    Text(summary.title, maxLines: 2, style: GText.display.copyWith(fontSize: 46, color: GColor.onImage)),
                    const SizedBox(height: 34),
                    Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Expanded(child: Text(_title, style: GText.headline.copyWith(fontSize: 18, color: GColor.onImage))),
                      if (!failed)
                        Text.rich(
                          TextSpan(children: [
                            TextSpan(text: '${(_overall * 100).round()}'),
                            TextSpan(text: ' %', style: GText.callout.copyWith(color: GColor.onImageSecondary)),
                          ]),
                          style: GText.display.copyWith(fontSize: 34, color: GColor.onImage, fontFeatures: GText.tabular),
                        ),
                    ]),
                    if (!failed) ...[
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(end: _overall),
                          duration: GMotion.gentle,
                          builder: (_, value, _) => LinearProgressIndicator(
                            value: value,
                            minHeight: 5,
                            color: GColor.onImage,
                            backgroundColor: const Color(0x33FFFFFF),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(children: [
                        for (final (i, label) in [tr('Раздача'), tr('Файлы'), tr('Начало')].indexed) ...[
                          if (i > 0) const SizedBox(width: 16),
                          _StepChip(label, done: i < stepIndex, active: i == stepIndex),
                        ],
                      ]),
                    ],
                    const SizedBox(height: 14),
                    Text(_detail, style: GText.callout.copyWith(color: failed ? GColor.onImage : GColor.onImageSecondary)),
                    if (session.note != null && !failed) ...[
                      const SizedBox(height: 6),
                      Text(session.note!, style: GText.caption.copyWith(color: GColor.warning)),
                    ],
                    if (failed || session.isStuck) ...[
                      const SizedBox(height: GSpace.l),
                      Wrap(spacing: 10, runSpacing: 10, children: [
                        if (!failed && session.hasRunnerUp)
                          GButton(tr('Другая раздача'),
                              icon: Icons.swap_horiz_rounded, variant: GButtonVariant.glass, size: GButtonSize.medium, onTap: session.skipToNext),
                        if (!failed && !session.hasRunnerUp)
                          GButton(tr('Переподключиться'),
                              icon: Icons.refresh_rounded, variant: GButtonVariant.glass, size: GButtonSize.medium, onTap: session.reconnect),
                        GButton(tr('Другой перевод'), icon: Icons.list_rounded, variant: GButtonVariant.glass, size: GButtonSize.medium,
                            onTap: () {
                          final navigator = Navigator.of(context);
                          final details = session.details, target = session.target;
                          final outer = navigator.context;
                          navigator.maybePop();
                          watchTitle(outer, details, target: target, forceSheet: true);
                        }),
                      ]),
                    ],
                  ]),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

String speedText(double bytesPerSecond) {
  final mb = bytesPerSecond / 1e6;
  final value = mb >= 10 ? mb.toStringAsFixed(0) : mb.toStringAsFixed(1);
  return '${L10n.isRu ? value.replaceAll('.', ',') : value} ${tr('МБ/с')}';
}

class _StepChip extends StatelessWidget {
  final String label;
  final bool done;
  final bool active;
  const _StepChip(this.label, {required this.done, required this.active});

  @override
  Widget build(BuildContext context) {
    final color = done || active ? GColor.onImage : GColor.onImageSecondary.withValues(alpha: 0.5);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 14,
        height: 14,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: done ? GColor.onImage : const Color(0x00000000),
          border: Border.all(color: color, width: 1.5),
        ),
        child: done
            ? const Icon(Icons.check_rounded, size: 10, color: GColor.onPrimary)
            : active
                ? Center(child: Container(width: 6, height: 6, decoration: const BoxDecoration(color: GColor.onImage, shape: BoxShape.circle)))
                : null,
      ),
      const SizedBox(width: 6),
      Text(label, style: GText.caption.copyWith(fontSize: 13, fontWeight: FontWeight.w600, color: color)),
    ]);
  }
}

/// The frame, slowly moving, under the preparation text.
class KenBurnsFrame extends StatefulWidget {
  final Uri? url;
  const KenBurnsFrame({super.key, this.url});

  @override
  State<KenBurnsFrame> createState() => _KenBurnsFrameState();
}

class _KenBurnsFrameState extends State<KenBurnsFrame> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(seconds: 30))..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _controller,
        builder: (_, child) => Transform.scale(scale: 1.02 + _controller.value * 0.06, child: child),
        child: RemoteImage(widget.url),
      );
}
