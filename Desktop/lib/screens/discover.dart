import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../core/l10n.dart';
import '../data/models.dart';
import '../data/tmdb.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'home.dart';
import 'settings.dart';
import 'shell.dart';

// Home's discovery pieces, like Grain for Mac: moods, filters with results
// in place of the shelves, wide shelves, the film of the evening, the
// roulette and full lists behind "All".

// MARK: - Filter

enum DiscoverSort { popular, rating, newest }

/// Conditions of a selection (GrainMetadata/DiscoverFilter.swift).
class DiscoverFilter {
  final List<(int?, int?)> genres;
  final (int, int)? years;
  final double? minRating;
  final String? country;
  final DiscoverSort sort;
  final int? minVotes;

  const DiscoverFilter({this.genres = const [], this.years, this.minRating, this.country, this.sort = DiscoverSort.popular, this.minVotes});

  bool get isEmpty => genres.isEmpty && years == null && minRating == null && country == null && sort == DiscoverSort.popular;

  int get activeCount =>
      (genres.isEmpty ? 0 : 1) + (years == null ? 0 : 1) + (minRating == null ? 0 : 1) + (country == null ? 0 : 1) + (sort == DiscoverSort.popular ? 0 : 1);

  List<int> idsFor(MediaKind kind) => [for (final g in genres) ?(kind == MediaKind.movie ? g.$1 : g.$2)];

  bool appliesTo(MediaKind kind) => genres.isEmpty || idsFor(kind).isNotEmpty;

  DiscoverFilter copyWith({
    List<(int?, int?)>? genres,
    (int, int)? years,
    bool clearYears = false,
    double? minRating,
    bool clearRating = false,
    String? country,
    bool clearCountry = false,
    DiscoverSort? sort,
  }) =>
      DiscoverFilter(
        genres: genres ?? this.genres,
        years: clearYears ? null : (years ?? this.years),
        minRating: clearRating ? null : (minRating ?? this.minRating),
        country: clearCountry ? null : (country ?? this.country),
        sort: sort ?? this.sort,
        minVotes: minVotes,
      );

  Map<String, String> query(MediaKind kind, int page) {
    final dateKey = kind == MediaKind.movie ? 'primary_release_date' : 'first_air_date';
    final ids = idsFor(kind).toSet().toList()..sort();
    String? latest = years == null ? null : '${years!.$2}-12-31';
    if (sort == DiscoverSort.newest) {
      final today = DateTime.now().toUtc().toIso8601String().substring(0, 10);
      latest = latest == null || today.compareTo(latest) < 0 ? today : latest;
    }
    final base = sort == DiscoverSort.rating ? 500 : sort == DiscoverSort.newest ? 30 : 100;
    return {
      // "|" — any of the genres: comedies or romances, not the rare overlap.
      if (ids.isNotEmpty) 'with_genres': ids.join('|'),
      if (years != null) '$dateKey.gte': '${years!.$1}-01-01',
      '$dateKey.lte': ?latest,
      if (minRating != null) 'vote_average.gte': minRating!.toStringAsFixed(1),
      'with_origin_country': ?country,
      'sort_by': switch (sort) {
        DiscoverSort.popular => 'popularity.desc',
        DiscoverSort.rating => 'vote_average.desc',
        DiscoverSort.newest => '$dateKey.desc',
      },
      'vote_count.gte': '${minVotes ?? (country == null ? base : base ~/ 4)}',
      'page': '$page',
    };
  }

  @override
  bool operator ==(Object other) =>
      other is DiscoverFilter &&
      '${other.genres}' == '$genres' &&
      other.years == years &&
      other.minRating == minRating &&
      other.country == country &&
      other.sort == sort &&
      other.minVotes == minVotes;

  @override
  int get hashCode => Object.hash('$genres', years, minRating, country, sort, minVotes);
}

Future<List<MediaSummary>> discoverFiltered(MediaKind kind, DiscoverFilter filter, {int page = 1}) async {
  if (!filter.appliesTo(kind)) return [];
  return Tmdb.instance.discoverQuery(kind, filter.query(kind, page));
}

List<MediaKind> kindsOf(HomeKind kind) => switch (kind) {
      HomeKind.all => const [MediaKind.movie, MediaKind.tv],
      HomeKind.movies => const [MediaKind.movie],
      HomeKind.shows => const [MediaKind.tv],
    };

/// Movies and shows by turns, so neither crowds the other out.
List<MediaSummary> interleave(List<List<MediaSummary>> lists) {
  final merged = <MediaSummary>[];
  final longest = lists.fold<int>(0, (m, l) => math.max(m, l.length));
  for (var i = 0; i < longest; i++) {
    for (final list in lists) {
      if (i < list.length) merged.add(list[i]);
    }
  }
  return merged;
}

// MARK: - Moods

class Mood {
  final String name;
  final IconData icon;
  final Color tint;
  final DiscoverFilter filter;
  const Mood(this.name, this.icon, this.tint, this.filter);

  static List<Mood> get all => [
        Mood(tr('Уютный вечер'), Icons.weekend_rounded, const Color(0xFFF97316),
            const DiscoverFilter(genres: [(35, 35), (10749, null), (10751, 10751)], minRating: 6.5)),
        Mood(tr('Адреналин'), Icons.bolt_rounded, const Color(0xFFEF4444), const DiscoverFilter(genres: [(28, 10759), (53, null)], minRating: 6.5)),
        Mood(tr('Мозговынос'), Icons.psychology_rounded, const Color(0xFF6366F1), const DiscoverFilter(genres: [(878, 10765), (9648, 9648)], minRating: 7)),
        Mood(tr('Шедевры'), Icons.workspace_premium_rounded, const Color(0xFFFACC15),
            const DiscoverFilter(minRating: 8, sort: DiscoverSort.rating, minVotes: 3000)),
        Mood(tr('Страшно'), Icons.nights_stay_rounded, const Color(0xFF334155), const DiscoverFilter(genres: [(27, null)], minRating: 6)),
        Mood(tr('Корейская волна'), Icons.auto_awesome_rounded, const Color(0xFFF472B6), const DiscoverFilter(minRating: 7, country: 'KR')),
        Mood(tr('Аниме'), Icons.auto_fix_high_rounded, const Color(0xFFD946EF),
            const DiscoverFilter(genres: [(16, 16)], minRating: 7.5, country: 'JP')),
        Mood(tr('Наше кино'), Icons.movie_filter_rounded, const Color(0xFF2563EB), const DiscoverFilter(minRating: 6.5, country: 'RU')),
        Mood(tr('Ностальгия 90-х'), Icons.tv_rounded, const Color(0xFF14B8A6), const DiscoverFilter(years: (1990, 1999), minRating: 7)),
      ];
}

final _moodFrames = <String, Future<String?>>{};

/// A frame for a tile: the first result's backdrop, not repeated.
Future<String?> moodFrame(Mood mood) => _moodFrames.putIfAbsent(mood.name, () async {
      try {
        final items = await discoverFiltered(MediaKind.movie, mood.filter);
        return items.where((m) => m.backdropPath != null).skip(mood.name.length % 3).firstOrNull?.backdropPath;
      } catch (_) {
        return null;
      }
    });

class MoodRow extends StatelessWidget {
  final String? selected;
  final void Function(Mood) onSelect;
  const MoodRow({super.key, this.selected, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final moods = Mood.all;
    return Shelf(
      title: tr('Под настроение'),
      height: 250 * 9 / 16,
      spacing: GSpace.m,
      itemCount: moods.length,
      itemBuilder: (context, i) => FutureBuilder<String?>(
        future: moodFrame(moods[i]),
        builder: (context, snapshot) => GenreTile(
          name: moods[i].name,
          icon: moods[i].icon,
          tint: moods[i].tint,
          backdropPath: snapshot.data,
          onTap: () => onSelect(moods[i]),
        ),
      ),
    );
  }
}

// MARK: - Switcher

class KindSwitcher extends StatelessWidget {
  final HomeKind kind;
  final ValueChanged<HomeKind> onKind;
  final int activeFilters;
  final VoidCallback onFilters;
  const KindSwitcher({super.key, required this.kind, required this.onKind, required this.activeFilters, required this.onFilters});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: GSpace.gutter),
      child: Row(children: [
        GSegmented<HomeKind>(
          options: [(HomeKind.all, tr('Всё')), (HomeKind.movies, tr('Фильмы')), (HomeKind.shows, tr('Сериалы'))],
          value: kind,
          onChanged: onKind,
        ),
        const Spacer(),
        GButton(
          activeFilters > 0 ? '${tr('Фильтры')} · $activeFilters' : tr('Фильтры'),
          icon: Icons.tune_rounded,
          variant: activeFilters > 0 ? GButtonVariant.primary : GButtonVariant.glass,
          size: GButtonSize.medium,
          onTap: onFilters,
        ),
      ]),
    );
  }
}

// MARK: - Wide shelf

/// Wide frames instead of posters: what is airing now, what is in cinemas.
class WideShelf extends StatelessWidget {
  final String title;
  final List<MediaSummary> items;
  final VoidCallback? onAll;
  const WideShelf({super.key, required this.title, required this.items, this.onAll});

  static const width = 300.0;

  @override
  Widget build(BuildContext context) {
    final open = Shell.of(context).openTitle;
    return Shelf(
      title: title,
      onAll: onAll,
      height: width * 9 / 16 + 52,
      itemCount: items.length,
      itemBuilder: (context, i) {
        final item = items[i];
        return SizedBox(
          width: width,
          child: Pressable(
            onTap: () => open(item),
            hoverScale: 1.02,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(GRadius.m),
                child: SizedBox(
                  width: width,
                  height: width * 9 / 16,
                  child: Stack(fit: StackFit.expand, children: [
                    RemoteImage(Tmdb.instance.image(item.backdropPath, ImageSize.backdrop)),
                    if (item.voteAverage > 0) Positioned(left: 8, bottom: 8, child: RatingBadge(item.voteAverage)),
                  ]),
                ),
              ),
              const SizedBox(height: 8),
              Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: GText.headline.copyWith(fontSize: 14.5)),
              Text(metaLine(item, withKind: false), maxLines: 1, overflow: TextOverflow.ellipsis, style: GText.caption),
            ]),
          ),
        );
      },
    );
  }
}

/// "2026 · Фантастика · Боевик".
String metaLine(MediaSummary item, {bool withKind = true}) {
  final genres = item.genreIds.map(genreLabel).whereType<String>().take(2);
  return [
    if (withKind && item.kind == MediaKind.tv) tr('Сериал'),
    if (item.year != null) '${item.year}',
    ...genres,
  ].join(' · ');
}

// MARK: - Film of the evening

class SpotlightCard extends StatefulWidget {
  final MediaSummary item;
  const SpotlightCard({super.key, required this.item});

  /// Changes once a day, not on every visit: otherwise it looks random.
  static MediaSummary? pick(List<MediaSummary> items) {
    final candidates = items.where((m) => m.backdropPath != null && m.overview.isNotEmpty).toList();
    if (candidates.isEmpty) return null;
    // Swift's ordinality of the day in the era: the same film on every device.
    final now = DateTime.now();
    final day = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(1)).inDays + 1;
    return candidates[day % candidates.length];
  }

  @override
  State<SpotlightCard> createState() => _SpotlightCardState();
}

class _SpotlightCardState extends State<SpotlightCard> {
  late final Future<String?> _logo = Tmdb.instance.logo(widget.item).catchError((_) => null);

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final open = Shell.of(context).openTitle;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: GSpace.gutter),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Фильм вечера'), style: GText.section),
        const SizedBox(height: GSpace.m),
        Pressable(
          onTap: () => open(item),
          pressedScale: 0.99,
          child: Container(
            height: 380,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(GRadius.xl), border: Border.all(color: GColor.hairline)),
            clipBehavior: Clip.antiAlias,
            child: Stack(fit: StackFit.expand, children: [
              RemoteImage(Tmdb.instance.image(item.backdropPath, ImageSize.backdropLarge)),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [Color(0xE6000000), Color(0x80000000), Color(0x00000000)],
                    stops: [0, 0.45, 0.8],
                  ),
                ),
              ),
              Positioned(
                left: 28,
                bottom: 28,
                width: 440,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  FutureBuilder<String?>(
                    future: _logo,
                    builder: (context, snapshot) => snapshot.data == null
                        ? Text(item.title, maxLines: 2, style: GText.title.copyWith(fontSize: 34, color: GColor.onImage))
                        : SizedBox(
                            height: 90,
                            width: 300,
                            child: Align(
                              alignment: Alignment.bottomLeft,
                              child: Image.network(Tmdb.instance.image(snapshot.data, ImageSize.posterLarge).toString(), fit: BoxFit.contain),
                            ),
                          ),
                  ),
                  const SizedBox(height: GSpace.m),
                  Row(children: [
                    if (item.voteAverage > 0) ...[
                      const Icon(Icons.star_rounded, size: 15, color: GColor.positive),
                      const SizedBox(width: 3),
                      Text(item.voteAverage.toStringAsFixed(1),
                          style: GText.callout.copyWith(color: GColor.onImage, fontWeight: FontWeight.w600)),
                      const SizedBox(width: 8),
                    ],
                    Text(metaLine(item, withKind: false), style: GText.callout.copyWith(color: GColor.onImageSecondary, fontWeight: FontWeight.w500)),
                  ]),
                  const SizedBox(height: GSpace.s),
                  Text(item.overview, maxLines: 3, overflow: TextOverflow.ellipsis, style: GText.callout.copyWith(color: GColor.onImageSecondary)),
                  const SizedBox(height: GSpace.l),
                  Row(children: [
                    GButton(tr('Смотреть'), icon: Icons.play_arrow_rounded, size: GButtonSize.medium, onTap: () => open(item)),
                    const SizedBox(width: GSpace.s),
                    GButton(tr('Подробнее'), variant: GButtonVariant.plain, size: GButtonSize.medium, onTap: () => open(item)),
                  ]),
                ]),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

// MARK: - Roulette

class RouletteCard extends StatefulWidget {
  final List<MediaSummary> pool;
  const RouletteCard({super.key, required this.pool});

  /// Good titles from the feeds, the same set all day.
  static List<MediaSummary> poolFrom(List<MediaSummary> items) {
    final seen = <String>{};
    final pool = items.where((m) => m.posterPath != null && m.voteAverage >= 6.8 && seen.add(m.key)).toList();
    pool.shuffle(math.Random(DateTime.now().difference(DateTime(2001)).inDays));
    return pool.take(40).toList();
  }

  @override
  State<RouletteCard> createState() => _RouletteCardState();
}

class _RouletteCardState extends State<RouletteCard> {
  int _index = 0;
  bool _spinning = false;
  MediaSummary? _landed;

  MediaSummary get _current => widget.pool[_index % widget.pool.length];

  Future<void> _spin() async {
    if (widget.pool.length < 2 || _spinning) return;
    setState(() {
      _spinning = true;
      _landed = null;
    });
    final rng = math.Random();
    final steps = 14 + rng.nextInt(8);
    for (var i = 0; i < steps; i++) {
      // Slows down towards the end, like a real drum.
      await Future<void>.delayed(Duration(milliseconds: 50 + (i * i * 1.6).round()));
      if (!mounted) return;
      setState(() => _index++);
    }
    setState(() {
      _spinning = false;
      _landed = _current;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pool.isEmpty) return const SizedBox.shrink();
    final item = _current;
    final landed = _landed;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: GSpace.gutter),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          height: 220,
          constraints: const BoxConstraints(maxWidth: 720),
          decoration: BoxDecoration(
            color: const Color(0xFF0B0B0C),
            borderRadius: BorderRadius.circular(GRadius.xl),
            border: Border.all(color: landed != null ? const Color(0x38FFFFFF) : const Color(0x14FFFFFF)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(fit: StackFit.expand, children: [
            ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
              child: Opacity(opacity: 0.55, child: RemoteImage(Tmdb.instance.image(item.backdropPath ?? item.posterPath, ImageSize.backdrop))),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x1A000000), Color(0x99000000)]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(GSpace.l + 2),
              child: Row(children: [
                AnimatedScale(
                  scale: landed != null ? 1.04 : 1,
                  duration: GMotion.base,
                  child: Container(
                    width: 122,
                    height: 182,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 12, offset: Offset(0, 6))],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 120),
                      child: RemoteImage(Tmdb.instance.image(item.posterPath, ImageSize.poster), key: ValueKey(item.key)),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('Что посмотреть?'), style: GText.eyebrow.copyWith(color: const Color(0xB3FFFFFF))),
                    const SizedBox(height: 8),
                    if (landed != null) ...[
                      Text(landed.title, maxLines: 2, style: GText.title.copyWith(fontSize: 22, letterSpacing: -0.4, color: GColor.onImage)),
                      const SizedBox(height: 4),
                      Text(
                        [
                          landed.kind == MediaKind.movie ? tr('Фильм') : tr('Сериал'),
                          if (landed.year != null) '${landed.year}',
                          if (landed.voteAverage > 0) '★ ${landed.voteAverage.toStringAsFixed(1)}',
                        ].join(' · '),
                        style: GText.caption.copyWith(color: const Color(0xB3FFFFFF)),
                      ),
                    ] else
                      Text(_spinning ? tr('Крутим барабан…') : tr('Не можете выбрать — доверьтесь барабану.'),
                          style: GText.callout.copyWith(color: const Color(0xD9FFFFFF), fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Row(children: [
                      if (landed != null) ...[
                        GButton(tr('Открыть'), icon: Icons.play_arrow_rounded, size: GButtonSize.medium,
                            onTap: () => Shell.of(context).openTitle(landed)),
                        const SizedBox(width: GSpace.s),
                      ],
                      GButton(landed == null ? tr('Крутить') : tr('Ещё'),
                          icon: Icons.casino_rounded,
                          variant: landed == null ? GButtonVariant.primary : GButtonVariant.glass,
                          size: GButtonSize.medium,
                          onTap: _spinning ? null : _spin),
                    ]),
                  ]),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

// MARK: - Filters

class FilterPanel extends StatefulWidget {
  final DiscoverFilter filter;
  final HomeKind kind;
  final void Function(DiscoverFilter, HomeKind) onApply;
  const FilterPanel({super.key, required this.filter, required this.kind, required this.onApply});

  static List<(String, (int, int))> get eras => [
        (tr('Новинки'), (DateTime.now().year - 1, DateTime.now().year)),
        ('2010-е', (2010, 2019)),
        ('2000-е', (2000, 2009)),
        ('90-е', (1990, 1999)),
        ('80-е', (1980, 1989)),
        (tr('Классика'), (1900, 1979)),
      ];

  static List<(String, String)> get countries => [
        (tr('Россия'), 'RU'),
        (tr('США'), 'US'),
        (tr('Великобритания'), 'GB'),
        (tr('Корея'), 'KR'),
        (tr('Япония'), 'JP'),
        (tr('Франция'), 'FR'),
        (tr('Испания'), 'ES'),
        (tr('Турция'), 'TR'),
      ];

  static String sortTitle(DiscoverSort sort) => switch (sort) {
        DiscoverSort.popular => tr('Популярные'),
        DiscoverSort.rating => tr('С высоким рейтингом'),
        DiscoverSort.newest => tr('Свежие'),
      };

  @override
  State<FilterPanel> createState() => _FilterPanelState();
}

class _FilterPanelState extends State<FilterPanel> {
  late DiscoverFilter _filter = widget.filter;
  late HomeKind _kind = widget.kind;

  Widget _chip(String label, bool selected, VoidCallback onTap) => Pressable(
        onTap: onTap,
        child: AnimatedContainer(
          duration: GMotion.base,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(color: selected ? GColor.primaryFill : GColor.raised, borderRadius: BorderRadius.circular(18)),
          child: Text(label, style: GText.button.copyWith(fontSize: 13.5, color: selected ? GColor.onPrimary : GColor.textPrimary)),
        ),
      );

  Widget _section(String title, List<Widget> chips) => Padding(
        padding: const EdgeInsets.only(bottom: GSpace.l),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: GText.headline.copyWith(fontSize: 16)),
          const SizedBox(height: GSpace.s),
          Wrap(spacing: 8, runSpacing: 8, children: chips),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final f = _filter;
    return Panel(
      title: tr('Фильтры'),
      width: 620,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _section(tr('Что'), [
          for (final (k, label) in [(HomeKind.all, tr('Всё')), (HomeKind.movies, tr('Фильмы')), (HomeKind.shows, tr('Сериалы'))])
            _chip(label, _kind == k, () => setState(() => _kind = k)),
        ]),
        _section(tr('Жанры'), [
          for (final g in GenreChoice.all)
            _chip(g.name, f.genres.contains((g.movieId, g.showId)), () {
              final genres = [...f.genres];
              final key = (g.movieId, g.showId);
              genres.contains(key) ? genres.remove(key) : genres.add(key);
              setState(() => _filter = f.copyWith(genres: genres));
            }),
        ]),
        _section(tr('Годы'), [
          for (final (label, years) in FilterPanel.eras)
            _chip(label, f.years == years,
                () => setState(() => _filter = f.years == years ? f.copyWith(clearYears: true) : f.copyWith(years: years))),
        ]),
        _section(tr('Рейтинг'), [
          for (final r in [6.0, 7.0, 8.0])
            _chip('${tr('от')} ${r.toStringAsFixed(0)}★', f.minRating == r,
                () => setState(() => _filter = f.minRating == r ? f.copyWith(clearRating: true) : f.copyWith(minRating: r))),
        ]),
        _section(tr('Страна'), [
          for (final (name, code) in FilterPanel.countries)
            _chip(name, f.country == code,
                () => setState(() => _filter = f.country == code ? f.copyWith(clearCountry: true) : f.copyWith(country: code))),
        ]),
        _section(tr('Сортировка'), [
          for (final s in DiscoverSort.values) _chip(FilterPanel.sortTitle(s), f.sort == s, () => setState(() => _filter = f.copyWith(sort: s))),
        ]),
        Row(children: [
          GButton(tr('Показать'), onTap: () {
            widget.onApply(_filter, _kind);
            Navigator.of(context).pop();
          }),
          const SizedBox(width: GSpace.s),
          if (!_filter.isEmpty)
            GButton(tr('Сбросить'), variant: GButtonVariant.glass, onTap: () => setState(() => _filter = const DiscoverFilter())),
        ]),
      ]),
    );
  }
}

/// A grid of posters that loads more as it scrolls.
class PosterGrid extends StatefulWidget {
  final Future<List<MediaSummary>> Function(int page) load;
  final bool shrinkWrap;
  const PosterGrid({super.key, required this.load, this.shrinkWrap = false});

  @override
  State<PosterGrid> createState() => _PosterGridState();
}

class _PosterGridState extends State<PosterGrid> {
  final _items = <MediaSummary>[];
  final _seen = <String>{};
  int _page = 1;
  bool _loading = false;
  bool _exhausted = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    if (_loading || _exhausted) return;
    setState(() => _loading = true);
    try {
      final items = await widget.load(_page);
      if (!mounted) return;
      setState(() {
        _items.addAll(items.where((m) => _seen.add(m.key)));
        _exhausted = items.isEmpty || _page >= 20;
        _page++;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty && !_loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 60),
        child: Center(
          child: Text(_failed ? tr('Каталог не ответил') : tr('Ничего не нашлось. Попробуйте ослабить условия.'),
              style: GText.body.copyWith(color: GColor.textSecondary)),
        ),
      );
    }
    final open = Shell.of(context).openTitle;
    return LayoutBuilder(builder: (context, constraints) {
      final columns = math.max(2, (constraints.maxWidth / (GSize.poster + GSpace.l)).floor());
      final width = (constraints.maxWidth - GSpace.l * (columns - 1)) / columns;
      return Column(children: [
        Wrap(spacing: GSpace.l, runSpacing: GSpace.l, children: [
          for (var i = 0; i < _items.length; i++)
            Builder(builder: (context) {
              if (i >= _items.length - 6) WidgetsBinding.instance.addPostFrameCallback((_) => _more());
              return PosterCard(item: _items[i], width: width, onTap: () => open(_items[i]));
            }),
        ]),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(GSpace.l),
            child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: GColor.textSecondary)),
          ),
      ]);
    });
  }
}

/// Selection results in place of the shelves: a mood or the filters.
class DiscoverResults extends StatelessWidget {
  final HomeKind kind;
  final DiscoverFilter filter;
  final String title;
  final VoidCallback onReset;
  const DiscoverResults({super.key, required this.kind, required this.filter, required this.title, required this.onReset});

  String get _summary {
    final parts = <String>[
      kind == HomeKind.all ? tr('Фильмы и сериалы') : (kind == HomeKind.movies ? tr('Фильмы') : tr('Сериалы')),
    ];
    final genres = [
      for (final g in filter.genres)
        if (GenreChoice.all.where((c) => c.movieId == g.$1 && c.showId == g.$2).firstOrNull case final c?) c.name.toLowerCase(),
    ];
    if (genres.isNotEmpty) parts.add(genres.join(', '));
    if (filter.years != null) {
      final era = FilterPanel.eras.where((e) => e.$2 == filter.years).firstOrNull;
      parts.add(era?.$1.toLowerCase() ?? '${filter.years!.$1}–${filter.years!.$2}');
    }
    if (filter.minRating != null) parts.add('${tr('от')} ${filter.minRating!.toStringAsFixed(filter.minRating! % 1 == 0 ? 0 : 1)}★');
    if (filter.country != null) {
      final name = FilterPanel.countries.where((c) => c.$2 == filter.country).firstOrNull?.$1;
      if (name != null) parts.add(name);
    }
    if (filter.sort != DiscoverSort.popular) parts.add(FilterPanel.sortTitle(filter.sort).toLowerCase());
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: GSpace.gutter),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: GText.section.copyWith(fontSize: 26)),
              const SizedBox(height: 4),
              Text(_summary, style: GText.callout),
            ]),
          ),
          GButton(tr('Сбросить'), icon: Icons.close_rounded, variant: GButtonVariant.glass, size: GButtonSize.medium, onTap: onReset),
        ]),
        const SizedBox(height: GSpace.l),
        PosterGrid(
          key: ValueKey('$kind$filter'),
          load: (page) async {
            final lists = await Future.wait(kindsOf(kind).map((k) => discoverFiltered(k, filter, page: page).catchError((_) => <MediaSummary>[])));
            return interleave(lists);
          },
        ),
      ]),
    );
  }
}

/// "All": a full list behind a shelf.
class FeedScreen extends StatelessWidget {
  final String title;
  final Future<List<MediaSummary>> Function(int page) load;
  const FeedScreen({super.key, required this.title, required this.load});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(GSpace.gutter, 64, GSpace.gutter, 120),
      children: [
        Text(title, style: GText.display.copyWith(fontSize: 40)),
        const SizedBox(height: GSpace.xl),
        PosterGrid(load: load),
      ],
    );
  }
}
