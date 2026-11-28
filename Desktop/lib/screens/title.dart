import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../core/l10n.dart';
import '../data/models.dart';
import '../data/tmdb.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import '../library/library.dart';
import 'settings.dart';
import 'shell.dart';
import 'watch.dart';

/// Opens a title: the new screen fades in and settles from a slightly
/// smaller scale, the previous one dims behind it.
class TitleRoute extends PageRouteBuilder<void> {
  TitleRoute(MediaSummary item)
      : super(
          transitionDuration: GMotion.gentle,
          reverseTransitionDuration: GMotion.base,
          pageBuilder: (_, _, _) => TitleScreen(item: item),
          transitionsBuilder: (_, animation, _, child) {
            final curved = CurvedAnimation(parent: animation, curve: GMotion.emphasized);
            return FadeTransition(
              opacity: curved,
              child: ScaleTransition(scale: Tween(begin: 0.985, end: 1.0).animate(curved), child: child),
            );
          },
        );
}

class TitleScreen extends StatefulWidget {
  final MediaSummary item;
  const TitleScreen({super.key, required this.item});

  @override
  State<TitleScreen> createState() => _TitleScreenState();
}

class _TitleScreenState extends State<TitleScreen> {
  final _tmdb = Tmdb.instance;
  late final Future<TitleDetails> _details = _tmdb.details(widget.item);
  late final Future<List<MediaSummary>> _similar = _tmdb.recommendations(widget.item);
  late final Future<List<Trailer>> _trailers = _tmdb.trailers(widget.item).catchError((_) => <Trailer>[]);
  late final Future<List<WatchService>> _providers =
      _tmdb.watchProviders(widget.item).catchError((_) => <WatchService>[]);
  final _scroll = ScrollController();
  Color? _tint;
  final _library = Library.instance;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _library.addListener(_changed);
    // The search starts now: by the time Watch is pressed it is done.
    _details.then((details) {
      if (mounted) prefetchOptions(details);
    }, onError: (_) {});
    final url = _tmdb.image(widget.item.backdropPath, ImageSize.backdrop);
    if (url != null) {
      frameTint(url).then((tint) {
        if (mounted && tint != null) setState(() => _tint = tint);
      });
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _library.removeListener(_changed);
    _scroll.dispose();
    super.dispose();
  }

  String? _searching;
  String? _watchError;

  void _watchState(String? searching, String? error) {
    if (!mounted) return;
    setState(() {
      _searching = searching;
      _watchError = error;
    });
  }

  /// Unfinished: resume with the same release. Otherwise: search, then the
  /// remembered choice or the sheet.
  void _watch(TitleDetails details, {bool forceSheet = false}) {
    if (_searching != null) return;
    final target = nextTarget(details);
    final saved = _library.progress(titleKeyOf(widget.item), season: target?.season, episode: target?.episode);
    if (!forceSheet && saved?.resumePosition != null) {
      resumeWatching(context, details, target: target);
      return;
    }
    watchTitle(context, details, target: target, forceSheet: forceSheet, tint: _tint, onState: _watchState);
  }

  /// "Watch", "Continue", with the episode for a series.
  String _watchLabel(TitleDetails? details) {
    if (details == null) return tr('Смотреть');
    final target = nextTarget(details);
    final saved = _library.progress(titleKeyOf(widget.item), season: target?.season, episode: target?.episode);
    final verb = saved?.resumePosition != null ? tr('Продолжить') : tr('Смотреть');
    return target == null ? verb : '$verb S${target.season}E${target.episode}';
  }

  /// "42 min left" under the buttons when there is a place to resume.
  String? _remaining(TitleDetails? details) {
    if (details == null) return null;
    final target = nextTarget(details);
    final saved = _library.progress(titleKeyOf(widget.item), season: target?.season, episode: target?.episode);
    if (saved?.resumePosition == null) return null;
    final minutes = (saved!.remaining / 60).ceil();
    return tr('Осталось %s').replaceAll('%s', minutes >= 60 ? '${minutes ~/ 60} ${tr('ч')} ${minutes % 60} ${tr('мин')}' : '$minutes ${tr('мин')}');
  }

  void _soon() => showToast(context, tr('Плеер появится в следующей версии'));

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: GColor.ground,
      child: FutureBuilder<TitleDetails>(
        future: _details,
        builder: (context, snapshot) {
          final details = snapshot.data;
          final item = details?.summary ?? widget.item;
          return Stack(children: [
            ListView(
              controller: _scroll,
              padding: const EdgeInsets.only(bottom: 120),
              children: [
                _hero(item, details),
                if (details != null) ..._body(details),
              ],
            ),
            // Once the frame scrolls away, a dark band keeps the back button
            // readable over posters and text.
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: 64,
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _scroll,
                  builder: (_, _) {
                    final hero = math.max(560.0, MediaQuery.sizeOf(context).height * 0.86);
                    final offset = _scroll.hasClients ? _scroll.offset : 0.0;
                    final t = ((offset - hero + 140) / 80).clamp(0.0, 1.0);
                    return Opacity(
                      opacity: t,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0xF2000000), Color(0x00000000)],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ]);
        },
      ),
    );
  }

  // MARK: Hero

  Widget _hero(MediaSummary item, TitleDetails? details) {
    final height = math.max(560.0, MediaQuery.sizeOf(context).height * 0.86);
    return SizedBox(
      height: height,
      child: Stack(fit: StackFit.expand, children: [
        RemoteImage(
          _tmdb.image(item.backdropPath, ImageSize.original),
          alignment: Alignment.topRight,
          placeholder: GColor.ground,
        ),
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xE6000000), Color(0x66000000), Color(0x00000000)],
                stops: [0, 0.42, 0.72],
              ),
            ),
          ),
        ),
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x66000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000), GColor.ground],
                stops: [0, 0.18, 0.5, 0.86, 1],
              ),
            ),
          ),
        ),
        Positioned(
          left: 48,
          right: 48,
          bottom: 28,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(kindLabel(item.kind), style: GText.eyebrow),
                const SizedBox(height: GSpace.l),
                _logoOrTitle(item, details),
                const SizedBox(height: GSpace.l),
                if (details != null) ...[
                  Text(_meta(details), style: GText.body.copyWith(fontSize: 14.5, fontWeight: FontWeight.w500, color: GColor.onImage.withValues(alpha: 0.88))),
                  const SizedBox(height: GSpace.m),
                ],
                if (item.voteAverage > 0) _Ratings(item),
                const SizedBox(height: GSpace.xl),
                Row(children: [
                  GButton(
                    _searching ?? _watchLabel(details),
                    icon: Icons.play_arrow_rounded,
                    variant: _tint == null ? GButtonVariant.primary : GButtonVariant.tinted,
                    tint: _tint,
                    onTap: details == null ? null : () => _watch(details),
                  ),
                  const SizedBox(width: GSpace.s),
                  ActionGroup([
                    (
                      _library.inWatchlist(item) ? Icons.check_rounded : Icons.add_rounded,
                      _library.inWatchlist(item) ? tr('Убрать из «Буду смотреть»') : tr('Буду смотреть'),
                      () {
                        final added = _library.toggleWatchlist(item);
                        showToast(context, added ? tr('Добавлено в «Буду смотреть»') : tr('Убрано из «Буду смотреть»'));
                      },
                    ),
                    (Icons.arrow_downward_rounded, tr('Скоро'), _soon),
                    (Icons.ios_share_rounded, tr('Скоро'), _soon),
                  ]),
                ]),
                if (_watchError != null) ...[
                  const SizedBox(height: GSpace.m),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 520),
                    child: Text(_watchError!, style: GText.callout.copyWith(color: GColor.warning, fontWeight: FontWeight.w500)),
                  ),
                ] else if (_remaining(details) case final left?) ...[
                  const SizedBox(height: GSpace.m),
                  Text(left, style: GText.callout.copyWith(color: GColor.onImage, fontWeight: FontWeight.w500)),
                ],
                const SizedBox(height: GSpace.l),
                Pressable(
                  onTap: details == null ? null : () => _watch(details, forceSheet: true),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(tr('Выбрать перевод и качество'),
                        style: GText.callout.copyWith(color: GColor.onImageSecondary, fontWeight: FontWeight.w500)),
                    const Icon(Icons.chevron_right_rounded, size: 16, color: GColor.onImageSecondary),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _logoOrTitle(MediaSummary item, TitleDetails? details) {
    final logo = details?.logoPath;
    final text = Text(
      item.title,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: GText.display.copyWith(shadows: const [Shadow(color: Color(0x66000000), blurRadius: 16, offset: Offset(0, 4))]),
    );
    if (details == null) return const SizedBox(height: 110);
    if (logo == null) return text;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480, maxHeight: 150),
      child: Image.network(
        _tmdb.image(logo, ImageSize.posterLarge).toString(),
        fit: BoxFit.contain,
        alignment: Alignment.bottomLeft,
        errorBuilder: (_, _, _) => text,
      ),
    );
  }

  String _meta(TitleDetails details) {
    final runtime = details.runtime;
    String? length;
    if (runtime != null && runtime > 0) {
      final h = runtime ~/ 60, m = runtime % 60;
      length = h > 0 ? '$h ${tr('ч')} $m ${tr('мин')}' : '$m ${tr('мин')}';
    }
    return [
      if (details.summary.year != null) '${details.summary.year}',
      if (details.summary.kind == MediaKind.tv && details.seasons.isNotEmpty)
        plural(details.seasons.length, 'сезон', 'сезона', 'сезонов', en: 'season', enMany: 'seasons'),
      ?length,
      details.genres.take(2).join(', '),
    ].where((p) => p.isNotEmpty).join(' · ');
  }

  // MARK: Body

  List<Widget> _body(TitleDetails details) {
    final open = Shell.of(context).openTitle;
    const gap = SizedBox(height: GSpace.section);
    final overview = details.summary.overview;
    return [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 48),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (details.tagline != null) ...[
              Text('«${details.tagline}»',
                  style: GText.section.copyWith(fontStyle: FontStyle.italic, fontWeight: FontWeight.w700, fontSize: 21)),
              const SizedBox(height: GSpace.m),
            ],
            if (overview.isNotEmpty) ...[
              AnimatedSize(
                duration: GMotion.base,
                curve: GMotion.emphasized,
                alignment: Alignment.topLeft,
                child: Text(
                  overview,
                  maxLines: _expanded ? null : 4,
                  overflow: _expanded ? null : TextOverflow.ellipsis,
                  style: GText.body.copyWith(fontSize: 15, color: GColor.textSecondary, height: 1.5),
                ),
              ),
              if (overview.length > 280)
                Padding(
                  padding: const EdgeInsets.only(top: GSpace.s),
                  child: Pressable(
                    onTap: () => setState(() => _expanded = !_expanded),
                    child: Text(_expanded ? tr('Свернуть') : tr('Ещё'),
                        style: GText.button.copyWith(color: GColor.textPrimary, fontSize: 13.5)),
                  ),
                ),
            ],
          ]),
        ),
      ),
      gap,
      if (details.seasons.isNotEmpty) ...[
        Shelf(
          title: tr('Сезоны'),
          height: PosterCard.heightFor(GSize.posterSmall),
          itemCount: details.seasons.length,
          itemBuilder: (context, i) => _SeasonCard(
            details.seasons[i],
            fallback: details.summary.posterPath,
            onTap: () => showPanel(context, (_) => _EpisodesPanel(details: details, season: details.seasons[i])),
          ),
        ),
        gap,
      ],
      if (details.budget > 0 || details.revenue > 0) ...[
        _Facts(details),
        gap,
      ],
      FutureBuilder<List<WatchService>>(
        future: _providers,
        builder: (context, snapshot) {
          final services = snapshot.data ?? const [];
          if (services.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: GSpace.section),
            child: Shelf(
              title: tr('Где посмотреть'),
              height: 64,
              spacing: GSpace.s,
              itemCount: services.length,
              itemBuilder: (context, i) => _ProviderChip(services[i]),
            ),
          );
        },
      ),
      FutureBuilder<List<Trailer>>(
        future: _trailers,
        builder: (context, snapshot) {
          final trailers = (snapshot.data ?? const <Trailer>[]).take(4).toList();
          final stills = details.stills;
          final count = trailers.length + stills.length;
          if (count == 0) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: GSpace.section),
            child: Shelf(
              title: tr('Кадры и трейлеры'),
              height: 180,
              itemCount: count,
              itemBuilder: (context, i) => i < trailers.length
                  ? _MediaTile(
                      url: Uri.parse('https://img.youtube.com/vi/${trailers[i].key}/hqdefault.jpg'),
                      label: tr('Трейлер'),
                      caption: trailers[i].name,
                      onTap: _soon,
                    )
                  : _MediaTile(url: _tmdb.image(stills[i - trailers.length], ImageSize.backdrop)),
            ),
          );
        },
      ),
      if (details.cast.isNotEmpty) ...[
        Shelf(
          title: tr('В ролях'),
          height: 150,
          spacing: GSpace.m,
          itemCount: details.cast.length,
          itemBuilder: (context, i) => _CastTile(details.cast[i]),
        ),
        gap,
      ],
      FutureBuilder<List<MediaSummary>>(
        future: _similar,
        builder: (context, snapshot) {
          final items = snapshot.data ?? const [];
          if (items.isEmpty) return const SizedBox.shrink();
          return Shelf(
            title: tr('Похожее'),
            height: PosterCard.heightFor(GSize.poster),
            itemCount: items.length,
            itemBuilder: (context, i) => PosterCard(item: items[i], onTap: () => open(items[i])),
          );
        },
      ),
    ];
  }
}

class _Ratings extends StatelessWidget {
  final MediaSummary item;
  const _Ratings(this.item);

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(
        item.voteAverage.toStringAsFixed(1).replaceAll('.', L10n.isRu ? ',' : '.'),
        style: GText.title.copyWith(fontSize: 26, color: GColor.rating(item.voteAverage) == GColor.positive ? GColor.onImage : GColor.onImage, fontFeatures: GText.tabular),
      ),
      Text('TMDB', style: GText.caption.copyWith(color: GColor.onImageSecondary, fontWeight: FontWeight.w500)),
    ]);
  }
}

class _Facts extends StatelessWidget {
  final TitleDetails details;
  const _Facts(this.details);

  static String money(int value) {
    if (value >= 1000000000) {
      return '\$${(value / 1e9).toStringAsFixed(1).replaceAll('.0', '')} ${tr('млрд')}';
    }
    if (value >= 1000000) return '\$${(value / 1e6).round()} ${tr('млн')}';
    return '\$${(value / 1000).round()} ${tr('тыс.')}';
  }

  @override
  Widget build(BuildContext context) {
    final facts = <(String, String)>[
      if (details.budget > 0) (money(details.budget), tr('бюджет')),
      if (details.revenue > 0) (money(details.revenue), tr('собрал в прокате')),
      if (details.budget > 0 && details.revenue > 0)
        ('×${(details.revenue / details.budget).toStringAsFixed(1).replaceAll('.', L10n.isRu ? ',' : '.')}', tr('окупился')),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 48),
      child: Wrap(spacing: 48, runSpacing: GSpace.l, children: [
        for (final (value, label) in facts)
          Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(value, style: GText.title.copyWith(fontSize: 30, fontFeatures: GText.tabular)),
            const SizedBox(height: 2),
            Text(label, style: GText.callout),
          ]),
      ]),
    );
  }
}

class _ProviderChip extends StatelessWidget {
  final WatchService service;
  const _ProviderChip(this.service);

  @override
  Widget build(BuildContext context) {
    final access = switch (service.access) {
      ProviderAccess.subscription => tr('Подписка'),
      ProviderAccess.free => tr('Бесплатно'),
      ProviderAccess.rent => tr('Аренда'),
      ProviderAccess.buy => tr('Покупка'),
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 18, 8),
      decoration: BoxDecoration(color: GColor.surface, borderRadius: BorderRadius.circular(32)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(width: 46, height: 46, child: RemoteImage(Tmdb.instance.image(service.logoPath, ImageSize.posterSmall))),
        ),
        const SizedBox(width: 12),
        Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(service.name, style: GText.headline.copyWith(fontSize: 15)),
          Text(access, style: GText.caption),
        ]),
      ]),
    );
  }
}

class _MediaTile extends StatelessWidget {
  final Uri? url;
  final String? label;
  final String? caption;
  final VoidCallback? onTap;
  const _MediaTile({required this.url, this.label, this.caption, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      hoverScale: 1.02,
      child: SizedBox(
        width: 320,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(GRadius.l),
          child: Stack(fit: StackFit.expand, children: [
            RemoteImage(url),
            if (label != null) ...[
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00000000), Color(0xB3000000)],
                    stops: [0.45, 1],
                  ),
                ),
              ),
              Positioned(
                left: 12,
                right: 12,
                bottom: 10,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Icon(Icons.play_arrow_rounded, size: 18, color: GColor.onImage),
                    const SizedBox(width: 3),
                    Text(label!, style: GText.headline.copyWith(fontSize: 14)),
                  ]),
                  if (caption != null)
                    Text(caption!, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: GText.caption.copyWith(color: GColor.onImageSecondary)),
                ]),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

class _CastTile extends StatelessWidget {
  final CastMember member;
  const _CastTile(this.member);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 108,
      child: Column(children: [
        ClipOval(
          child: SizedBox(
            width: 88,
            height: 88,
            child: member.profilePath == null
                ? Container(
                    color: GColor.raised,
                    alignment: Alignment.center,
                    child: Text(member.name.isEmpty ? '?' : member.name[0], style: GText.section.copyWith(color: GColor.textSecondary)),
                  )
                : RemoteImage(Tmdb.instance.image(member.profilePath, ImageSize.profile)),
          ),
        ),
        const SizedBox(height: 8),
        Text(member.name, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis,
            style: GText.cardTitle.copyWith(fontSize: 13)),
        if (member.character != null)
          Text(member.character!, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
              style: GText.caption.copyWith(color: GColor.textTertiary)),
      ]),
    );
  }
}

class _SeasonCard extends StatelessWidget {
  final SeasonSummary season;
  final String? fallback;
  final VoidCallback? onTap;
  const _SeasonCard(this.season, {this.fallback, this.onTap});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: GSize.posterSmall,
      child: Pressable(
        onTap: onTap,
        hoverScale: 1.03,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AspectRatio(
          aspectRatio: 2 / 3,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(GRadius.l),
            child: RemoteImage(Tmdb.instance.image(season.posterPath ?? fallback, ImageSize.poster)),
          ),
        ),
        const SizedBox(height: 8),
        Text('${tr('Сезон')} ${season.number}', style: GText.cardTitle),
        Text(plural(season.episodeCount, 'серия', 'серии', 'серий', en: 'episode', enMany: 'episodes'), style: GText.caption.copyWith(color: GColor.textTertiary)),
      ]),
      ),
    );
  }
}

/// A season's episodes: press one to watch it.
class _EpisodesPanel extends StatefulWidget {
  final TitleDetails details;
  final SeasonSummary season;
  const _EpisodesPanel({required this.details, required this.season});

  @override
  State<_EpisodesPanel> createState() => _EpisodesPanelState();
}

class _EpisodesPanelState extends State<_EpisodesPanel> {
  late final Future<List<Episode>> _episodes = Tmdb.instance.season(widget.details.summary.id, widget.season.number);

  @override
  Widget build(BuildContext context) {
    return Panel(
      title: '${tr('Сезон')} ${widget.season.number}',
      width: 720,
      child: FutureBuilder<List<Episode>>(
        future: _episodes,
        builder: (context, snapshot) {
          final episodes = snapshot.data;
          if (episodes == null) {
            return const SizedBox(height: 200, child: Center(child: CircularProgressIndicator(strokeWidth: 2, color: GColor.textSecondary)));
          }
          return Column(children: [
            for (final episode in episodes)
              Hover(builder: (context, hovering) {
                return Pressable(
                  pressedScale: 0.99,
                  onTap: () {
                    Navigator.of(context).pop();
                    final target = EpisodeTarget(widget.season.number, episode.number);
                    final saved = Library.instance.progress(titleKeyOf(widget.details.summary), season: target.season, episode: target.episode);
                    saved?.resumePosition != null
                        ? resumeWatching(context, widget.details, target: target)
                        : watchTitle(context, widget.details, target: target);
                  },
                  child: AnimatedContainer(
                    duration: GMotion.fast,
                    padding: const EdgeInsets.all(8),
                    margin: const EdgeInsets.only(bottom: 4),
                    decoration: BoxDecoration(
                      color: hovering ? GColor.raised : const Color(0x00000000),
                      borderRadius: BorderRadius.circular(GRadius.m),
                    ),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(GRadius.s),
                        child: SizedBox(
                          width: 168,
                          height: 94,
                          child: Stack(fit: StackFit.expand, children: [
                            RemoteImage(Tmdb.instance.image(episode.stillPath, ImageSize.still)),
                            if (hovering)
                              const ColoredBox(
                                color: Color(0x66000000),
                                child: Icon(Icons.play_arrow_rounded, size: 34, color: GColor.onImage),
                              ),
                          ]),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${episode.number}. ${episode.name}', style: GText.headline.copyWith(fontSize: 15), maxLines: 1, overflow: TextOverflow.ellipsis),
                          const SizedBox(height: 4),
                          Text(episode.overview, maxLines: 3, overflow: TextOverflow.ellipsis, style: GText.callout),
                        ]),
                      ),
                    ]),
                  ),
                );
              }),
          ]);
        },
      ),
    );
  }
}

/// The frame's color for the Watch button: the most colorful average of a
/// tiny copy of the backdrop, lifted to a soft pastel so the dark label
/// still reads.
Future<Color?> frameTint(Uri url) async {
  try {
    final provider = ResizeImage(NetworkImage(url.toString()), width: 32, height: 18);
    final stream = provider.resolve(ImageConfiguration.empty);
    final completer = Completer<ui.Image>();
    late final ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      if (!completer.isCompleted) completer.complete(info.image);
      stream.removeListener(listener);
    }, onError: (error, _) {
      if (!completer.isCompleted) completer.completeError(error);
      stream.removeListener(listener);
    });
    stream.addListener(listener);
    final image = await completer.future.timeout(const Duration(seconds: 10));
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return null;
    double r = 0, g = 0, b = 0, total = 0;
    for (var i = 0; i < data.lengthInBytes; i += 4) {
      final pr = data.getUint8(i) / 255, pg = data.getUint8(i + 1) / 255, pb = data.getUint8(i + 2) / 255;
      final maxC = math.max(pr, math.max(pg, pb)), minC = math.min(pr, math.min(pg, pb));
      final saturation = maxC == 0 ? 0.0 : (maxC - minC) / maxC;
      // Colorful and not too dark pixels count most.
      final weight = saturation * saturation * maxC + 0.02;
      r += pr * weight;
      g += pg * weight;
      b += pb * weight;
      total += weight;
    }
    if (total == 0) return null;
    final hsl = HSLColor.fromColor(Color.fromARGB(255, (r / total * 255).round(), (g / total * 255).round(), (b / total * 255).round()));
    if (hsl.saturation < 0.12) return null;
    return hsl.withSaturation(math.min(0.55, hsl.saturation)).withLightness(0.78).toColor();
  } catch (_) {
    return null;
  }
}
