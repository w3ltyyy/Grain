import 'package:material_ui/material_ui.dart';

import '../core/l10n.dart';
import '../data/tmdb.dart';
import '../library/library.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'settings.dart';
import 'shell.dart';

/// The viewer: who it is, how much they watched, the diary and the list
/// for later. Like Grain for Mac.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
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

  static const _monthsRu = [
    'января', 'февраля', 'марта', 'апреля', 'мая', 'июня',
    'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря',
  ];
  static const _monthsEn = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  String _since(DateTime date) => L10n.isRu
      ? 'Смотрит с ${_monthsRu[date.month - 1]} ${date.year}'
      : 'Watching since ${_monthsEn[date.month - 1]} ${date.year}';

  String _day(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return tr('Сегодня');
    if (diff == 1) return tr('Вчера');
    final month = (L10n.isRu ? _monthsRu : _monthsEn)[date.month - 1];
    final text = L10n.isRu ? '${date.day} $month' : '$month ${date.day}';
    return date.year == now.year ? text : '$text ${date.year}';
  }

  Future<void> _rename() async {
    final controller = TextEditingController(text: _library.name);
    await showPanel(context, (context) => Panel(
          title: tr('Имя'),
          width: 440,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(color: GColor.raised, borderRadius: BorderRadius.circular(23)),
              child: TextField(
                controller: controller,
                autofocus: true,
                maxLength: 30,
                style: GText.body.copyWith(fontSize: 15),
                cursorColor: GColor.textPrimary,
                decoration: InputDecoration(
                  isCollapsed: true,
                  counterText: '',
                  border: InputBorder.none,
                  hintText: tr('Зритель'),
                  hintStyle: GText.body.copyWith(fontSize: 15, color: GColor.textTertiary),
                ),
                onSubmitted: (_) => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(height: GSpace.m),
            GButton(tr('Готово'), onTap: () => Navigator.of(context).pop()),
          ]),
        ));
    _library.rename(controller.text);
    controller.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shell = Shell.of(context);
    final stats = _library.stats;
    final diary = _library.diary.take(60).toList();
    final later = _library.watchlist;
    final name = _library.name.isEmpty ? tr('Зритель') : _library.name;
    return ListView(
      padding: const EdgeInsets.only(bottom: 120),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(GSpace.gutter, 96, GSpace.gutter, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Pressable(
                  onTap: _rename,
                  tooltip: tr('Изменить имя'),
                  child: Container(
                    width: 110,
                    height: 110,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: SweepGradient(colors: [Color(0xFF6E7BF2), Color(0xFF8C97F7), Color(0xFF6E7BF2)]),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      name.characters.first.toUpperCase(),
                      style: GText.display.copyWith(fontSize: 52, color: GColor.onImage),
                    ),
                  ),
                ),
                const SizedBox(height: GSpace.l),
                Pressable(onTap: _rename, child: Text(name, style: GText.display.copyWith(fontSize: 52))),
                const SizedBox(height: 4),
                Text(_since(_library.since ?? DateTime.now()), style: GText.body.copyWith(color: GColor.textSecondary)),
                const SizedBox(height: GSpace.xxl),
                _StatsCard(stats: stats, onFind: () => shell.select(AppTab.search)),
                const SizedBox(height: GSpace.xxl),
              ]),
            ),
          ),
        ),
        if (later.isNotEmpty) ...[
          Shelf(
            title: tr('Буду смотреть'),
            height: PosterCard.heightFor(GSize.poster),
            itemCount: later.length,
            itemBuilder: (context, i) => PosterCard(item: later[i], onTap: () => shell.openTitle(later[i])),
          ),
          const SizedBox(height: GSpace.xxl),
        ],
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: GSpace.gutter),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('Дневник'), style: GText.section),
                const SizedBox(height: GSpace.l),
                if (diary.isEmpty)
                  Row(children: [
                    Expanded(child: Text(tr('История просмотра пуста'), style: GText.body.copyWith(color: GColor.textSecondary))),
                    GButton(tr('Найти фильм'), icon: Icons.search_rounded, variant: GButtonVariant.glass,
                        size: GButtonSize.medium, onTap: () => shell.select(AppTab.search)),
                  ])
                else
                  for (var i = 0; i < diary.length; i++) ...[
                    if (i == 0 || _day(diary[i].updatedAt) != _day(diary[i - 1].updatedAt))
                      Padding(
                        padding: EdgeInsets.only(top: i == 0 ? 0 : GSpace.l, bottom: GSpace.s),
                        child: Text(_day(diary[i].updatedAt), style: GText.eyebrow),
                      ),
                    _DiaryRow(progress: diary[i], onOpen: () => shell.openTitle(diary[i].item)),
                  ],
              ]),
            ),
          ),
        ),
      ],
    );
  }
}

class _StatsCard extends StatelessWidget {
  final ({double seconds, int movies, int episodes}) stats;
  final VoidCallback onFind;
  const _StatsCard({required this.stats, required this.onFind});

  @override
  Widget build(BuildContext context) {
    final empty = stats.seconds < 60;
    final hours = stats.seconds / 3600;
    Widget figure(String value, String label) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(value, style: GText.display.copyWith(fontSize: 34, fontFeatures: GText.tabular)),
            const SizedBox(height: 2),
            Text(label, style: GText.callout),
          ]),
        );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(color: GColor.surface, borderRadius: BorderRadius.circular(GRadius.xl)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Статистика просмотра'), style: GText.headline.copyWith(fontSize: 20)),
        const SizedBox(height: GSpace.m),
        if (empty) ...[
          Text(tr('Появится после первого фильма или серии.'), style: GText.body.copyWith(color: GColor.textSecondary)),
          const SizedBox(height: GSpace.m),
          GButton(tr('Найти фильм'), icon: Icons.search_rounded, variant: GButtonVariant.glass,
              size: GButtonSize.medium, onTap: onFind),
        ] else
          Row(children: [
            figure(
              hours >= 1 ? hours.toStringAsFixed(hours >= 10 ? 0 : 1).replaceAll('.', L10n.isRu ? ',' : '.') : '${(stats.seconds / 60).round()}',
              hours >= 1 ? tr('часов просмотра') : tr('минут просмотра'),
            ),
            figure('${stats.movies}', plural(stats.movies, 'фильм', 'фильма', 'фильмов', en: 'movie', enMany: 'movies').split(' ').last),
            figure('${stats.episodes}', plural(stats.episodes, 'серия', 'серии', 'серий', en: 'episode', enMany: 'episodes').split(' ').last),
          ]),
      ]),
    );
  }
}

class _DiaryRow extends StatelessWidget {
  final WatchProgress progress;
  final VoidCallback onOpen;
  const _DiaryRow({required this.progress, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final item = progress.item;
    final detail = [
      if (progress.isSeries) 'S${progress.season} E${progress.episode}',
      if (progress.isFinished) tr('Досмотрено') else '${(progress.fraction * 100).round()}%',
    ].join(' · ');
    return Hover(builder: (context, hovering) {
      return Pressable(
        onTap: onOpen,
        pressedScale: 0.99,
        child: AnimatedContainer(
          duration: GMotion.fast,
          padding: const EdgeInsets.all(8),
          margin: const EdgeInsets.only(bottom: 4),
          decoration: BoxDecoration(
            color: hovering ? GColor.surface : const Color(0x00000000),
            borderRadius: BorderRadius.circular(GRadius.m),
          ),
          child: Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(width: 46, height: 69, child: RemoteImage(Tmdb.instance.image(item.posterPath, ImageSize.poster))),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item.title, style: GText.headline.copyWith(fontSize: 15.5), maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 3),
                Text(
                  [kindLabel(item.kind), if (item.year != null) '${item.year}'].join(' · '),
                  style: GText.caption,
                ),
              ]),
            ),
            Text(detail, style: GText.callout),
            const SizedBox(width: 8),
          ]),
        ),
      );
    });
  }
}
