import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../core/l10n.dart';
import '../data/models.dart';
import '../data/tmdb.dart';
import 'tokens.dart';

// MARK: - Images

/// Network image that fades in over a quiet surface instead of popping.
class RemoteImage extends StatelessWidget {
  final Uri? url;
  final BoxFit fit;
  final Alignment alignment;
  final Color placeholder;

  const RemoteImage(
    this.url, {
    super.key,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.placeholder = GColor.surface,
  });

  @override
  Widget build(BuildContext context) {
    final url = this.url;
    final base = ColoredBox(color: placeholder);
    if (url == null) return base;
    return Stack(fit: StackFit.expand, children: [
      base,
      Image.network(
        url.toString(),
        fit: fit,
        alignment: alignment,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
        frameBuilder: (context, child, frame, synchronous) {
          if (synchronous) return child;
          return AnimatedOpacity(
            opacity: frame == null ? 0 : 1,
            duration: GMotion.base,
            curve: GMotion.ease,
            child: child,
          );
        },
      ),
    ]);
  }
}

// MARK: - Pressable

/// Hover and press feedback for anything clickable: a gentle lift on hover,
/// a quick squeeze on press — no ink splashes.
class Pressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double pressedScale;
  final double hoverScale;
  final String? tooltip;

  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.pressedScale = 0.97,
    this.hoverScale = 1,
    this.tooltip,
  });

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final scale = _down ? widget.pressedScale : (_hover ? widget.hoverScale : 1.0);
    Widget child = MouseRegion(
      cursor: widget.onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() {
        _hover = false;
        _down = false;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap == null ? null : (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: scale,
          duration: _down ? const Duration(milliseconds: 90) : GMotion.base,
          curve: GMotion.emphasized,
          child: widget.child,
        ),
      ),
    );
    if (widget.tooltip != null) {
      child = Tooltip(message: widget.tooltip!, waitDuration: const Duration(milliseconds: 600), child: child);
    }
    return child;
  }
}

/// Hover state for a subtree.
class Hover extends StatefulWidget {
  final Widget Function(BuildContext context, bool hovering) builder;
  const Hover({super.key, required this.builder});

  @override
  State<Hover> createState() => _HoverState();
}

class _HoverState extends State<Hover> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: widget.builder(context, _hover),
      );
}

// MARK: - Buttons

enum GButtonVariant { primary, glass, plain, tinted }

enum GButtonSize { medium, large }

/// Capsule button. Primary is light on dark — visible over any frame.
class GButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final GButtonVariant variant;
  final GButtonSize size;
  final Color? tint;

  const GButton(
    this.label, {
    super.key,
    this.icon,
    this.onTap,
    this.variant = GButtonVariant.primary,
    this.size = GButtonSize.large,
    this.tint,
  });

  @override
  Widget build(BuildContext context) {
    final height = size == GButtonSize.large ? GSize.controlLarge : GSize.control;
    final (Color fill, Color text) = switch (variant) {
      GButtonVariant.primary => (GColor.primaryFill, GColor.onPrimary),
      GButtonVariant.tinted => (tint ?? GColor.primaryFill, _onTint(tint ?? GColor.primaryFill)),
      GButtonVariant.glass => (GColor.glass, GColor.onImage),
      GButtonVariant.plain => (const Color(0x00000000), GColor.onImage),
    };
    final content = Row(mainAxisSize: MainAxisSize.min, children: [
      if (icon != null) ...[
        Icon(icon, size: size == GButtonSize.large ? 20 : 17, color: text),
        const SizedBox(width: 6),
      ],
      Text(label, style: GText.button.copyWith(color: text, fontSize: size == GButtonSize.large ? 15 : 13.5)),
    ]);
    return Pressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: GMotion.base,
        height: height,
        padding: EdgeInsets.symmetric(horizontal: variant == GButtonVariant.plain ? 14 : (size == GButtonSize.large ? 24 : 16)),
        decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(height / 2)),
        // Hugs its label: a button in a wide column should not stretch.
        child: Center(widthFactor: 1, child: content),
      ),
    );
  }

  static Color _onTint(Color tint) => tint.computeLuminance() > 0.45 ? GColor.onPrimary : GColor.onImage;
}

/// Round icon button — glass over frames, raised on the page.
class GIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final double size;
  final bool glass;

  const GIconButton(this.icon, {super.key, this.onTap, this.tooltip, this.size = GSize.controlLarge, this.glass = true});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      tooltip: tooltip,
      pressedScale: 0.92,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: glass ? GColor.glass : GColor.raised,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: size * 0.46, color: GColor.onImage),
      ),
    );
  }
}

/// Icon actions grouped in one capsule: watchlist, download, share.
class ActionGroup extends StatelessWidget {
  final List<(IconData, String, VoidCallback?)> actions;
  const ActionGroup(this.actions, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: GSize.controlLarge,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(color: GColor.glass, borderRadius: BorderRadius.circular(GSize.controlLarge / 2)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final (icon, tip, onTap) in actions)
          Pressable(
            onTap: onTap,
            tooltip: tip,
            pressedScale: 0.88,
            child: SizedBox(width: 44, height: 44, child: Icon(icon, size: 21, color: GColor.onImage)),
          ),
      ]),
    );
  }
}

/// Segmented control: All / Movies / Series.
class GSegmented<T> extends StatelessWidget {
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;

  const GSegmented({super.key, required this.options, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: GColor.surface, borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final (option, label) in options)
          Pressable(
            onTap: () => onChanged(option),
            child: AnimatedContainer(
              duration: GMotion.base,
              curve: GMotion.emphasized,
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: option == value ? GColor.primaryFill : const Color(0x00000000),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Text(
                label,
                style: GText.button.copyWith(
                  fontSize: 13.5,
                  color: option == value ? GColor.onPrimary : GColor.textSecondary,
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

// MARK: - Sections

class SectionHeader extends StatelessWidget {
  final String title;
  final VoidCallback? onAll;
  const SectionHeader(this.title, {super.key, this.onAll});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: GSpace.gutter),
      child: Row(children: [
        Expanded(child: Text(title, style: GText.section)),
        if (onAll != null)
          Pressable(
            onTap: onAll,
            child: Row(children: [
              Text(tr('Все'), style: GText.button.copyWith(color: GColor.textSecondary, fontSize: 13.5)),
              const Icon(Icons.chevron_right_rounded, size: 18, color: GColor.textSecondary),
            ]),
          ),
      ]),
    );
  }
}

/// Horizontal row with a header. Arrows appear at the edges under the mouse:
/// on Windows a mouse wheel scrolls vertically, so the row needs them.
class Shelf extends StatefulWidget {
  final String? title;
  final VoidCallback? onAll;
  final double height;
  final int itemCount;
  final double spacing;
  final IndexedWidgetBuilder itemBuilder;

  const Shelf({
    super.key,
    this.title,
    this.onAll,
    required this.height,
    required this.itemCount,
    required this.itemBuilder,
    this.spacing = GSpace.l,
  });

  @override
  State<Shelf> createState() => _ShelfState();
}

class _ShelfState extends State<Shelf> {
  final _controller = ScrollController();
  bool _hover = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _page(int direction) {
    if (!_controller.hasClients) return;
    final width = _controller.position.viewportDimension * 0.8;
    _controller.animateTo(
      (_controller.offset + width * direction).clamp(0, _controller.position.maxScrollExtent),
      duration: GMotion.gentle,
      curve: GMotion.emphasized,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (widget.title != null) ...[
        SectionHeader(widget.title!, onAll: widget.onAll),
        const SizedBox(height: GSpace.m + 2),
      ],
      MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: SizedBox(
          height: widget.height,
          child: Stack(children: [
            ScrollConfiguration(
              behavior: const _DragScrollBehavior(),
              child: ListView.separated(
                controller: _controller,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: GSpace.gutter),
                itemCount: widget.itemCount,
                separatorBuilder: (_, _) => SizedBox(width: widget.spacing),
                itemBuilder: widget.itemBuilder,
              ),
            ),
            _edge(Alignment.centerLeft, Icons.chevron_left_rounded, -1),
            _edge(Alignment.centerRight, Icons.chevron_right_rounded, 1),
          ]),
        ),
      ),
    ]);
  }

  Widget _edge(Alignment alignment, IconData icon, int direction) {
    return Align(
      alignment: alignment,
      child: AnimatedOpacity(
        opacity: _hover ? 1 : 0,
        duration: GMotion.base,
        child: IgnorePointer(
          ignoring: !_hover,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: GIconButton(icon, size: 40, glass: false, onTap: () => _page(direction)),
          ),
        ),
      ),
    );
  }
}

/// Lets a mouse drag scroll horizontal rows, like a trackpad.
class _DragScrollBehavior extends ScrollBehavior {
  const _DragScrollBehavior();
  @override
  Set<ui.PointerDeviceKind> get dragDevices => {
        ui.PointerDeviceKind.touch,
        ui.PointerDeviceKind.trackpad,
        ui.PointerDeviceKind.mouse,
      };
  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;
}

// MARK: - Cards

String kindLabel(MediaKind kind) => kind == MediaKind.movie ? tr('Фильм') : tr('Сериал');

/// "2026 · Drama", with "Series ·" in front for series in mixed lists.
String cardSubtitle(MediaSummary item, {bool showKind = false}) {
  return [
    if (showKind && item.kind == MediaKind.tv) tr('Сериал'),
    if (item.year != null) '${item.year}',
    if (item.genreIds.isNotEmpty) ?genreLabel(item.genreIds.first),
  ].join(' · ');
}

/// Rating badge in the corner of a poster.
class RatingBadge extends StatelessWidget {
  final double value;
  const RatingBadge(this.value, {super.key});

  @override
  Widget build(BuildContext context) {
    final good = value >= 7.5;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(color: const Color(0xB3000000), borderRadius: BorderRadius.circular(7)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.star_rounded, size: 12, color: good ? GColor.positive : GColor.onImage),
        const SizedBox(width: 3),
        Text(
          value.toStringAsFixed(1),
          style: GText.caption.copyWith(
            color: GColor.onImage, fontWeight: FontWeight.w600, fontFeatures: GText.tabular,
          ),
        ),
      ]),
    );
  }
}

/// Poster with a title and a quiet caption below.
class PosterCard extends StatelessWidget {
  final MediaSummary item;
  final double width;
  final VoidCallback? onTap;
  final bool showKind;

  const PosterCard({super.key, required this.item, this.width = GSize.poster, this.onTap, this.showKind = true});

  static double heightFor(double width) => width * 1.5 + 46;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Pressable(
        onTap: onTap,
        hoverScale: 1.03,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AspectRatio(
            aspectRatio: 2 / 3,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(GRadius.l),
              child: Stack(fit: StackFit.expand, children: [
                RemoteImage(Tmdb.instance.image(item.posterPath, ImageSize.poster)),
                if (item.voteAverage > 0)
                  Positioned(left: 8, bottom: 8, child: RatingBadge(item.voteAverage)),
              ]),
            ),
          ),
          const SizedBox(height: 8),
          Text(item.title, style: GText.cardTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 2),
          Text(
            cardSubtitle(item, showKind: showKind),
            style: GText.caption.copyWith(color: GColor.textTertiary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ]),
      ),
    );
  }
}

/// Top-10 card: a huge number behind the poster's left edge.
class RankedCard extends StatelessWidget {
  final MediaSummary item;
  final int rank;
  final VoidCallback? onTap;
  static const posterWidth = 174.0;
  static const width = 276.0;

  const RankedCard({super.key, required this.item, required this.rank, this.onTap});

  static double get height => posterWidth * 1.5 + 46;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Pressable(
        onTap: onTap,
        hoverScale: 1.03,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned(
            left: 0,
            bottom: 34,
            child: ShaderMask(
              shaderCallback: (rect) => const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFB8B8BD), Color(0xFF3A3A3D)],
              ).createShader(rect),
              child: Text(
                '$rank',
                style: const TextStyle(
                  fontFamily: 'Inter', fontSize: 168, fontWeight: FontWeight.w900,
                  height: 0.8, letterSpacing: -10, color: Color(0xFFFFFFFF),
                ),
              ),
            ),
          ),
          Positioned(
            right: 0,
            top: 0,
            width: posterWidth,
            child: PosterCard(item: item, width: posterWidth),
          ),
        ]),
      ),
    );
  }
}

/// Genre tile on a frame from the genre itself; the genre color is only a glow.
class GenreTile extends StatelessWidget {
  final String name;
  final IconData icon;
  final Color tint;
  final String? backdropPath;
  final VoidCallback? onTap;
  final double width;

  const GenreTile({
    super.key,
    required this.name,
    required this.icon,
    required this.tint,
    this.backdropPath,
    this.onTap,
    this.width = 250,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Pressable(
        onTap: onTap,
        hoverScale: 1.03,
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(GRadius.l),
            child: Stack(fit: StackFit.expand, children: [
              RemoteImage(Tmdb.instance.image(backdropPath, ImageSize.backdrop)),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [const Color(0x00000000), tint.withValues(alpha: 0.18), const Color(0xCC000000)],
                    stops: const [0.3, 0.7, 1],
                  ),
                ),
              ),
              Positioned(
                left: 14,
                bottom: 12,
                right: 14,
                child: Row(children: [
                  Icon(icon, size: 17, color: GColor.onImage),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(name, style: GText.headline.copyWith(fontSize: 15.5), overflow: TextOverflow.ellipsis),
                  ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

// MARK: - States

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final String? action;
  final VoidCallback? onAction;

  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action, this.onAction});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(GSpace.xxl),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 44, color: GColor.textTertiary),
          const SizedBox(height: GSpace.l),
          Text(title, style: GText.section, textAlign: TextAlign.center),
          if (message != null) ...[
            const SizedBox(height: GSpace.s),
            Text(message!, style: GText.callout, textAlign: TextAlign.center),
          ],
          if (action != null) ...[
            const SizedBox(height: GSpace.xl),
            GButton(action!, onTap: onAction, size: GButtonSize.medium),
          ],
        ]),
      ),
    );
  }
}

/// Short message at the bottom of the window.
void showToast(BuildContext context, String message) {
  final overlay = Overlay.of(context, rootOverlay: true);
  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (context) => _Toast(message: message, onDone: () => entry.remove()),
  );
  overlay.insert(entry);
}

class _Toast extends StatefulWidget {
  final String message;
  final VoidCallback onDone;
  const _Toast({required this.message, required this.onDone});

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> {
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => setState(() => _visible = true));
    Future.delayed(const Duration(milliseconds: 2400), () {
      if (!mounted) return;
      setState(() => _visible = false);
      Future.delayed(GMotion.base, widget.onDone);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 96,
      child: IgnorePointer(
        child: Center(
          child: AnimatedSlide(
            offset: _visible ? Offset.zero : const Offset(0, 0.4),
            duration: GMotion.base,
            curve: GMotion.emphasized,
            child: AnimatedOpacity(
              opacity: _visible ? 1 : 0,
              duration: GMotion.base,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                decoration: BoxDecoration(
                  color: GColor.glassStrong,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: GColor.hairline),
                ),
                child: Text(widget.message, style: GText.body.copyWith(fontWeight: FontWeight.w500)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
