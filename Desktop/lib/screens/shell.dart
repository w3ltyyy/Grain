import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../core/env.dart';
import '../core/l10n.dart';
import '../data/models.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'home.dart';
import 'player.dart';
import 'profile.dart';
import 'search.dart';
import 'settings.dart';
import 'title.dart';

enum AppTab { home, search, profile, settings }

/// Window layout of the desktop app, like Grain for Mac: each tab keeps its
/// own stack of screens, the dock floats at the bottom, and a back button
/// appears in the corner once a screen is opened on top.
class Shell extends StatefulWidget {
  const Shell({super.key});

  static ShellState of(BuildContext context) => context.findAncestorStateOfType<ShellState>()!;

  @override
  State<Shell> createState() => ShellState();
}

class ShellState extends State<Shell> {
  /// Survives the rebuild after a language change: settings stay open.
  static AppTab _remembered = AppTab.home;
  AppTab _tab = _remembered;

  /// The open tab, for screens that react when they come forward.
  late final current = ValueNotifier(_tab);

  @override
  void initState() {
    super.initState();
    // Development: GRAIN_PLAY=<url> opens the player straight away.
    final play = env('GRAIN_PLAY') ?? Uri.base.queryParameters['play'];
    if (play != null && play.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => PlayerScreen(
              request: PlaybackRequest(
                url: Uri.parse(play),
                title: 'Grain',
                startAt: Duration(seconds: int.tryParse(env('GRAIN_PLAY_AT') ?? '') ?? 0),
              ),
            ),
          )));
    }
    // Development: GRAIN_OPEN=movie:10378 opens a title on start.
    final open = env('GRAIN_OPEN')?.split(':');
    if (open != null && open.length == 2 && int.tryParse(open[1]) != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => openTitle(MediaSummary(
            id: int.parse(open[1]),
            kind: open[0] == 'tv' ? MediaKind.tv : MediaKind.movie,
            title: '',
            originalTitle: '',
            overview: '',
          )));
    }
  }
  final _navigators = {for (final tab in AppTab.values) tab: GlobalKey<NavigatorState>()};
  final _depth = {for (final tab in AppTab.values) tab: 0};
  late final _observers = {for (final tab in AppTab.values) tab: _DepthObserver(() => _changed(tab))};

  void _changed(AppTab tab) {
    final depth = _observers[tab]!.depth;
    if (depth != _depth[tab]) setState(() => _depth[tab] = depth);
  }

  void select(AppTab tab) {
    if (tab == _tab) {
      // A second click on the tab returns to its root, like on the Mac.
      _navigators[tab]!.currentState?.popUntil((route) => route.isFirst);
      return;
    }
    setState(() => _tab = _remembered = tab);
    current.value = tab;
  }

  void openTitle(MediaSummary item) {
    _navigators[_tab]!.currentState?.push(TitleRoute(item));
  }

  /// Any screen into the current tab: "All" lists, genres.
  void push(Widget page) => _navigators[_tab]!.currentState?.push(PageRouteBuilder(
        transitionDuration: GMotion.gentle,
        reverseTransitionDuration: GMotion.base,
        pageBuilder: (_, _, _) => Material(color: GColor.ground, child: page),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween(begin: const Offset(0.03, 0), end: Offset.zero).animate(CurvedAnimation(parent: animation, curve: GMotion.emphasized)),
            child: child,
          ),
        ),
      ));

  void back() => _navigators[_tab]!.currentState?.maybePop();

  Widget _root(AppTab tab) => switch (tab) {
        AppTab.home => const HomeScreen(),
        AppTab.search => const SearchScreen(),
        AppTab.profile => const ProfileScreen(),
        AppTab.settings => const SettingsScreen(),
      };

  @override
  Widget build(BuildContext context) {
    final depth = _depth[_tab]!;
    return Scaffold(
      backgroundColor: GColor.ground,
      body: Stack(children: [
        for (final tab in AppTab.values)
          Offstage(
            offstage: tab != _tab,
            child: TickerMode(
              enabled: tab == _tab,
              child: Navigator(
                key: _navigators[tab],
                observers: [_observers[tab]!],
                onGenerateRoute: (_) => PageRouteBuilder(
                  pageBuilder: (_, _, _) => _root(tab),
                  transitionDuration: Duration.zero,
                ),
              ),
            ),
          ),
        Positioned(
          // On macOS the window buttons sit in the corner: step aside.
          left: defaultTargetPlatform == TargetPlatform.macOS ? 92 : 16,
          top: defaultTargetPlatform == TargetPlatform.macOS ? 8 : 14,
          child: AnimatedOpacity(
            opacity: depth > 0 ? 1 : 0,
            duration: GMotion.base,
            child: IgnorePointer(
              ignoring: depth == 0,
              child: GIconButton(Icons.chevron_left_rounded, size: 36, tooltip: tr('Назад'), onTap: back),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 20,
          child: Center(child: Dock(tab: _tab, onSelect: select)),
        ),
      ]),
    );
  }
}

/// Counts screens opened on top of a tab's root.
class _DepthObserver extends NavigatorObserver {
  final VoidCallback onChange;
  int depth = 0;
  _DepthObserver(this.onChange);

  void _set(int value) {
    depth = value < 0 ? 0 : value;
    WidgetsBinding.instance.addPostFrameCallback((_) => onChange());
  }

  @override
  void didPush(Route route, Route? previousRoute) {
    if (previousRoute != null) _set(depth + 1);
  }

  @override
  void didPop(Route route, Route? previousRoute) => _set(depth - 1);

  @override
  void didRemove(Route route, Route? previousRoute) => _set(depth - 1);
}

/// The floating panel: wordmark, sections and settings.
class Dock extends StatelessWidget {
  final AppTab tab;
  final ValueChanged<AppTab> onSelect;
  const Dock({super.key, required this.tab, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(26),
      child: BackdropFilter(
        // On Linux the blur under the dock broke large frames on software
        // rendering (only a strip at the top was drawn): no blur there.
        enabled: defaultTargetPlatform != TargetPlatform.linux,
        filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: GColor.glassStrong,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: GColor.hairlineStrong),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Padding(
              padding: EdgeInsets.only(left: 14, right: 10),
              child: Wordmark(size: 17),
            ),
            for (final (item, icon, label) in [
              (AppTab.home, Icons.video_library_outlined, tr('Главная')),
              (AppTab.search, Icons.search_rounded, tr('Поиск')),
              (AppTab.profile, Icons.account_circle_outlined, tr('Профиль')),
            ])
              _DockItem(icon: icon, label: label, selected: tab == item, onTap: () => onSelect(item)),
            Container(width: 1, height: 22, margin: const EdgeInsets.symmetric(horizontal: 8), color: GColor.hairlineStrong),
            Pressable(
              onTap: () => onSelect(AppTab.settings),
              tooltip: tr('Настройки'),
              child: AnimatedContainer(
                duration: GMotion.base,
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: tab == AppTab.settings ? GColor.primaryFill : const Color(0x00000000),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.settings_outlined,
                  size: 19,
                  color: tab == AppTab.settings ? GColor.onPrimary : GColor.textSecondary,
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _DockItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _DockItem({required this.icon, required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = selected ? GColor.onPrimary : GColor.textSecondary;
    return Pressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: GMotion.base,
        curve: GMotion.emphasized,
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 15),
        decoration: BoxDecoration(
          color: selected ? GColor.primaryFill : const Color(0x00000000),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 7),
          Text(label, style: GText.button.copyWith(color: color, fontSize: 14)),
        ]),
      ),
    );
  }
}

/// "Grain." — the wordmark with a dot.
class Wordmark extends StatelessWidget {
  final double size;
  const Wordmark({super.key, this.size = 26});

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(children: [
        const TextSpan(text: 'Grain'),
        TextSpan(text: '.', style: TextStyle(color: GColor.textPrimary.withValues(alpha: 0.9))),
      ]),
      style: TextStyle(
        fontFamily: 'Inter', fontSize: size, fontWeight: FontWeight.w900,
        letterSpacing: -0.6, color: GColor.textPrimary,
      ),
    );
  }
}
