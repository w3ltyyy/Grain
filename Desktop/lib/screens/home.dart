import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/l10n.dart';
import '../data/models.dart';
import '../data/tmdb.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import '../library/library.dart';
import 'shell.dart';
import 'watch.dart';

enum HomeKind { all, movies, shows }

/// Home: the showcase of the week's trends, then shelves.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _tmdb = Tmdb.instance;
  late Future<List<MediaSummary>> _showcase = _tmdb.trendingWeek();
  HomeKind _kind = HomeKind.all;
  int _reload = 0;

  void _retry() => setState(() {
        _showcase = _tmdb.trendingWeek();
        _reload++;
      });

  final _library = Library.instance;

  @override
  void initState() {
    super.initState();
    _library.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _library.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final open = Shell.of(context).openTitle;
    return FutureBuilder<List<MediaSummary>>(
      future: _showcase,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return EmptyState(
            icon: Icons.cloud_off_rounded,
            title: tr('Каталог не отвечает'),
            message: tr('Проверьте интернет и попробуйте ещё раз'),
            action: tr('Повторить'),
            onAction: _retry,
          );
        }
        final items = (snapshot.data ?? const <MediaSummary>[])
            .where((m) => m.backdropPath != null)
            .take(6)
            .toList();
        return ListView(
          key: ValueKey(_reload),
          padding: const EdgeInsets.only(bottom: 110),
          children: [
            Showcase(items: items, onOpen: open),
            const SizedBox(height: GSpace.xl),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: GSpace.gutter),
              child: Row(children: [
                GSegmented<HomeKind>(
                  options: [
                    (HomeKind.all, tr('Всё')),
                    (HomeKind.movies, tr('Фильмы')),
                    (HomeKind.shows, tr('Сериалы')),
                  ],
                  value: _kind,
                  onChanged: (kind) => setState(() => _kind = kind),
                ),
                const Spacer(),
                GButton(
                  tr('Фильтры'),
                  icon: Icons.tune_rounded,
                  variant: GButtonVariant.glass,
                  size: GButtonSize.medium,
                  onTap: () => showToast(context, tr('Скоро')),
                ),
              ]),
            ),
            const SizedBox(height: GSpace.xxl),
            ..._sections(open),
          ],
        );
      },
    );
  }

  List<Widget> _sections(void Function(MediaSummary) open) {
    final gap = const SizedBox(height: GSpace.section);
    final kind = _kind;
    bool fits(MediaSummary item) =>
        kind == HomeKind.all || (kind == HomeKind.movies) == (item.kind == MediaKind.movie);
    final continuing = _library.continueWatching().where((c) => fits(c.progress.item)).toList();
    final later = _library.watchlist.where(fits).toList();
    final rows = <Widget>[
      if (continuing.isNotEmpty) ...[
        Shelf(
          title: tr('Продолжить просмотр'),
          height: ContinueCard.height,
          itemCount: continuing.length,
          itemBuilder: (context, i) => ContinueCard(item: continuing[i], onOpen: open),
        ),
        gap,
      ],
      if (later.isNotEmpty) ...[
        Shelf(
          title: tr('Буду смотреть'),
          height: PosterCard.heightFor(GSize.poster),
          itemCount: later.length,
          itemBuilder: (context, i) => PosterCard(item: later[i], onTap: () => open(later[i]), showKind: false),
        ),
        gap,
      ],
      _TopTen(kind: kind, onOpen: open, key: ValueKey('top-$kind')),
      gap,
      if (kind != HomeKind.shows) ...[
        _FeedShelf(title: tr('Популярные фильмы'), load: _tmdb.popularMovies, onOpen: open),
        gap,
      ],
      if (kind != HomeKind.movies) ...[
        _FeedShelf(title: tr('Популярные сериалы'), load: _tmdb.popularShows, onOpen: open),
        gap,
      ],
      _GenreRow(kind: kind, key: ValueKey('genres-$kind')),
      gap,
      if (kind != HomeKind.shows) ...[
        _FeedShelf(title: tr('Сейчас в кино'), load: _tmdb.nowPlaying, onOpen: open),
        gap,
        _FeedShelf(title: tr('Лучшие фильмы всех времён'), load: _tmdb.topMovies, onOpen: open),
        gap,
      ],
      if (kind != HomeKind.movies) ...[
        _FeedShelf(title: tr('Сейчас выходят'), load: _tmdb.airing, onOpen: open),
        gap,
        _FeedShelf(title: tr('Лучшие сериалы'), load: _tmdb.topShows, onOpen: open),
      ],
    ];
    return rows;
  }
}

// MARK: - Showcase

/// The showcase at the top, like Apple TV: a full-width frame slowly drifts
/// (Ken Burns), the next one dissolves over it. The movie's logo replaces the
/// title when TMDB has one. Story-like segments show how many frames there
/// are and when this one changes. Arrows appear at the edges under the mouse.
class Showcase extends StatefulWidget {
  final List<MediaSummary> items;
  final void Function(MediaSummary) onOpen;
  const Showcase({super.key, required this.items, required this.onOpen});

  @override
  State<Showcase> createState() => _ShowcaseState();
}

class _ShowcaseState extends State<Showcase> with SingleTickerProviderStateMixin {
  static const dwell = Duration(seconds: 8);
  static const anchors = [
    Alignment.topLeft, Alignment.bottomRight, Alignment.center, Alignment.topRight, Alignment.bottomLeft,
  ];

  late final AnimationController _clock = AnimationController(vsync: this, duration: dwell)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed) _step(1);
    });
  int _index = 0;
  bool _forward = true;
  bool _hover = false;
  final _logos = <String, String?>{};

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(covariant Showcase old) {
    super.didUpdateWidget(old);
    if (old.items.length != widget.items.length) _prepare();
  }

  void _prepare() {
    if (widget.items.isEmpty) return;
    _clock.forward(from: 0);
    for (final item in widget.items) {
      if (_logos.containsKey(item.key)) continue;
      Tmdb.instance.logo(item).then((path) {
        if (!mounted) return;
        setState(() => _logos[item.key] = path);
        final url = Tmdb.instance.image(path, ImageSize.posterLarge);
        if (url != null) precacheImage(NetworkImage(url.toString()), context);
      });
      final backdrop = Tmdb.instance.image(item.backdropPath, ImageSize.backdropLarge);
      if (backdrop != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) precacheImage(NetworkImage(backdrop.toString()), context);
        });
      }
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  void _step(int delta) => _go((_index + delta + widget.items.length) % widget.items.length, forward: delta > 0);

  void _go(int position, {bool? forward}) {
    if (widget.items.isEmpty || position == _index) {
      _clock.forward(from: 0);
      return;
    }
    setState(() {
      _forward = forward ?? position > _index;
      _index = position;
    });
    _clock.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final height = math.max(520.0, math.min(680.0, MediaQuery.sizeOf(context).height * 0.74));
    final items = widget.items;
    if (items.isEmpty) {
      return SizedBox(height: height, child: const ColoredBox(color: GColor.ground));
    }
    final item = items[_index.clamp(0, items.length - 1)];
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: SizedBox(
        height: height,
        child: Stack(fit: StackFit.expand, children: [
          AnimatedSwitcher(
            duration: GMotion.slow,
            switchInCurve: Curves.easeInOut,
            switchOutCurve: Curves.easeInOut,
            layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
            child: KenBurns(
              key: ValueKey(item.key),
              url: Tmdb.instance.image(item.backdropPath, ImageSize.backdropLarge),
              anchor: anchors[_index % anchors.length],
            ),
          ),
          const _ShowcaseScrim(),
          Positioned(
            left: 48,
            right: 48,
            bottom: 56,
            child: Align(
              alignment: Alignment.bottomLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 580),
                child: _caption(item),
              ),
            ),
          ),
          _arrow(Alignment.centerLeft, Icons.chevron_left_rounded, -1, tr('Предыдущий')),
          _arrow(Alignment.centerRight, Icons.chevron_right_rounded, 1, tr('Следующий')),
        ]),
      ),
    );
  }

  Widget _caption(MediaSummary item) {
    final logo = _logos[item.key];
    final eyebrow = '${kindLabel(item.kind)} · №${_index + 1} ${tr('в трендах недели')}';
    final info = Column(
      key: ValueKey(item.key),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(eyebrow, style: GText.eyebrow),
        const SizedBox(height: GSpace.m),
        if (logo != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420, maxHeight: 140),
            child: Image.network(
              Tmdb.instance.image(logo, ImageSize.posterLarge).toString(),
              alignment: Alignment.bottomLeft,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => _titleText(item.title),
            ),
          )
        else
          _titleText(item.title),
        const SizedBox(height: GSpace.m),
        _MetaRow(item),
        if (item.overview.isNotEmpty) ...[
          const SizedBox(height: GSpace.m),
          Text(
            item.overview,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: GText.body.copyWith(fontSize: 14.5, color: GColor.onImage.withValues(alpha: 0.66)),
          ),
        ],
      ],
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      AnimatedSwitcher(
        duration: GMotion.gentle,
        switchInCurve: GMotion.emphasized,
        layoutBuilder: (current, previous) => Stack(alignment: Alignment.bottomLeft, children: [...previous, ?current]),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween(begin: Offset(_forward ? 0.04 : -0.04, 0), end: Offset.zero).animate(animation),
            child: child,
          ),
        ),
        child: info,
      ),
      const SizedBox(height: GSpace.l),
      Row(children: [
        GButton(tr('Смотреть'), icon: Icons.play_arrow_rounded, onTap: () => widget.onOpen(item)),
        const SizedBox(width: GSpace.s),
        GButton(tr('Подробнее'), variant: GButtonVariant.plain, onTap: () => widget.onOpen(item)),
        const SizedBox(width: GSpace.xs),
        Pressable(
          onTap: () {
            final added = Library.instance.toggleWatchlist(item);
            setState(() {});
            showToast(context, added ? tr('Добавлено в «Буду смотреть»') : tr('Убрано из «Буду смотреть»'));
          },
          tooltip: Library.instance.inWatchlist(item) ? tr('Убрать из «Буду смотреть»') : tr('Буду смотреть'),
          pressedScale: 0.88,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Icon(Library.instance.inWatchlist(item) ? Icons.check_rounded : Icons.add_rounded, size: 26, color: GColor.onImage),
          ),
        ),
      ]),
      const SizedBox(height: GSpace.l),
      _segments(),
    ]);
  }

  Widget _titleText(String title) => Text(
        title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: GText.display.copyWith(
          fontSize: 54,
          shadows: const [Shadow(color: Color(0x59000000), blurRadius: 12, offset: Offset(0, 4))],
        ),
      );

  Widget _segments() {
    return Row(children: [
      for (var i = 0; i < widget.items.length; i++)
        Pressable(
          onTap: () => _go(i),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2.5),
            child: AnimatedContainer(
              duration: GMotion.base,
              curve: GMotion.emphasized,
              width: i == _index ? 34 : 18,
              height: 4,
              decoration: BoxDecoration(color: const Color(0x3DFFFFFF), borderRadius: BorderRadius.circular(2)),
              child: i < _index
                  ? const DecoratedBox(decoration: BoxDecoration(color: Color(0xFFFFFFFF), borderRadius: BorderRadius.all(Radius.circular(2))))
                  : i == _index
                      ? AnimatedBuilder(
                          animation: _clock,
                          builder: (_, _) => FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: _clock.value,
                            child: const DecoratedBox(
                              decoration: BoxDecoration(color: Color(0xFFFFFFFF), borderRadius: BorderRadius.all(Radius.circular(2))),
                            ),
                          ),
                        )
                      : null,
            ),
          ),
        ),
    ]);
  }

  Widget _arrow(Alignment alignment, IconData icon, int delta, String tip) {
    return Align(
      alignment: alignment,
      child: Padding(
        padding: const EdgeInsets.only(left: GSpace.l, right: GSpace.l, bottom: 40),
        child: AnimatedOpacity(
          opacity: _hover ? 1 : 0,
          duration: GMotion.base,
          child: IgnorePointer(
            ignoring: !_hover,
            child: GIconButton(icon, tooltip: tip, onTap: () => _step(delta)),
          ),
        ),
      ),
    );
  }
}

class _ShowcaseScrim extends StatelessWidget {
  const _ShowcaseScrim();

  @override
  Widget build(BuildContext context) {
    return const IgnorePointer(
      child: Stack(fit: StackFit.expand, children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0x8C000000), Color(0x00000000), Color(0x00000000),
                Color(0x8C000000), Color(0xE6000000), Color(0xFF000000), GColor.ground,
              ],
              stops: [0, 0.2, 0.36, 0.62, 0.86, 0.93, 1],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xB3000000), Color(0x40000000), Color(0x00000000)],
              stops: [0, 0.45, 0.7],
            ),
          ),
        ),
      ]),
    );
  }
}

/// Rating · year · two genres.
class _MetaRow extends StatelessWidget {
  final MediaSummary item;
  const _MetaRow(this.item);

  @override
  Widget build(BuildContext context) {
    final style = GText.body.copyWith(
      fontSize: 13.5, fontWeight: FontWeight.w500, color: GColor.onImage.withValues(alpha: 0.88),
      fontFeatures: GText.tabular,
    );
    final genres = item.genreIds.map(genreLabel).whereType<String>().take(2).join(', ');
    final parts = <Widget>[
      if (item.voteAverage > 0)
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.star_rounded, size: 15, color: item.voteAverage >= 7.5 ? GColor.positive : GColor.onImage),
          const SizedBox(width: 3),
          Text(item.voteAverage.toStringAsFixed(1),
              style: style.copyWith(color: item.voteAverage >= 7.5 ? GColor.positive : null)),
        ]),
      if (item.year != null) Text('${item.year}', style: style),
      if (genres.isNotEmpty) Text(genres, style: style),
    ];
    return Row(children: [
      for (var i = 0; i < parts.length; i++) ...[
        if (i > 0)
          Container(
            width: 3, height: 3, margin: const EdgeInsets.symmetric(horizontal: 7),
            decoration: BoxDecoration(color: GColor.onImage.withValues(alpha: 0.45), shape: BoxShape.circle),
          ),
        parts[i],
      ],
    ]);
  }
}

/// A frame that slowly zooms towards one of its corners.
class KenBurns extends StatefulWidget {
  final Uri? url;
  final Alignment anchor;
  const KenBurns({super.key, required this.url, required this.anchor});

  @override
  State<KenBurns> createState() => _KenBurnsState();
}

class _KenBurnsState extends State<KenBurns> with SingleTickerProviderStateMixin {
  late final AnimationController _drift = AnimationController(vsync: this, duration: const Duration(seconds: 16))
    ..forward();

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedBuilder(
        animation: _drift,
        builder: (_, child) => Transform.scale(
          scale: 1.02 + 0.10 * _drift.value,
          alignment: widget.anchor,
          child: child,
        ),
        child: RemoteImage(widget.url, placeholder: GColor.ground),
      ),
    );
  }
}

// MARK: - Shelves

class _FeedShelf extends StatefulWidget {
  final String title;
  final Future<List<MediaSummary>> Function() load;
  final void Function(MediaSummary) onOpen;
  const _FeedShelf({required this.title, required this.load, required this.onOpen});

  @override
  State<_FeedShelf> createState() => _FeedShelfState();
}

class _FeedShelfState extends State<_FeedShelf> {
  late final Future<List<MediaSummary>> _items = widget.load();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<MediaSummary>>(
      future: _items,
      builder: (context, snapshot) {
        final items = snapshot.data ?? const [];
        if (snapshot.connectionState == ConnectionState.done && items.isEmpty) return const SizedBox.shrink();
        return Shelf(
          title: widget.title,
          height: PosterCard.heightFor(GSize.poster),
          itemCount: items.isEmpty ? 8 : items.length,
          itemBuilder: (context, i) => items.isEmpty
              ? const _PosterSkeleton()
              : PosterCard(item: items[i], onTap: () => widget.onOpen(items[i]), showKind: false),
        );
      },
    );
  }
}

class _PosterSkeleton extends StatelessWidget {
  const _PosterSkeleton();
  @override
  Widget build(BuildContext context) => SizedBox(
        width: GSize.poster,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AspectRatio(
            aspectRatio: 2 / 3,
            child: DecoratedBox(
              decoration: BoxDecoration(color: GColor.surface, borderRadius: BorderRadius.circular(GRadius.l)),
            ),
          ),
        ]),
      );
}

class _TopTen extends StatefulWidget {
  final HomeKind kind;
  final void Function(MediaSummary) onOpen;
  const _TopTen({super.key, required this.kind, required this.onOpen});

  @override
  State<_TopTen> createState() => _TopTenState();
}

class _TopTenState extends State<_TopTen> {
  late final Future<List<MediaSummary>> _items = Tmdb.instance.trendingToday().then((items) => items
      .where((m) => switch (widget.kind) {
            HomeKind.all => true,
            HomeKind.movies => m.kind == MediaKind.movie,
            HomeKind.shows => m.kind == MediaKind.tv,
          })
      .take(10)
      .toList());

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<MediaSummary>>(
      future: _items,
      builder: (context, snapshot) {
        final items = snapshot.data ?? const [];
        if (items.isEmpty) return SizedBox(height: RankedCard.height + 40);
        return Shelf(
          title: tr('Топ-10 сегодня'),
          height: RankedCard.height,
          spacing: GSpace.xl,
          itemCount: items.length,
          itemBuilder: (context, i) => RankedCard(item: items[i], rank: i + 1, onTap: () => widget.onOpen(items[i])),
        );
      },
    );
  }
}

/// Home genres. Movies and series have different genre ids in TMDB, and
/// series have no horror at all.
class GenreChoice {
  final String name;
  final IconData icon;
  final int? movieId;
  final int? showId;
  final Color tint;
  const GenreChoice(this.name, this.icon, this.movieId, this.showId, this.tint);

  /// A getter: names follow the interface language when it changes.
  static List<GenreChoice> get all => [
    GenreChoice(tr('Боевики'), Icons.local_fire_department_rounded, 28, 10759, const Color(0xFFF43F5E)),
    GenreChoice(tr('Комедии'), Icons.sentiment_very_satisfied_rounded, 35, 35, const Color(0xFFF59E0B)),
    GenreChoice(tr('Фантастика'), Icons.auto_awesome_rounded, 878, 10765, const Color(0xFF8A5CF6)),
    GenreChoice(tr('Ужасы'), Icons.nightlight_round, 27, null, const Color(0xFF64748B)),
    GenreChoice(tr('Триллеры'), Icons.visibility_rounded, 53, 9648, const Color(0xFF0EA5E9)),
    GenreChoice(tr('Драмы'), Icons.theater_comedy_rounded, 18, 18, const Color(0xFFEC4899)),
    GenreChoice(tr('Мультфильмы'), Icons.auto_fix_high_rounded, 16, 16, const Color(0xFF22C55E)),
    GenreChoice(tr('Криминал'), Icons.search_rounded, 80, 80, const Color(0xFF94A3B8)),
    GenreChoice(tr('Мелодрамы'), Icons.favorite_rounded, 10749, null, const Color(0xFFFB7185)),
    GenreChoice(tr('Приключения'), Icons.map_rounded, 12, 10759, const Color(0xFF14B8A6)),
    GenreChoice(tr('Документальное'), Icons.public_rounded, 99, 99, const Color(0xFF84CC16)),
  ];

  /// The genre id for a kind; if the kind has no such genre — the other one.
  (MediaKind, int)? idFor(HomeKind kind) {
    if (kind == HomeKind.shows && showId != null) return (MediaKind.tv, showId!);
    if (kind == HomeKind.shows) return null;
    if (movieId != null) return (MediaKind.movie, movieId!);
    return showId == null ? null : (MediaKind.tv, showId!);
  }
}

/// Backdrops for genre tiles: a frame from the genre's popular titles. One
/// title fits several genres, so each tile takes the first frame no earlier
/// tile has used — "Action" and "Sci-Fi" should not show the same shot.
final _genreFrames = <HomeKind, Future<Map<String, String?>>>{};

Future<Map<String, String?>> genreFrames(HomeKind kind) => _genreFrames.putIfAbsent(kind, () async {
      final genres = GenreChoice.all.where((g) => g.idFor(kind) != null).toList();
      final lists = await Future.wait(genres.map((g) {
        final (mediaKind, id) = g.idFor(kind)!;
        return Tmdb.instance.discover(mediaKind, id).catchError((_) => <MediaSummary>[]);
      }));
      final used = <String>{};
      final frames = <String, String?>{};
      for (var i = 0; i < genres.length; i++) {
        final pick = lists[i].where((m) => m.backdropPath != null).where((m) => used.add(m.key)).firstOrNull;
        frames[genres[i].name] = pick?.backdropPath;
      }
      return frames;
    });

class _GenreRow extends StatelessWidget {
  final HomeKind kind;
  const _GenreRow({super.key, required this.kind});

  @override
  Widget build(BuildContext context) {
    final genres = GenreChoice.all.where((g) => g.idFor(kind) != null).toList();
    return Shelf(
      title: tr('Жанры'),
      height: 250 * 9 / 16,
      itemCount: genres.length,
      itemBuilder: (context, i) {
        final genre = genres[i];
        return FutureBuilder<Map<String, String?>>(
          future: genreFrames(kind),
          builder: (context, snapshot) => GenreTile(
            name: genre.name,
            icon: genre.icon,
            tint: genre.tint,
            backdropPath: snapshot.data?[genre.name],
            onTap: () => showToast(context, genre.name),
          ),
        );
      },
    );
  }
}

/// Keeps a value alive between rebuilds.
class Debouncer {
  final Duration delay;
  Timer? _timer;
  Debouncer(this.delay);
  void run(void Function() action) {
    _timer?.cancel();
    _timer = Timer(delay, action);
  }

  void cancel() => _timer?.cancel();
}

/// A wide frame with a progress line: press it and playback resumes.
class ContinueCard extends StatefulWidget {
  static const width = 320.0;
  static const height = width * 9 / 16 + 54;

  final ContinueItem item;
  final void Function(MediaSummary) onOpen;
  const ContinueCard({super.key, required this.item, required this.onOpen});

  @override
  State<ContinueCard> createState() => _ContinueCardState();
}

class _ContinueCardState extends State<ContinueCard> {
  bool _opening = false;

  WatchProgress get progress => widget.item.progress;

  Future<void> _play() async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final details = await Tmdb.instance.details(progress.item);
      if (!mounted) return;
      await startWatching(context, details, target: nextTarget(details));
    } catch (_) {
      if (mounted) widget.onOpen(progress.item);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  String get _subtitle {
    final item = widget.item;
    if (item.isNext) return '${tr('Следующая серия')} · S${item.nextSeason} E${item.nextEpisode}';
    final minutes = (progress.remaining / 60).ceil();
    final left = tr('Осталось %s').replaceAll('%s', '$minutes ${tr('мин')}');
    return progress.isSeries ? 'S${progress.season} E${progress.episode} · $left' : left;
  }

  @override
  Widget build(BuildContext context) {
    final item = progress.item;
    return Hover(builder: (context, hovering) {
      return SizedBox(
        width: ContinueCard.width,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Pressable(
            onTap: _play,
            hoverScale: 1.02,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(GRadius.m),
              child: SizedBox(
                width: ContinueCard.width,
                height: ContinueCard.width * 9 / 16,
                child: Stack(fit: StackFit.expand, children: [
                  RemoteImage(Tmdb.instance.image(item.backdropPath ?? item.posterPath, ImageSize.backdrop)),
                  AnimatedOpacity(
                    opacity: hovering || _opening ? 1 : 0,
                    duration: GMotion.fast,
                    child: ColoredBox(
                      color: const Color(0x66000000),
                      child: Center(
                        child: _opening
                            ? const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5, color: GColor.onImage))
                            : const Icon(Icons.play_arrow_rounded, size: 46, color: GColor.onImage),
                      ),
                    ),
                  ),
                  if (!widget.item.isNext)
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: 10,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: progress.fraction,
                          minHeight: 4,
                          color: GColor.onImage,
                          backgroundColor: const Color(0x4DFFFFFF),
                        ),
                      ),
                    ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: AnimatedOpacity(
                      opacity: hovering ? 1 : 0,
                      duration: GMotion.fast,
                      child: GIconButton(
                        Icons.close_rounded,
                        size: 30,
                        tooltip: tr('Убрать из «Продолжить просмотр»'),
                        onTap: () => Library.instance.removeTitle(progress.titleKey),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Pressable(
            onTap: () => widget.onOpen(item),
            child: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: GText.headline.copyWith(fontSize: 15)),
          ),
          const SizedBox(height: 2),
          Text(_subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: GText.caption),
        ]),
      );
    });
  }
}
