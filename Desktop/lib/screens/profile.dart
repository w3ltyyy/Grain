import 'dart:math' as math;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../core/l10n.dart';
import '../data/models.dart';
import '../data/tmdb.dart';
import '../library/library.dart';
import '../sync/sync.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'home.dart';
import 'settings.dart';
import 'shell.dart';

// The profile, like Grain for iPhone and Mac: the last film's frame with the
// viewer on it, what is being watched now, the board of numbers and the
// diary.

const _lookColors = [
  (Color(0xFF5C6BF5), Color(0xFF7887FF)),
  (Color(0xFFF26B54), Color(0xFFFF8A6B)),
  (Color(0xFF33A878), Color(0xFF4DC28F)),
  (Color(0xFFEDA82E), Color(0xFFFCC252)),
  (Color(0xFF995CDB), Color(0xFFB37AF0)),
  (Color(0xFF249EBD), Color(0xFF3DB8D4)),
  (Color(0xFFE65C94), Color(0xFFF780B0)),
  (Color(0xFF404554), Color(0xFF575C6E)),
  (Color(0xFF8CB538), Color(0xFFA6CC57)),
  (Color(0xFFB87A57), Color(0xFFCF9673)),
];

/// A viewer's circle: an emoji on a patterned color.
class ProfileAvatar extends StatelessWidget {
  final ProfileLook look;
  final double size;
  const ProfileAvatar({super.key, required this.look, this.size = 56});

  @override
  Widget build(BuildContext context) {
    final (ground, ink) = _lookColors[look.color.abs() % _lookColors.length];
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _LookPainter(look.pattern, ground, ink),
          child: Center(child: Text(look.emoji, style: TextStyle(fontSize: size * 0.5, height: 1.1))),
        ),
      ),
    );
  }
}

class _LookPainter extends CustomPainter {
  final int pattern;
  final Color ground;
  final Color ink;
  const _LookPainter(this.pattern, this.ground, this.ink);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    canvas.drawRect(Offset.zero & size, Paint()..color = ground);
    final fill = Paint()..color = ink;
    switch (pattern.abs() % ProfileLook.patternCount) {
      case 0: // rays
        for (var i = 0; i < 12; i += 2) {
          final a = i / 12 * 2 * math.pi, b = (i + 1) / 12 * 2 * math.pi;
          canvas.drawPath(
            Path()
              ..moveTo(w / 2, h / 2)
              ..lineTo(w / 2 + math.cos(a) * w, h / 2 + math.sin(a) * h)
              ..lineTo(w / 2 + math.cos(b) * w, h / 2 + math.sin(b) * h)
              ..close(),
            fill,
          );
        }
      case 1: // rings
        final stroke = Paint()
          ..color = ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = w * 0.07;
        for (final r in [0.46, 0.3]) {
          canvas.drawCircle(Offset(w / 2, h / 2), w * r, stroke);
        }
      case 2: // stripes
        canvas.save();
        canvas.translate(w / 2, h / 2);
        canvas.rotate(-35 * math.pi / 180);
        for (var i = -4; i <= 4; i += 2) {
          canvas.drawRect(Rect.fromLTWH(-w, i * h * 0.13, w * 2, h * 0.13), fill);
        }
        canvas.restore();
      case 3: // dots
        for (var row = 0; row < 5; row++) {
          for (var column = 0; column < 5; column++) {
            final shift = row.isEven ? 0 : 0.125;
            final d = w * 0.1;
            canvas.drawOval(Rect.fromLTWH((column * 0.25 + shift) * w - d / 2, row * 0.25 * h - d / 2, d, d), fill);
          }
        }
      case 4: // sunset
        canvas.drawOval(Rect.fromLTWH(w * 0.2, h * 0.14, w * 0.6, h * 0.6), fill);
        for (var i = 0; i < 4; i++) {
          canvas.drawRect(Rect.fromLTWH(0, h * (0.62 + i * 0.1), w, h * 0.045), fill);
        }
      case 5: // waves
        final stroke = Paint()
          ..color = ink
          ..style = PaintingStyle.stroke
          ..strokeWidth = h * 0.06
          ..strokeCap = StrokeCap.round;
        for (var i = 0; i < 4; i++) {
          final base = h * (0.3 + i * 0.2);
          final path = Path()..moveTo(0, base);
          for (var step = 0; step <= 24; step++) {
            path.lineTo(step / 24 * w, base + math.sin(step / 24 * 4 * math.pi + i) * h * 0.04);
          }
          canvas.drawPath(path, stroke);
        }
      case 6: // hills
        canvas.drawOval(Rect.fromLTWH(-w * 0.3, h * 0.55, w * 0.95, h * 0.9), fill);
        canvas.drawOval(Rect.fromLTWH(w * 0.4, h * 0.66, w * 0.9, h * 0.8), fill);
        canvas.drawOval(Rect.fromLTWH(w * 0.64, h * 0.12, w * 0.2, h * 0.2), fill);
      default: // half
        canvas.drawPath(
          Path()
            ..moveTo(0, h)
            ..lineTo(w, 0)
            ..lineTo(w, h)
            ..close(),
          fill,
        );
    }
  }

  @override
  bool shouldRepaint(_LookPainter old) => old.pattern != pattern || old.ground != ground || old.ink != ink;
}

String viewerName(ViewerProfile p) => p.hasDefaultName ? tr('Зритель') : p.name;

const _monthsRu = ['января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря'];
const _monthsEn = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _library = Library.instance;
  final _sync = LibrarySync.instance;
  int _diaryLimit = 6;

  @override
  void initState() {
    super.initState();
    _library.addListener(_changed);
    _sync.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _library.removeListener(_changed);
    _sync.removeListener(_changed);
    super.dispose();
  }

  /// Latest entry per title, newest first.
  List<WatchProgress> get _recent {
    final seen = <String>{};
    return _library.diary.where((p) => seen.add(p.titleKey)).toList();
  }

  String get _subtitle {
    final since = _library.since ?? DateTime.now();
    final month = L10n.isRu ? _monthsRu[since.month - 1] : _monthsEn[since.month - 1];
    final parts = [L10n.isRu ? 'Смотрит с $month ${since.year}' : 'Watching since $month ${since.year}'];
    final last = _recent.firstOrNull?.item?.title;
    if (last != null) parts.add(tr('последним — «%s»').replaceAll('%s', last));
    final elsewhere = _sync.devicesWatching(_library.activeProfile);
    if (elsewhere.isNotEmpty) parts.add(tr('ещё на %s').replaceAll('%s', elsewhere.join(', ')));
    return parts.join(' · ');
  }

  Future<void> _rename() async {
    final profile = _library.current;
    final controller = TextEditingController(text: profile.hasDefaultName ? '' : profile.name);
    await showPanel(context, (context) => Panel(
          title: tr('Как вас зовут?'),
          width: 440,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _TextBox(controller: controller, hint: tr('Имя'), onSubmit: () => Navigator.of(context).pop()),
            const SizedBox(height: GSpace.m),
            GButton(tr('Готово'), onTap: () => Navigator.of(context).pop()),
          ]),
        ));
    _library.editProfile(profile.id, name: controller.text);
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shell = Shell.of(context);
    final recent = _recent;
    final continuing = _library.continueWatching(limit: 12);
    return ListView(
      padding: const EdgeInsets.only(bottom: 120),
      children: [
        _header(recent),
        const SizedBox(height: GSpace.xl),
        if (continuing.isNotEmpty) ...[
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: Shelf(
                title: tr('Смотрю сейчас'),
                height: ContinueCard.height,
                itemCount: continuing.length,
                itemBuilder: (context, i) => ContinueCard(item: continuing[i], onOpen: shell.openTitle),
              ),
            ),
          ),
          const SizedBox(height: GSpace.xl),
        ],
        _column(_board(recent, shell)),
        const SizedBox(height: GSpace.xxl),
        _column(_diary(recent, shell)),
      ],
    );
  }

  /// The page column: content starts at the same edge on every row.
  Widget _column(Widget child) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: SizedBox(
            width: double.infinity,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: GSpace.gutter),
              child: Align(alignment: Alignment.centerLeft, child: child),
            ),
          ),
        ),
      );

  Widget _header(List<WatchProgress> recent) {
    final frame = recent.map((p) => p.item).whereType<MediaSummary>().where((i) => i.backdropPath != null).firstOrNull ??
        _library.watchlist.where((i) => i.backdropPath != null).firstOrNull;
    final profile = _library.current;
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    return SizedBox(
      height: 400,
      child: Stack(fit: StackFit.expand, children: [
        if (frame != null) RemoteImage(Tmdb.instance.image(frame.backdropPath, ImageSize.backdropLarge)) else const ColoredBox(color: GColor.surface),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x8C000000), Color(0x26000000), Color(0xA6000000), GColor.ground],
              stops: [0, 0.35, 0.72, 1],
            ),
          ),
        ),
        Positioned(
          top: 56,
          left: 0,
          right: 0,
          child: _column(Row(children: [
            Pressable(
              onTap: () => showProfilePicker(context),
              pressedScale: 0.95,
              child: Container(
                height: 40,
                padding: const EdgeInsets.only(left: 5, right: 14),
                decoration: BoxDecoration(color: const Color(0x59000000), borderRadius: BorderRadius.circular(20)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  ProfileAvatar(look: profile.look, size: 30),
                  const SizedBox(width: 8),
                  Text(_library.profiles.length > 1 ? tr('Сменить зрителя') : tr('Зрители'),
                      style: GText.button.copyWith(fontSize: 14, color: GColor.onImage)),
                  const SizedBox(width: 6),
                  const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: Color(0xB3FFFFFF)),
                ]),
              ),
            ),
          ])),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: GSpace.s,
          child: _column(Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Pressable(onTap: () => showProfilePicker(context), pressedScale: 0.94, child: ProfileAvatar(look: profile.look, size: mac ? 104 : 96)),
              const SizedBox(height: GSpace.m),
              Pressable(
                onTap: _rename,
                pressedScale: 0.98,
                tooltip: tr('Изменить имя'),
                child: Text(viewerName(profile),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GText.display.copyWith(fontSize: 56, letterSpacing: -1.6, color: GColor.onImage)),
              ),
              const SizedBox(height: 4),
              Text(_subtitle, maxLines: 2, style: GText.body.copyWith(fontSize: 15, fontWeight: FontWeight.w500, color: const Color(0xBFFFFFFF))),
            ]),
          )),
        ),
      ]),
    );
  }

  // MARK: Board

  Widget _tile(String label, Widget content, {double minHeight = 132, VoidCallback? onTap}) {
    final body = Container(
      constraints: BoxConstraints(minHeight: minHeight),
      padding: const EdgeInsets.all(GSpace.l),
      decoration: BoxDecoration(color: GColor.surface, borderRadius: BorderRadius.circular(26)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(label, maxLines: 1, style: GText.headline.copyWith(fontSize: 14, color: GColor.textSecondary)),
        const SizedBox(height: GSpace.m),
        content,
      ]),
    );
    return onTap == null ? body : Pressable(onTap: onTap, pressedScale: 0.97, child: body);
  }

  Widget _bigNumber(String value, [String? unit]) => Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Text(value, style: GText.display.copyWith(fontSize: 34, letterSpacing: -1, fontFeatures: GText.tabular)),
        if (unit != null) ...[
          const SizedBox(width: 4),
          Text(unit, style: GText.headline.copyWith(fontSize: 15, color: GColor.textSecondary)),
        ],
      ]);

  Widget _posterStack(List<MediaSummary> items) => SizedBox(
        width: 62,
        height: 59,
        child: Stack(alignment: Alignment.bottomRight, children: [
          for (var i = items.length - 1; i >= 0; i--)
            Positioned(
              right: i * 14.0,
              bottom: i * 4.0,
              child: Container(
                width: 34,
                height: 51,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 4, offset: Offset(0, 2))],
                ),
                clipBehavior: Clip.antiAlias,
                child: RemoteImage(Tmdb.instance.image(items[i].posterPath, ImageSize.posterSmall)),
              ),
            ),
        ]),
      );

  /// Hours watched in each of the last eight weeks, oldest first.
  List<double> get _weeks {
    final buckets = List.filled(8, 0.0);
    final now = DateTime.now();
    for (final p in _library.diary) {
      final age = now.difference(p.updatedAt).inSeconds / (7 * 86400);
      if (age < 0 || age >= 8) continue;
      buckets[7 - age.floor()] += math.min(p.position, p.duration) / 3600;
    }
    return buckets;
  }

  static String _hours(double hours) => hours >= 1 ? '${hours.round()} ${tr('ч')}' : '${(hours * 60).round()} ${tr('мин')}';

  Widget _board(List<WatchProgress> recent, ShellState shell) {
    final watchlist = _library.watchlist;
    if (recent.isEmpty && watchlist.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(GSpace.l + 2),
        decoration: BoxDecoration(color: GColor.surface, borderRadius: BorderRadius.circular(26)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Статистика просмотра'), style: GText.headline.copyWith(fontSize: 20, letterSpacing: -0.4)),
          const SizedBox(height: GSpace.m),
          Text(tr('Появится после первого фильма или серии.'), style: GText.body.copyWith(color: GColor.textSecondary)),
          const SizedBox(height: GSpace.m),
          GButton(tr('Найти фильм'), icon: Icons.search_rounded, variant: GButtonVariant.glass, size: GButtonSize.medium,
              onTap: () => shell.select(AppTab.search)),
        ]),
      );
    }
    final stats = _library.stats;
    final movies = recent.where((p) => p.episode == null).toList();
    final finishedMovies = movies.where((p) => p.isFinished).map((p) => p.item!).take(3).toList();
    final started = movies.where((p) => !p.isFinished).length;
    final shownMovies = stats.movies > 0 ? stats.movies : started;
    final shows = recent.where((p) => p.episode != null).toList();
    final weeks = _weeks;
    final hasWeeks = weeks.any((w) => w > 0);
    final genre = _favoriteGenre();
    final tiles = <Widget>[
      _tile(
        tr('Фильмы'),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _bigNumber(shownMovies > 0 ? '$shownMovies' : '—'),
              Text(
                stats.movies > 0
                    ? plural(stats.movies, 'досмотрен', 'досмотрено', 'досмотрено', en: 'finished', enMany: 'finished').split(' ').last
                    : started > 0
                        ? tr('смотрю сейчас')
                        : tr('пока нет'),
                style: GText.caption.copyWith(fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ]),
          ),
          _posterStack(stats.movies > 0 ? finishedMovies : movies.map((p) => p.item!).take(3).toList()),
        ]),
      ),
      _tile(
        tr('Серии'),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _bigNumber(stats.episodes > 0 || shows.isNotEmpty ? '${stats.episodes}' : '—'),
              Text(
                shows.isNotEmpty
                    ? (L10n.isRu
                        ? 'из ${shows.length} ${plural(shows.length, 'сериала', 'сериалов', 'сериалов', en: 'show', enMany: 'shows').split(' ').last}'
                        : 'of ${shows.length} ${shows.length == 1 ? 'show' : 'shows'}')
                    : tr('пока нет'),
                style: GText.caption.copyWith(fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ]),
          ),
          _posterStack(shows.map((p) => p.item!).take(3).toList()),
        ]),
      ),
      if (hasWeeks)
        _tile(
          tr('Эта неделя'),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              height: 34,
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                for (var i = 0; i < weeks.length; i++) ...[
                  if (i > 0) const SizedBox(width: 4),
                  Expanded(
                    child: Container(
                      height: math.max(6, 34 * weeks[i] / math.max(weeks.reduce(math.max), 0.5)),
                      decoration: BoxDecoration(
                        color: i == weeks.length - 1
                            ? GColor.textPrimary
                            : GColor.textPrimary.withValues(alpha: weeks[i] > 0 ? 0.28 : 0.1),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ],
              ]),
            ),
            const SizedBox(height: GSpace.s),
            _bigNumber(_hours(weeks.last)),
          ]),
        ),
      if (genre != null)
        _tile(
          tr('Любимый жанр'),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(genre.icon, size: 26, color: GColor.textPrimary),
            const SizedBox(height: GSpace.s),
            Text(genre.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: GText.title.copyWith(fontSize: 22, letterSpacing: -0.4)),
          ]),
        ),
    ];
    return Column(children: [
      if (stats.seconds >= 60 || watchlist.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: GSpace.m),
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (stats.seconds >= 60)
                Expanded(
                  child: _tile(
                    L10n.isRu ? 'Всего' : 'In all',
                    Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(_hours(stats.seconds / 3600),
                          style: GText.display.copyWith(fontSize: 40, letterSpacing: -1, fontFeatures: GText.tabular)),
                      Text(tr('кино и сериалов'), style: GText.callout.copyWith(fontWeight: FontWeight.w500)),
                    ]),
                    minHeight: 150,
                  ),
                ),
              if (stats.seconds >= 60 && watchlist.isNotEmpty) const SizedBox(width: GSpace.m),
              if (watchlist.isNotEmpty) Expanded(child: _watchlistTile(watchlist, shell)),
            ]),
          ),
        ),
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < tiles.length; i++) ...[
            if (i > 0) const SizedBox(width: GSpace.m),
            Expanded(child: tiles[i]),
          ],
        ]),
      ),
    ]);
  }

  GenreChoice? _favoriteGenre() {
    final counts = <int, int>{};
    for (final p in _recent) {
      for (final id in p.item?.genreIds ?? const <int>[]) {
        counts[id] = (counts[id] ?? 0) + 1;
      }
    }
    for (final item in _library.watchlist) {
      for (final id in item.genreIds) {
        counts[id] = (counts[id] ?? 0) + 1;
      }
    }
    final sorted = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    for (final e in sorted) {
      final genre = GenreChoice.all.where((g) => g.movieId == e.key || g.showId == e.key).firstOrNull;
      if (genre != null) return genre;
    }
    return null;
  }

  Widget _watchlistTile(List<MediaSummary> items, ShellState shell) => Container(
        padding: const EdgeInsets.all(GSpace.l),
        decoration: BoxDecoration(color: GColor.surface, borderRadius: BorderRadius.circular(26)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Text(tr('Буду смотреть'), style: GText.headline.copyWith(fontSize: 14, color: GColor.textSecondary)),
            const SizedBox(width: 6),
            Text('${items.length}', style: GText.headline.copyWith(fontSize: 14, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: GSpace.m),
          SizedBox(
            height: 114,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(width: GSpace.s),
              itemBuilder: (context, i) => Pressable(
                onTap: () => shell.openTitle(items[i]),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(GRadius.m),
                  child: SizedBox(width: 76, height: 114, child: RemoteImage(Tmdb.instance.image(items[i].posterPath, ImageSize.posterSmall))),
                ),
              ),
            ),
          ),
        ]),
      );

  // MARK: Diary

  static String _bucket(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return tr('Сегодня');
    if (diff == 1) return tr('Вчера');
    final weekStart = today.subtract(Duration(days: today.weekday - 1));
    if (!day.isBefore(weekStart)) return tr('На этой неделе');
    if (date.year == now.year && date.month == now.month) return tr('В этом месяце');
    return tr('Раньше');
  }

  static String _detail(WatchProgress p) {
    final parts = <String>[if (p.isSeries) 'S${p.season} · E${p.episode}'];
    if (p.isFinished) {
      parts.add(tr('досмотрено'));
    } else {
      final left = (p.remaining / 60).floor();
      parts.add(left >= 60
          ? tr('осталось %h ч %m мин').replaceAll('%h', '${left ~/ 60}').replaceAll('%m', '${left % 60}')
          : tr('осталось %m мин').replaceAll('%m', '${math.max(1, left)}'));
    }
    return parts.join(' · ');
  }

  Widget _diary(List<WatchProgress> recent, ShellState shell) {
    final shown = recent.take(_diaryLimit).toList();
    final groups = <String, List<WatchProgress>>{};
    for (final p in shown) {
      groups.putIfAbsent(_bucket(p.updatedAt), () => []).add(p);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(tr('Дневник'), style: GText.section)),
        if (recent.isNotEmpty)
          GButton(tr('Очистить'), variant: GButtonVariant.plain, size: GButtonSize.medium, onTap: () => _confirmClear(recent)),
      ]),
      const SizedBox(height: GSpace.l),
      if (recent.isEmpty)
        Row(children: [
          Expanded(child: Text(tr('История просмотра пуста'), style: GText.body.copyWith(color: GColor.textSecondary))),
          GButton(tr('Найти фильм'), icon: Icons.search_rounded, variant: GButtonVariant.glass, size: GButtonSize.medium,
              onTap: () => shell.select(AppTab.search)),
        ]),
      for (final e in groups.entries) ...[
        Text(e.key, style: GText.headline.copyWith(fontSize: 15, color: GColor.textSecondary)),
        const SizedBox(height: GSpace.s),
        for (final p in e.value) _DiaryRow(progress: p, detail: _detail(p), onOpen: () => shell.openTitle(p.item!)),
        const SizedBox(height: GSpace.l),
      ],
      if (recent.length > _diaryLimit)
        GButton(
          _diaryLimit <= 6 ? '${tr('Вся история')} · ${recent.length}' : tr('Показать ещё'),
          variant: GButtonVariant.glass,
          size: GButtonSize.medium,
          onTap: () => setState(() => _diaryLimit += _diaryLimit <= 6 ? 24 : 30),
        ),
    ]);
  }

  Future<void> _confirmClear(List<WatchProgress> recent) async {
    final confirmed = await showPanel<bool>(context, (context) => Panel(
          title: tr('Очистить историю?'),
          width: 440,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('История и позиции просмотра будут удалены.'), style: GText.body.copyWith(color: GColor.textSecondary)),
            const SizedBox(height: GSpace.l),
            Row(children: [
              GButton(tr('Очистить'), onTap: () => Navigator.of(context).pop(true)),
              const SizedBox(width: GSpace.s),
              GButton(tr('Отмена'), variant: GButtonVariant.glass, onTap: () => Navigator.of(context).pop(false)),
            ]),
          ]),
        ));
    if (confirmed != true) return;
    for (final p in recent) {
      _library.removeTitle(p.titleKey);
    }
  }
}

class _DiaryRow extends StatelessWidget {
  final WatchProgress progress;
  final String detail;
  final VoidCallback onOpen;
  const _DiaryRow({required this.progress, required this.detail, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final item = progress.item!;
    return Hover(builder: (context, hovering) {
      return GestureDetector(
        onSecondaryTapUp: (d) => _menu(context, d.globalPosition),
        child: Pressable(
          onTap: onOpen,
          pressedScale: 0.99,
          child: AnimatedContainer(
            duration: GMotion.fast,
            padding: const EdgeInsets.all(8),
            margin: const EdgeInsets.only(bottom: 2),
            decoration: BoxDecoration(color: hovering ? GColor.surface : const Color(0x00000000), borderRadius: BorderRadius.circular(GRadius.m)),
            child: Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(GRadius.s),
                child: SizedBox(width: 46, height: 69, child: RemoteImage(Tmdb.instance.image(item.posterPath, ImageSize.posterSmall))),
              ),
              const SizedBox(width: GSpace.m),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: GText.headline.copyWith(fontSize: 16)),
                  const SizedBox(height: 3),
                  Text(detail, maxLines: 1, style: GText.callout.copyWith(fontSize: 13.5)),
                ]),
              ),
              if (hovering)
                GIconButton(Icons.delete_outline_rounded,
                    size: 30, glass: false, tooltip: tr('Удалить из дневника'), onTap: () => Library.instance.removeTitle(progress.titleKey)),
              const SizedBox(width: 8),
              SizedBox(
                width: 26,
                height: 26,
                child: progress.isFinished
                    ? Container(
                        decoration: const BoxDecoration(color: GColor.textPrimary, shape: BoxShape.circle),
                        child: const Icon(Icons.check_rounded, size: 15, color: GColor.ground),
                      )
                    : CircularProgressIndicator(
                        value: progress.fraction,
                        strokeWidth: 4,
                        color: GColor.textPrimary,
                        backgroundColor: GColor.textPrimary.withValues(alpha: 0.12),
                      ),
              ),
              const SizedBox(width: 6),
            ]),
          ),
        ),
      );
    });
  }

  Future<void> _menu(BuildContext context, Offset at) async {
    final choice = await showMenu<int>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      color: GColor.raised,
      items: [PopupMenuItem(value: 0, child: Text(tr('Удалить из дневника'), style: GText.body.copyWith(color: GColor.negative)))],
    );
    if (choice == 0) Library.instance.removeTitle(progress.titleKey);
  }
}

// MARK: - Viewers

Future<void> showProfilePicker(BuildContext context, {bool firstTime = false}) =>
    showPanel(context, (_) => _ProfilePicker(firstTime: firstTime));

class _ProfilePicker extends StatefulWidget {
  final bool firstTime;
  const _ProfilePicker({this.firstTime = false});

  @override
  State<_ProfilePicker> createState() => _ProfilePickerState();
}

class _ProfilePickerState extends State<_ProfilePicker> {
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
    final elsewhere = LibrarySync.instance;
    return Panel(
      title: widget.firstTime ? tr('Кто смотрит на этом устройстве?') : tr('Кто смотрит?'),
      width: 560,
      child: Wrap(spacing: GSpace.l, runSpacing: GSpace.l, children: [
        for (final p in _library.visibleProfiles)
          SizedBox(
            width: 112,
            child: GestureDetector(
              onSecondaryTap: () => _edit(p),
              onLongPress: () => _edit(p),
              child: Pressable(
                onTap: () {
                  _library.switchProfile(p.id);
                  Navigator.of(context).pop();
                },
                child: Column(children: [
                  Stack(clipBehavior: Clip.none, children: [
                    ProfileAvatar(look: p.look, size: 88),
                    if (p.id == _library.activeProfile)
                      Positioned(
                        right: -2,
                        bottom: -2,
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: GColor.primaryFill,
                            shape: BoxShape.circle,
                            border: Border.all(color: GColor.elevated, width: 3),
                          ),
                          child: const Icon(Icons.check_rounded, size: 16, color: GColor.onPrimary),
                        ),
                      ),
                  ]),
                  const SizedBox(height: GSpace.s),
                  Text(viewerName(p), maxLines: 1, overflow: TextOverflow.ellipsis, style: GText.headline.copyWith(fontSize: 15)),
                  if (p.ageLimit != null) Text('${p.ageLimit}+', style: GText.caption.copyWith(fontWeight: FontWeight.w600)),
                  if (elsewhere.devicesWatching(p.id).isNotEmpty)
                    Text(elsewhere.devicesWatching(p.id).join(', '),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: GText.caption.copyWith(fontSize: 13)),
                  const SizedBox(height: 4),
                  Pressable(
                    onTap: () => _edit(p),
                    child: Text(tr('Изменить'), style: GText.caption.copyWith(fontSize: 12.5, color: GColor.textTertiary)),
                  ),
                ]),
              ),
            ),
          ),
        SizedBox(
          width: 112,
          child: Pressable(
            onTap: () => _edit(null),
            child: Column(children: [
              Container(
                width: 88,
                height: 88,
                decoration: const BoxDecoration(color: GColor.raised, shape: BoxShape.circle),
                child: const Icon(Icons.add_rounded, size: 34, color: GColor.textPrimary),
              ),
              const SizedBox(height: GSpace.s),
              Text(tr('Добавить'), style: GText.headline.copyWith(fontSize: 15)),
            ]),
          ),
        ),
      ]),
    );
  }

  Future<void> _edit(ViewerProfile? profile) async {
    await showPanel(context, (_) => _ProfileEditor(profile: profile));
  }
}

class _ProfileEditor extends StatefulWidget {
  final ViewerProfile? profile;
  const _ProfileEditor({this.profile});

  @override
  State<_ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<_ProfileEditor> {
  late final _name = TextEditingController(text: widget.profile == null || widget.profile!.hasDefaultName ? '' : widget.profile!.name);
  late ProfileLook _look = widget.profile?.look ?? ProfileLook.random(avoiding: Library.instance.profiles.map((p) => p.look).toList());

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final library = Library.instance;
    final profile = widget.profile;
    if (profile == null) {
      library.switchProfile(library.addProfile(_name.text, look: _look).id);
    } else {
      library.editProfile(profile.id, name: _name.text, look: _look);
    }
    Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    final profile = widget.profile!;
    final confirmed = await showPanel<bool>(context, (context) => Panel(
          title: tr('Удалить зрителя?'),
          width: 440,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('История и списки зрителя будут удалены на всех связанных устройствах.'), style: GText.body.copyWith(color: GColor.textSecondary)),
            const SizedBox(height: GSpace.l),
            Row(children: [
              GButton(tr('Удалить'), onTap: () => Navigator.of(context).pop(true)),
              const SizedBox(width: GSpace.s),
              GButton(tr('Отмена'), variant: GButtonVariant.glass, onTap: () => Navigator.of(context).pop(false)),
            ]),
          ]),
        ));
    if (confirmed != true || !mounted) return;
    Library.instance.deleteProfile(profile.id);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.profile;
    return Panel(
      title: profile == null ? tr('Новый зритель') : tr('Зритель'),
      width: 520,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Center(child: ProfileAvatar(look: _look, size: 96)),
        const SizedBox(height: GSpace.l),
        _TextBox(controller: _name, hint: tr('Имя'), onSubmit: _save),
        const SizedBox(height: GSpace.l),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final emoji in ProfileLook.emojis)
            Pressable(
              onTap: () => setState(() => _look = ProfileLook(emoji, _look.pattern, _look.color)),
              child: Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: emoji == _look.emoji ? GColor.raised : const Color(0x00000000), borderRadius: BorderRadius.circular(10)),
                child: Text(emoji, style: const TextStyle(fontSize: 22)),
              ),
            ),
        ]),
        const SizedBox(height: GSpace.l),
        Row(children: [
          for (var i = 0; i < _lookColors.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Pressable(
                onTap: () => setState(() => _look = ProfileLook(_look.emoji, (_look.pattern + (i == _look.color ? 1 : 0)) % ProfileLook.patternCount, i)),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: _lookColors[i].$1,
                    shape: BoxShape.circle,
                    border: Border.all(color: i == _look.color ? GColor.textPrimary : const Color(0x00000000), width: 2),
                  ),
                ),
              ),
            ),
        ]),
        const SizedBox(height: GSpace.xl),
        Row(children: [
          GButton(tr('Готово'), onTap: _save),
          const Spacer(),
          if (profile != null && profile.id != ViewerProfile.main)
            GButton(tr('Удалить зрителя'), variant: GButtonVariant.plain, size: GButtonSize.medium, onTap: _delete),
        ]),
      ]),
    );
  }
}

class _TextBox extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final VoidCallback onSubmit;
  const _TextBox({required this.controller, required this.hint, required this.onSubmit});

  @override
  Widget build(BuildContext context) => Container(
        height: 46,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(color: GColor.raised, borderRadius: BorderRadius.circular(23)),
        child: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 30,
          onSubmitted: (_) => onSubmit(),
          style: GText.body.copyWith(fontSize: 15),
          cursorColor: GColor.textPrimary,
          decoration: InputDecoration(
            isCollapsed: true,
            counterText: '',
            border: InputBorder.none,
            hintText: hint,
            hintStyle: GText.body.copyWith(fontSize: 15, color: GColor.textTertiary),
          ),
        ),
      );
}
