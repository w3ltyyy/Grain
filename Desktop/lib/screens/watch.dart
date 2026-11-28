import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../core/l10n.dart';
import '../data/models.dart';
import '../data/tmdb.dart';
import '../engine/engine.dart';
import '../engine/player_launch.dart';
import '../engine/torrserver.dart';
import '../library/library.dart';
import '../release/release.dart';
import '../sources/sources.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'player.dart';
import 'settings.dart';

/// What Watch plays now: for a series, the episode after the last finished
/// one, or the one left unfinished; the first episode of season 1 before
/// any history. Null for a movie.
EpisodeTarget? nextTarget(TitleDetails details) {
  if (details.summary.kind != MediaKind.tv) return null;
  final seasons = details.seasons.where((s) => s.number > 0 && s.episodeCount > 0).toList();
  if (seasons.isEmpty) return details.seasons.isEmpty ? null : EpisodeTarget(details.seasons.first.number, 1);
  final latest = Library.instance.latest(details.summary.key);
  if (latest == null || !latest.isSeries) return EpisodeTarget(seasons.first.number, 1);
  if (!latest.isFinished) return EpisodeTarget(latest.season!, latest.episode!);
  final count = seasons.where((s) => s.number == latest.season).firstOrNull?.episodeCount;
  final next = nextEpisodeAfter(latest.season!, latest.episode! + 1, episodesInSeason: count, lastSeason: seasons.last.number);
  // The show is over: start it again.
  return next == null ? EpisodeTarget(seasons.first.number, 1) : EpisodeTarget(next.$1, next.$2);
}

/// Which episode to play; null for a movie.
class EpisodeTarget {
  final int season;
  final int episode;
  const EpisodeTarget(this.season, this.episode);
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

/// Releases that can hold the wanted episode: the right season (or no season
/// in the name) and, if the name lists episodes, the right range.
List<TorrentCandidate> suitable(List<TorrentCandidate> candidates, EpisodeTarget? target) {
  if (target == null) return candidates;
  return candidates.where((c) {
    final seasons = c.parsed.seasons;
    if (seasons.isNotEmpty && !seasons.contains(target.season)) return false;
    final episodes = c.parsed.episodes;
    if (episodes != null && (target.episode < episodes.$1 || target.episode > episodes.$2)) return false;
    return true;
  }).toList();
}

String voiceLabel(VoiceGroup group) => switch (group) {
      VoiceGroup.dubbing => tr('Дубляж'),
      VoiceGroup.multiVoice => tr('Многоголосый'),
      VoiceGroup.author => tr('Авторский'),
      VoiceGroup.amateur => tr('Любительский'),
      VoiceGroup.original => tr('Оригинал'),
      VoiceGroup.unknown => tr('Озвучка не указана'),
    };

String sizeLabel(int bytes) {
  if (bytes <= 0) return '';
  final gb = bytes / 1e9;
  if (gb >= 1) return '${gb.toStringAsFixed(gb >= 10 ? 0 : 1).replaceAll('.', L10n.isRu ? ',' : '.')} ${tr('ГБ')}';
  return '${(bytes / 1e6).round()} ${tr('МБ')}';
}

/// "1080p · Dub · 14 GB · 120 seeds"
String releaseLine(TorrentCandidate c) {
  final groups = c.parsed.voiceGroups.toList()..sort((a, b) => a.index.compareTo(b.index));
  return [
    if (c.parsed.resolution != null) c.parsed.resolution!.label,
    if (c.parsed.dynamicRange == DynamicRange.dolbyVision) 'Dolby Vision' else if (c.parsed.dynamicRange != DynamicRange.sdr) 'HDR',
    voiceLabel(groups.first),
    if (c.sizeBytes > 0) sizeLabel(c.sizeBytes),
    if (c.seeders > 0) plural(c.seeders, 'сид', 'сида', 'сидов', en: 'seed', enMany: 'seeds'),
  ].join(' · ');
}

/// The episode's file inside a release: by "S03E07"-style names, then by the
/// episode number, then by order. For a movie — the largest video file.
EngineFile? pickFile(List<EngineFile> files, EpisodeTarget? target) {
  final videos = files.where((f) => f.isVideo).toList();
  if (videos.isEmpty) return files.isEmpty ? null : files.reduce((a, b) => a.length >= b.length ? a : b);
  if (target == null) return videos.reduce((a, b) => a.length >= b.length ? a : b);
  final se = RegExp(r's(\d{1,2})[ ._-]*e(\d{1,3})|(?<!\d)(\d{1,2})x(\d{1,3})(?!\d)', caseSensitive: false);
  for (final file in videos) {
    final match = se.firstMatch(file.path);
    if (match == null) continue;
    final season = int.parse(match.group(1) ?? match.group(3)!);
    final episode = int.parse(match.group(2) ?? match.group(4)!);
    if (season == target.season && episode == target.episode) return file;
  }
  final bare = RegExp(r'(?:\be?p?(\d{1,3})\b|сери[яи]\s*(\d{1,3})|(?<!\d)(\d{1,3})\s*сери[яи])', caseSensitive: false);
  for (final file in videos) {
    for (final match in bare.allMatches(file.name)) {
      final value = int.tryParse(match.group(1) ?? match.group(2) ?? match.group(3) ?? '');
      if (value == target.episode && !RegExp(r'(1080|2160|720|480)').hasMatch(match.group(0)!)) return file;
    }
  }
  final sorted = [...videos]..sort((a, b) => a.path.compareTo(b.path));
  return target.episode <= sorted.length ? sorted[target.episode - 1] : null;
}

enum WatchStep { searching, choosing, connecting, buffering, ready, failed }

/// Everything between pressing Watch and the first frame: search the
/// sources, rank, connect to the best release (falling back to the next if
/// it does not come alive), gather the start of the file, open the player.
class WatchSession extends ChangeNotifier {
  final TitleDetails details;
  final EpisodeTarget? target;
  final TorrentCandidate? chosen;

  WatchSession(this.details, {this.target, this.chosen});

  WatchStep step = WatchStep.searching;
  String? failure;
  TorrentCandidate? current;
  EngineTorrent? stats;
  double progress = 0;
  Uri? stream;
  String? player;
  bool _cancelled = false;
  String? _hash;

  /// The player owns the download now: closing the preparation screen must
  /// not stop it.
  bool handedToPlayer = false;
  http.Client? _preload;

  Future<void> run() async {
    try {
      final client = Engine.instance.ensureRunning();
      // The release watched last time comes first: same voice, and for a
      // season pack the next episode is already there.
      String? triedHash;
      final remembered = chosen == null ? Library.instance.latest(details.summary.key)?.candidate : null;
      if (remembered != null && suitable([remembered], target).isNotEmpty) {
        current = remembered;
        _set(WatchStep.connecting);
        final engine = await client;
        if (await _tryCandidate(engine, remembered) || _cancelled) return;
        if (_hash != null) unawaited(engine.drop(_hash!).catchError((_) {}));
        triedHash = remembered.infoHash;
        _set(WatchStep.searching);
      }
      List<TorrentCandidate> ranked;
      if (chosen != null) {
        ranked = [chosen!];
        _set(WatchStep.choosing);
      } else {
        await SourceStore.instance.load();
        final outcome = await SourceStore.instance.search(queryFor(details, target: target));
        if (_cancelled) return;
        if (outcome.noSources) return _fail(tr('Добавьте источник в настройках'));
        _set(WatchStep.choosing);
        ranked = const Ranker().rank(
          suitable(outcome.candidates.where((c) => c.infoHash != triedHash).toList(), target),
          RankingPreferences.forLanguage(L10n.isRu, maxSizeGb: AppSettings.instance.maxSizeGb),
        );
        if (ranked.isEmpty) {
          return _fail(outcome.errors.isNotEmpty ? outcome.errors.first : tr('Раздачи не нашлись'));
        }
      }
      final engine = await client;
      for (final candidate in ranked.take(3)) {
        if (_cancelled) return;
        current = candidate;
        _set(WatchStep.connecting);
        final ok = await _tryCandidate(engine, candidate);
        if (ok) return;
        if (_hash != null) unawaited(engine.drop(_hash!).catchError((_) {}));
      }
      if (!_cancelled) _fail(tr('Раздачи не отвечают. Попробуйте позже или выберите другую'));
    } on EngineException catch (e) {
      _fail(e.message == 'unsupported' ? tr('Встроенный движок недоступен в этой сборке') : tr('Движок не запустился'));
    } catch (e) {
      _fail(e.toString());
    }
  }

  Future<bool> _tryCandidate(TorrServerClient engine, TorrentCandidate candidate) async {
    final added = await engine.add(candidate.magnet, title: details.summary.title);
    _hash = added.hash.isEmpty ? candidate.infoHash : added.hash;
    // Metadata: the file list arrives once peers answer.
    EngineTorrent? torrent;
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (DateTime.now().isBefore(deadline) && !_cancelled) {
      torrent = await engine.get(_hash!).catchError((_) => added);
      stats = torrent;
      notifyListeners();
      if (torrent.hasInfo) break;
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    if (_cancelled || torrent == null || !torrent.hasInfo) return false;
    final file = pickFile(torrent.files, target);
    if (file == null) return false;

    _set(WatchStep.buffering);
    var preloaded = false;
    _preload = http.Client();
    unawaited(engine.preload(_hash!, file, connection: _preload).then((_) => preloaded = true));
    final bufferDeadline = DateTime.now().add(const Duration(seconds: 90));
    var stalled = 0;
    while (!_cancelled && !preloaded && DateTime.now().isBefore(bufferDeadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final now = await engine.get(_hash!).catchError((_) => stats!);
      stats = now;
      if (now.preloadSize > 0) progress = math.min(1, now.preloadedBytes / now.preloadSize);
      if (progress >= 1) break;
      stalled = now.downloadSpeed < 1 && now.activePeers == 0 ? stalled + 1 : 0;
      notifyListeners();
      // Twenty seconds without a single byte or peer: this release is dead.
      if (stalled > 40) return false;
    }
    if (_cancelled) return true;
    stream = engine.streamUrl(_hash!, file);
    progress = 1;
    _set(WatchStep.ready);
    return true;
  }

  void _set(WatchStep value) {
    step = value;
    notifyListeners();
  }

  void _fail(String message) {
    failure = message;
    _set(WatchStep.failed);
  }

  /// Leaving the screen stops the download: nothing keeps eating the network.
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

/// Opens the preparation screen over the window.
Future<void> startWatching(BuildContext context, TitleDetails details, {EpisodeTarget? target, TorrentCandidate? chosen}) {
  return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
    opaque: false,
    transitionDuration: GMotion.gentle,
    reverseTransitionDuration: GMotion.base,
    pageBuilder: (_, _, _) => PreparingScreen(session: WatchSession(details, target: target, chosen: chosen)),
    transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
  ));
}

/// The quiet preparation screen: the movie's frame, its title and what is
/// happening right now.
class PreparingScreen extends StatefulWidget {
  final WatchSession session;
  const PreparingScreen({super.key, required this.session});

  @override
  State<PreparingScreen> createState() => _PreparingScreenState();
}

class _PreparingScreenState extends State<PreparingScreen> {
  WatchSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    session.addListener(_changed);
    session.run();
  }

  void _changed() {
    if (session.step == WatchStep.ready && !session.handedToPlayer) {
      session.handedToPlayer = true;
      final target = session.target;
      final summary = session.details.summary;
      final library = Library.instance;
      final saved = library.progress(summary.key, season: target?.season, episode: target?.episode);
      final candidate = session.current;
      Navigator.of(context).pushReplacement(PageRouteBuilder(
        transitionDuration: GMotion.gentle,
        pageBuilder: (_, _, _) => PlayerScreen(
          request: PlaybackRequest(
            url: session.stream!,
            title: summary.title,
            subtitle: target == null ? null : '${tr('Сезон')} ${target.season} · ${tr('Серия')} ${target.episode}',
            startAt: saved?.resumePosition ?? Duration.zero,
            onProgress: (position, duration) {
              // A glance at the first seconds is not "watching".
              if (position < 10 && saved == null) return;
              library.record(WatchProgress(
                titleKey: summary.key,
                item: summary,
                season: target?.season,
                episode: target?.episode,
                position: position,
                duration: duration,
                updatedAt: DateTime.now(),
                candidate: candidate,
              ));
            },
          ),
          onClose: session.cancel,
        ),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(opacity: animation, child: child),
      ));
      return;
    }
    setState(() {});
  }

  @override
  void dispose() {
    session.removeListener(_changed);
    if (!session.handedToPlayer) session.cancel();
    super.dispose();
  }

  void _close() => Navigator.of(context).maybePop();

  @override
  Widget build(BuildContext context) {
    final summary = session.details.summary;
    final target = session.target;
    return Shortcuts(
      shortcuts: const {SingleActivator(LogicalKeyboardKey.escape): DismissIntent()},
      child: Actions(
        actions: {DismissIntent: CallbackAction<DismissIntent>(onInvoke: (_) => _close())},
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: GColor.ground,
            body: Stack(fit: StackFit.expand, children: [
              ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                child: Opacity(opacity: 0.45, child: RemoteImage(Tmdb.instance.image(summary.backdropPath, ImageSize.backdrop))),
              ),
              const ColoredBox(color: Color(0x99000000)),
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (session.details.logoPath != null)
                      SizedBox(
                        height: 110,
                        child: Image.network(Tmdb.instance.image(session.details.logoPath, ImageSize.posterLarge).toString(),
                            fit: BoxFit.contain),
                      )
                    else
                      Text(summary.title, textAlign: TextAlign.center, style: GText.title),
                    if (target != null) ...[
                      const SizedBox(height: GSpace.m),
                      Text('${tr('Сезон')} ${target.season} · ${tr('Серия')} ${target.episode}', style: GText.callout),
                    ],
                    const SizedBox(height: GSpace.xxl),
                    _steps(),
                    if (session.current != null && session.step != WatchStep.failed) ...[
                      const SizedBox(height: GSpace.xl),
                      Text(releaseLine(session.current!), style: GText.caption, textAlign: TextAlign.center),
                    ],
                    const SizedBox(height: GSpace.xxl),
                    _actions(),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _steps() {
    if (session.step == WatchStep.failed) {
      return Column(children: [
        const Icon(Icons.error_outline_rounded, size: 34, color: GColor.textSecondary),
        const SizedBox(height: GSpace.m),
        Text(session.failure ?? '', textAlign: TextAlign.center, style: GText.body.copyWith(fontSize: 15)),
      ]);
    }
    if (session.step == WatchStep.ready) {
      return const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5, color: GColor.textPrimary));
    }
    final order = [WatchStep.searching, WatchStep.choosing, WatchStep.connecting, WatchStep.buffering];
    final labels = [tr('Ищем раздачи'), tr('Выбираем лучшую'), tr('Подключаемся'), tr('Набираем начало')];
    final index = order.indexOf(session.step);
    final stats = session.stats;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < order.length; i++)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: 22,
              height: 22,
              child: i < index
                  ? const Icon(Icons.check_rounded, size: 20, color: GColor.positive)
                  : i == index
                      ? const Padding(
                          padding: EdgeInsets.all(3),
                          child: CircularProgressIndicator(strokeWidth: 2, color: GColor.textPrimary),
                        )
                      : const Icon(Icons.circle_outlined, size: 14, color: GColor.textTertiary),
            ),
            const SizedBox(width: 12),
            Text(
              labels[i] +
                  (i == 2 && i == index && stats != null && stats.totalPeers > 0
                      ? ' · ${plural(stats.activePeers, 'пир', 'пира', 'пиров', en: 'peer', enMany: 'peers')}'
                      : '') +
                  (i == 3 && i == index ? ' · ${(session.progress * 100).round()}%' : ''),
              style: GText.headline.copyWith(
                fontSize: 15.5,
                fontWeight: i == index ? FontWeight.w600 : FontWeight.w500,
                color: i <= index ? GColor.textPrimary : GColor.textTertiary,
              ),
            ),
          ]),
        ),
    ]);
  }

  Widget _actions() {
    final stream = session.stream;
    return Wrap(spacing: GSpace.s, runSpacing: GSpace.s, alignment: WrapAlignment.center, children: [
      if (session.step == WatchStep.ready && stream != null) ...[
        if (session.player != null)
          GButton(tr('Открыть ещё раз'), icon: Icons.play_arrow_rounded,
              onTap: () => openInPlayer(stream, title: session.details.summary.title)),
        GButton(tr('Скопировать ссылку'), icon: Icons.link_rounded, variant: GButtonVariant.glass, onTap: () {
          Clipboard.setData(ClipboardData(text: stream.toString()));
          showToast(context, tr('Ссылка скопирована'));
        }),
      ],
      GButton(
        session.step == WatchStep.ready ? tr('Закрыть') : tr('Отмена'),
        variant: GButtonVariant.glass,
        onTap: _close,
      ),
    ]);
  }
}

// MARK: - Choose audio and quality

/// All releases found, best first: pick the voice and quality yourself.
Future<void> chooseRelease(BuildContext context, TitleDetails details, {EpisodeTarget? target}) {
  return showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: tr('Закрыть'),
    barrierColor: const Color(0x99000000),
    transitionDuration: GMotion.base,
    pageBuilder: (_, _, _) => _ReleasePanel(details: details, target: target),
    transitionBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(parent: animation, curve: GMotion.emphasized);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(curved), child: child),
      );
    },
  );
}

class _ReleasePanel extends StatefulWidget {
  final TitleDetails details;
  final EpisodeTarget? target;
  const _ReleasePanel({required this.details, this.target});

  @override
  State<_ReleasePanel> createState() => _ReleasePanelState();
}

class _ReleasePanelState extends State<_ReleasePanel> {
  late final Future<(List<TorrentCandidate>, SearchOutcome)> _found = () async {
    await SourceStore.instance.load();
    final outcome = await SourceStore.instance.search(queryFor(widget.details, target: widget.target));
    final ranked = const Ranker().rank(
      suitable(outcome.candidates, widget.target),
      RankingPreferences.forLanguage(L10n.isRu, maxSizeGb: AppSettings.instance.maxSizeGb),
    );
    return (ranked, outcome);
  }();
  VoiceGroup? _voice;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Panel(
        title: tr('Перевод и качество'),
        width: 720,
        child: FutureBuilder<(List<TorrentCandidate>, SearchOutcome)>(
          future: _found,
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const SizedBox(
                height: 240,
                child: Center(child: CircularProgressIndicator(strokeWidth: 2, color: GColor.textSecondary)),
              );
            }
            final (ranked, outcome) = snapshot.data!;
            if (outcome.noSources) {
              return _message(tr('Добавьте источник в настройках'));
            }
            if (ranked.isEmpty) {
              return _message(outcome.errors.isNotEmpty ? outcome.errors.first : tr('Раздачи не нашлись'));
            }
            final groups = {for (final c in ranked) ...c.parsed.voiceGroups}.toList()..sort((a, b) => a.index.compareTo(b.index));
            final shown = _voice == null ? ranked : ranked.where((c) => c.parsed.voiceGroups.contains(_voice)).toList();
            return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Wrap(spacing: GSpace.s, runSpacing: GSpace.s, children: [
                _chip(tr('Все'), _voice == null, () => setState(() => _voice = null)),
                for (final group in groups) _chip(voiceLabel(group), _voice == group, () => setState(() => _voice = group)),
              ]),
              const SizedBox(height: GSpace.l),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.6),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: shown.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (context, i) => _ReleaseRow(
                    candidate: shown[i],
                    best: identical(shown[i], ranked.first),
                    onTap: () {
                      Navigator.of(context).pop();
                      startWatching(context, widget.details, target: widget.target, chosen: shown[i]);
                    },
                  ),
                ),
              ),
            ]);
          },
        ),
      ),
    );
  }

  Widget _message(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(child: Text(text, style: GText.body, textAlign: TextAlign.center)),
      );

  Widget _chip(String label, bool selected, VoidCallback onTap) => Pressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: GMotion.base,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? GColor.primaryFill : GColor.raised,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(label, style: GText.button.copyWith(fontSize: 13, color: selected ? GColor.onPrimary : GColor.textPrimary)),
        ),
      );
}

class _ReleaseRow extends StatelessWidget {
  final TorrentCandidate candidate;
  final bool best;
  final VoidCallback onTap;
  const _ReleaseRow({required this.candidate, required this.best, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final resolution = candidate.parsed.resolution;
    return Hover(builder: (context, hovering) {
      return Pressable(
        onTap: onTap,
        pressedScale: 0.99,
        child: AnimatedContainer(
          duration: GMotion.fast,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: hovering ? GColor.raised : GColor.surface,
            borderRadius: BorderRadius.circular(GRadius.m),
          ),
          child: Row(children: [
            Container(
              width: 52,
              padding: const EdgeInsets.symmetric(vertical: 6),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: GColor.raised, borderRadius: BorderRadius.circular(8)),
              child: Text(resolution?.label ?? '—', style: GText.button.copyWith(fontSize: 13, color: GColor.textPrimary)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(child: Text(releaseLine(candidate), style: GText.headline.copyWith(fontSize: 14.5), overflow: TextOverflow.ellipsis)),
                  if (best) ...[
                    const SizedBox(width: 8),
                    Text(tr('Лучшая'), style: GText.caption.copyWith(color: GColor.positive, fontWeight: FontWeight.w600)),
                  ],
                ]),
                const SizedBox(height: 3),
                Text(candidate.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: GText.caption.copyWith(color: GColor.textTertiary)),
              ]),
            ),
            const SizedBox(width: 10),
            Text(candidate.tracker, style: GText.caption.copyWith(color: GColor.textTertiary)),
          ]),
        ),
      );
    });
  }
}
