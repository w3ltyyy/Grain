import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/keyboard_layout.dart';
import '../core/l10n.dart';
import '../data/models.dart';
import '../data/tmdb.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'home.dart';
import 'shell.dart';

/// Search: what people look for right now and genres while the field is
/// empty, results as you type. A query in the wrong keyboard layout is
/// retried in the other one.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _field = TextEditingController();
  final _focus = FocusNode();
  final _debounce = Debouncer(const Duration(milliseconds: 320));
  late final Future<List<MediaSummary>> _trending = Tmdb.instance.trendingToday();
  SearchResults? _results;
  String? _swappedQuery;
  bool _loading = false;
  int _generation = 0;

  ValueNotifier<AppTab>? _tab;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_tab != null) return;
    _tab = Shell.of(context).current..addListener(_tabChanged);
  }

  /// The field takes the keyboard each time the tab comes forward.
  void _tabChanged() {
    if (_tab?.value == AppTab.search) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _tab?.removeListener(_tabChanged);
    _debounce.cancel();
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed(String text) {
    final query = text.trim();
    if (query.isEmpty) {
      _debounce.cancel();
      setState(() {
        _results = null;
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    _debounce.run(() => _search(query));
  }

  Future<void> _search(String query) async {
    final generation = ++_generation;
    try {
      var results = await Tmdb.instance.search(query);
      String? swapped;
      if (results.media.isEmpty && results.people.isEmpty) {
        final alternative = KeyboardLayout.swapped(query);
        if (alternative != null) {
          final retry = await Tmdb.instance.search(alternative);
          if (retry.media.isNotEmpty || retry.people.isNotEmpty) {
            results = retry;
            swapped = alternative;
          }
        }
      }
      if (!mounted || generation != _generation) return;
      setState(() {
        _results = results;
        _swappedQuery = swapped;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _results = const SearchResults([], []);
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = Shell.of(context).openTitle;
    return CustomScrollView(slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(56, 64, 56, GSpace.xxl),
        sliver: SliverToBoxAdapter(child: _searchField()),
      ),
      if (_field.text.trim().isEmpty) ..._idle(open) else ..._found(open),
      const SliverToBoxAdapter(child: SizedBox(height: 120)),
    ]);
  }

  Widget _searchField() {
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(color: GColor.surface, borderRadius: BorderRadius.circular(18)),
      child: Row(children: [
        const Icon(Icons.search_rounded, color: GColor.textTertiary, size: 24),
        const SizedBox(width: 12),
        Expanded(
          child: TextField(
            controller: _field,
            focusNode: _focus,
            onChanged: _changed,
            cursorColor: GColor.textPrimary,
            style: GText.headline.copyWith(fontSize: 18, fontWeight: FontWeight.w500),
            decoration: InputDecoration(
              border: InputBorder.none,
              isCollapsed: true,
              hintText: tr('Фильмы, сериалы, актёры'),
              hintStyle: GText.headline.copyWith(fontSize: 18, fontWeight: FontWeight.w500, color: GColor.textTertiary),
            ),
          ),
        ),
        if (_loading)
          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: GColor.textTertiary))
        else if (_field.text.isNotEmpty)
          Pressable(
            onTap: () {
              _field.clear();
              _changed('');
              _focus.requestFocus();
            },
            child: const Icon(Icons.cancel_rounded, color: GColor.textTertiary, size: 20),
          ),
      ]),
    );
  }

  List<Widget> _idle(void Function(MediaSummary) open) {
    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 56),
        sliver: SliverToBoxAdapter(child: Text(tr('Сейчас ищут'), style: GText.section)),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: GSpace.l)),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 56),
        sliver: SliverToBoxAdapter(
          child: FutureBuilder<List<MediaSummary>>(
            future: _trending,
            builder: (context, snapshot) {
              final items = (snapshot.data ?? const <MediaSummary>[]).take(12).toList();
              return LayoutBuilder(builder: (context, constraints) {
                final columns = (constraints.maxWidth / 330).floor().clamp(1, 4);
                final rows = (items.length / columns).ceil();
                return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  for (var c = 0; c < columns; c++)
                    Expanded(
                      child: Column(children: [
                        for (var r = 0; r < rows; r++)
                          if (c * rows + r < items.length)
                            _TrendingRow(rank: c * rows + r + 1, item: items[c * rows + r], onTap: () => open(items[c * rows + r])),
                      ]),
                    ),
                ]);
              });
            },
          ),
        ),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: GSpace.section)),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 56),
        sliver: SliverToBoxAdapter(child: Text(tr('Жанры'), style: GText.section)),
      ),
      const SliverToBoxAdapter(child: SizedBox(height: GSpace.l)),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 56),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 280,
            mainAxisSpacing: GSpace.m,
            crossAxisSpacing: GSpace.m,
            childAspectRatio: 16 / 9,
          ),
          delegate: SliverChildBuilderDelegate(
            childCount: GenreChoice.all.length,
            (context, i) {
              final genre = GenreChoice.all[i];
              return FutureBuilder<Map<String, String?>>(
                future: genreFrames(HomeKind.all),
                builder: (context, snapshot) => LayoutBuilder(
                  builder: (context, constraints) => GenreTile(
                    name: genre.name,
                    icon: genre.icon,
                    tint: genre.tint,
                    width: constraints.maxWidth,
                    backdropPath: snapshot.data?[genre.name],
                    onTap: () {
                      _field.text = genre.name;
                      _changed(genre.name);
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ];
  }

  List<Widget> _found(void Function(MediaSummary) open) {
    final results = _results;
    if (results == null) return const [];
    if (results.media.isEmpty && results.people.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 80),
            child: EmptyState(
              icon: Icons.search_off_rounded,
              title: tr('Ничего не нашлось'),
              message: tr('Попробуйте другое название или год'),
            ),
          ),
        ),
      ];
    }
    return [
      if (_swappedQuery != null)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(56, 0, 56, GSpace.l),
          sliver: SliverToBoxAdapter(
            child: Text(tr('Показаны результаты для «%s»').replaceAll('%s', _swappedQuery!), style: GText.callout),
          ),
        ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 56),
        sliver: SliverGrid(
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: GSize.poster + 12,
            mainAxisSpacing: GSpace.xl,
            crossAxisSpacing: GSpace.l,
            childAspectRatio: GSize.poster / PosterCard.heightFor(GSize.poster),
          ),
          delegate: SliverChildBuilderDelegate(
            childCount: results.media.length,
            (context, i) => LayoutBuilder(
              builder: (context, constraints) => PosterCard(
                item: results.media[i],
                width: constraints.maxWidth,
                onTap: () => open(results.media[i]),
              ),
            ),
          ),
        ),
      ),
      if (results.people.isNotEmpty) ...[
        const SliverToBoxAdapter(child: SizedBox(height: GSpace.section)),
        SliverToBoxAdapter(
          child: Shelf(
            title: tr('Люди'),
            height: 130,
            spacing: GSpace.m,
            itemCount: results.people.length,
            itemBuilder: (context, i) => _PersonTile(results.people[i]),
          ),
        ),
      ],
    ];
  }
}

class _TrendingRow extends StatelessWidget {
  final int rank;
  final MediaSummary item;
  final VoidCallback onTap;
  const _TrendingRow({required this.rank, required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(children: [
          SizedBox(
            width: 40,
            child: Text('$rank',
                textAlign: TextAlign.center,
                style: GText.title.copyWith(fontSize: 26, color: GColor.textSecondary, fontFeatures: GText.tabular)),
          ),
          const SizedBox(width: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(GRadius.s),
            child: SizedBox(width: 56, height: 84, child: RemoteImage(Tmdb.instance.image(item.posterPath, ImageSize.posterSmall))),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: GText.headline.copyWith(fontSize: 16.5)),
              const SizedBox(height: 3),
              Text([if (item.year != null) '${item.year}', kindLabel(item.kind)].join(' · '), style: GText.callout),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _PersonTile extends StatelessWidget {
  final PersonSummary person;
  const _PersonTile(this.person);

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 100,
      child: Column(children: [
        ClipOval(
          child: SizedBox(width: 80, height: 80, child: RemoteImage(Tmdb.instance.image(person.profilePath, ImageSize.profile))),
        ),
        const SizedBox(height: 8),
        Text(person.name, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis,
            style: GText.cardTitle.copyWith(fontSize: 13)),
      ]),
    );
  }
}
