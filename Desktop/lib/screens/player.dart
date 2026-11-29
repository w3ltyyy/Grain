import 'dart:async';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/l10n.dart';
import '../engine/player_launch.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'settings.dart';

/// What to play.
class PlaybackRequest {
  final Uri url;
  final String title;
  final String? subtitle;
  final Duration startAt;

  /// Called every few seconds and on close with the position and length,
  /// in seconds: the watch history.
  final void Function(double position, double duration)? onProgress;

  const PlaybackRequest({
    required this.url,
    required this.title,
    this.subtitle,
    this.startAt = Duration.zero,
    this.onProgress,
  });
}

/// Grain's own player on mpv (media_kit): MKV, HDR, every audio track and
/// subtitle format. The controls repeat Grain for Mac: title and actions on
/// top, the timeline and playback below, everything hides while you watch.
class PlayerScreen extends StatefulWidget {
  final PlaybackRequest request;
  final VoidCallback? onClose;
  const PlayerScreen({super.key, required this.request, this.onClose});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

/// The open player, for the integration test.
@visibleForTesting
Player? currentPlayer;

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player _player = Player(
    configuration: PlayerConfiguration(
      title: widget.request.title,
      // A torrent stream arrives unevenly: a deeper buffer smooths it out.
      bufferSize: 64 * 1024 * 1024,
    ),
  );
  late final VideoController _controller = VideoController(_player);
  Timer? _report;

  /// Not reported until the resume seek is done: the first frames at zero
  /// must not overwrite the saved place.
  bool _started = false;

  @override
  void initState() {
    super.initState();
    currentPlayer = _player;
    _start();
    _report = Timer.periodic(const Duration(seconds: 5), (_) => _reportProgress());
  }

  Future<void> _start() async {
    final startAt = widget.request.startAt;
    await _player.open(Media(widget.request.url.toString()), play: startAt == Duration.zero);
    if (startAt > Duration.zero) {
      await _player.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 30), onTimeout: () => Duration.zero);
      await _player.seek(startAt);
      await _player.play();
    }
    _started = true;
  }

  void _reportProgress() {
    final state = _player.state;
    if (!_started || state.duration <= Duration.zero) return;
    widget.request.onProgress?.call(state.position.inMilliseconds / 1000, state.duration.inMilliseconds / 1000);
  }

  @override
  void dispose() {
    _report?.cancel();
    _reportProgress();
    WakelockPlus.disable().catchError((_) {});
    _player.dispose();
    widget.onClose?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      body: Video(
        controller: _controller,
        fill: const Color(0xFF000000),
        controls: (state) => GrainControls(
          state: state,
          request: widget.request,
          onClose: () => Navigator.of(context).maybePop(),
        ),
      ),
    );
  }
}

class GrainControls extends StatefulWidget {
  final VideoState state;
  final PlaybackRequest request;
  final VoidCallback onClose;
  const GrainControls({super.key, required this.state, required this.request, required this.onClose});

  @override
  State<GrainControls> createState() => _GrainControlsState();
}

class _GrainControlsState extends State<GrainControls> {
  Player get _player => widget.state.widget.controller.player;

  final _subscriptions = <StreamSubscription>[];
  bool _visible = true;
  bool _playing = false;
  bool _buffering = true;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffer = Duration.zero;
  double _volume = 100;
  double _rate = 1;
  String? _error;
  Timer? _hide;
  double? _scrub;
  double? _hoverFraction;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    final state = _player.state;
    _playing = state.playing;
    _position = state.position;
    _duration = state.duration;
    _volume = state.volume;
    _rate = state.rate;
    _subscriptions.addAll([
      _player.stream.playing.listen((v) {
        setState(() {
          _playing = v;
          _scheduleHide();
        });
        // While a film plays the screen does not dim and no screensaver
        // starts; on pause the system is back to normal.
        (v ? WakelockPlus.enable() : WakelockPlus.disable()).catchError((_) {});
      }),
      _player.stream.buffering.listen((v) => setState(() => _buffering = v)),
      _player.stream.position.listen((v) => setState(() {
            _position = v;
            if (v > Duration.zero) _error = null;
          })),
      _player.stream.duration.listen((v) => setState(() => _duration = v)),
      _player.stream.buffer.listen((v) => setState(() => _buffer = v)),
      _player.stream.volume.listen((v) => setState(() => _volume = v)),
      _player.stream.rate.listen((v) => setState(() => _rate = v)),
      // mpv reports trouble that does not stop playback (no sound device,
      // a broken subtitle): only an error before the first frame is fatal.
      _player.stream.error.listen((v) {
        debugPrint('mpv: $v');
        if (_player.state.position == Duration.zero) setState(() => _error = v);
      }),
      _player.stream.completed.listen((done) {
        if (done) _setVisible(true);
      }),
    ]);
    _scheduleHide();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focus.requestFocus();
      _setVisible(true);
    });
  }

  @override
  void dispose() {
    for (final s in _subscriptions) {
      s.cancel();
    }
    _hide?.cancel();
    _focus.dispose();
    super.dispose();
  }

  /// Controls stay while paused, hide three seconds after the mouse stops.
  void _scheduleHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && _playing && _scrub == null) _setVisible(false);
    });
  }

  void _wake() {
    if (!_visible) _setVisible(true);
    _scheduleHide();
  }

  /// Subtitles rise above the controls while they are shown.
  void _setVisible(bool visible) {
    setState(() => _visible = visible);
    widget.state.setSubtitleViewPadding(EdgeInsets.only(bottom: visible ? 128 : 36), duration: GMotion.base);
  }

  void _seekBy(int seconds) {
    final target = _position + Duration(seconds: seconds);
    _player.seek(target < Duration.zero ? Duration.zero : (_duration > Duration.zero && target > _duration ? _duration : target));
    _wake();
  }

  void _setVolume(double value) {
    _player.setVolume(value.clamp(0, 100));
    _wake();
  }

  Future<void> _toggleFullscreen() => widget.state.toggleFullscreen();

  Future<void> _close() async {
    if (widget.state.isFullscreen()) await widget.state.exitFullscreen();
    widget.onClose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.keyK) {
      _player.playOrPause();
    } else if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.keyJ) {
      _seekBy(-10);
    } else if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.keyL) {
      _seekBy(10);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _setVolume(_volume + 5);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _setVolume(_volume - 5);
    } else if (key == LogicalKeyboardKey.keyM) {
      _setVolume(_volume > 0 ? 0 : 100);
    } else if (key == LogicalKeyboardKey.keyF) {
      _toggleFullscreen();
    } else if (key == LogicalKeyboardKey.escape) {
      widget.state.isFullscreen() ? widget.state.exitFullscreen() : _close();
    } else {
      return KeyEventResult.ignored;
    }
    _wake();
    return KeyEventResult.handled;
  }

  static String time(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _key,
      child: MouseRegion(
        cursor: _visible ? SystemMouseCursors.basic : SystemMouseCursors.none,
        onHover: (_) => _wake(),
        child: Stack(fit: StackFit.expand, children: [
          // Clicks on the picture itself live in their own layer under the
          // controls: an ancestor detector would compete with the buttons.
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              _player.playOrPause();
              _wake();
            },
            onDoubleTap: _toggleFullscreen,
          ),
          if (_buffering && _error == null)
            const IgnorePointer(
              child: Center(
                child: SizedBox(width: 44, height: 44, child: CircularProgressIndicator(strokeWidth: 3, color: Color(0xE6FFFFFF))),
              ),
            ),
          if (_error != null) Center(child: _errorView()),
          IgnorePointer(
            ignoring: !_visible,
            child: AnimatedOpacity(
              opacity: _visible ? 1 : 0,
              duration: GMotion.base,
              child: Stack(fit: StackFit.expand, children: [
                const IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xB3000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000)],
                        stops: [0, 0.18, 0.7, 1],
                      ),
                    ),
                  ),
                ),
                Positioned(left: 0, right: 0, top: 0, child: _topBar()),
                Positioned(left: 0, right: 0, bottom: 0, child: _bottomBar()),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _errorView() => Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.error_outline_rounded, size: 36, color: GColor.textSecondary),
        const SizedBox(height: GSpace.m),
        Text(tr('Не удалось воспроизвести видео'), style: GText.headline),
        const SizedBox(height: GSpace.l),
        GButton(tr('Открыть в другом плеере'), variant: GButtonVariant.glass, size: GButtonSize.medium, onTap: _openElsewhere),
      ]);

  Future<void> _openElsewhere() async {
    _player.pause();
    final name = await openInPlayer(widget.request.url, title: widget.request.title);
    if (!mounted) return;
    if (name == null) {
      Clipboard.setData(ClipboardData(text: widget.request.url.toString()));
      showToast(context, tr('Видеоплеер не найден, ссылка скопирована'));
    } else {
      showToast(context, fmt(tr('Фильм открыт в %s'), [name]));
    }
  }

  Widget _topBar() {
    // On macOS the window buttons sit in the corner: step aside.
    final mac = defaultTargetPlatform == TargetPlatform.macOS && !widget.state.isFullscreen();
    return Padding(
      padding: EdgeInsets.fromLTRB(mac ? 88 : 20, mac ? 6 : 14, 20, 0),
      child: Row(children: [
        GIconButton(Icons.keyboard_arrow_down_rounded, size: 40, tooltip: tr('Закрыть'), onTap: _close),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(widget.request.title, style: GText.headline.copyWith(fontSize: 17), maxLines: 1, overflow: TextOverflow.ellipsis),
            if (widget.request.subtitle != null) Text(widget.request.subtitle!, style: GText.caption.copyWith(color: GColor.onImageSecondary)),
          ]),
        ),
        GIconButton(Icons.subtitles_outlined, size: 40, tooltip: tr('Озвучка и субтитры'), onTap: _openTracks),
        const SizedBox(width: 8),
        GIconButton(Icons.open_in_new_rounded, size: 40, tooltip: tr('Открыть в другом плеере'), onTap: _openElsewhere),
        const SizedBox(width: 8),
        GIconButton(
          widget.state.isFullscreen() ? Icons.close_fullscreen_rounded : Icons.open_in_full_rounded,
          size: 40,
          tooltip: tr('Во весь экран'),
          onTap: _toggleFullscreen,
        ),
        const SizedBox(width: 8),
        GIconButton(Icons.close_rounded, size: 40, tooltip: tr('Закрыть'), onTap: _close),
      ]),
    );
  }

  Widget _bottomBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 22),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        _timeline(),
        const SizedBox(height: 10),
        Row(children: [
          Pressable(
            onTap: () => _seekBy(-10),
            tooltip: tr('Назад на 10 с'),
            child: const SizedBox(width: 40, height: 40, child: Icon(Icons.replay_10_rounded, size: 26, color: GColor.onImage)),
          ),
          const SizedBox(width: 8),
          Pressable(
            onTap: _player.playOrPause,
            pressedScale: 0.9,
            child: Container(
              width: 52,
              height: 52,
              decoration: const BoxDecoration(color: Color(0xE6F5F5F7), shape: BoxShape.circle),
              child: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 30, color: GColor.onPrimary),
            ),
          ),
          const SizedBox(width: 8),
          Pressable(
            onTap: () => _seekBy(10),
            tooltip: tr('Вперёд на 10 с'),
            child: const SizedBox(width: 40, height: 40, child: Icon(Icons.forward_10_rounded, size: 26, color: GColor.onImage)),
          ),
          const SizedBox(width: 18),
          Text.rich(
            TextSpan(children: [
              TextSpan(text: time(_scrub != null ? _duration * _scrub! : _position)),
              TextSpan(text: '  /  ${time(_duration)}', style: const TextStyle(color: GColor.onImageSecondary)),
            ]),
            style: GText.body.copyWith(fontWeight: FontWeight.w600, fontFeatures: GText.tabular, color: GColor.onImage),
          ),
          const Spacer(),
          Pressable(
            onTap: () {
              const rates = [1.0, 1.25, 1.5, 2.0, 0.75];
              final next = rates[(rates.indexOf(_rate) + 1) % rates.length];
              _player.setRate(next);
              _wake();
            },
            tooltip: tr('Скорость'),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(color: GColor.glass, borderRadius: BorderRadius.circular(16)),
              child: Text('${_rate == _rate.roundToDouble() ? _rate.toInt() : _rate}×',
                  style: GText.button.copyWith(fontSize: 13, color: GColor.onImage)),
            ),
          ),
          const SizedBox(width: 14),
          Pressable(
            onTap: () => _setVolume(_volume > 0 ? 0 : 100),
            child: Icon(
              _volume == 0 ? Icons.volume_off_rounded : (_volume < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded),
              size: 22,
              color: GColor.onImage,
            ),
          ),
          SizedBox(
            width: 110,
            child: SliderTheme(
              data: const SliderThemeData(
                trackHeight: 3,
                activeTrackColor: GColor.onImage,
                inactiveTrackColor: Color(0x4DFFFFFF),
                thumbColor: GColor.onImage,
                overlayShape: RoundSliderOverlayShape(overlayRadius: 0),
                thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6),
              ),
              child: Slider(value: _volume.clamp(0, 100), min: 0, max: 100, onChanged: _setVolume),
            ),
          ),
        ]),
      ]),
    );
  }

  /// The timeline: played, buffered, and the time under the mouse.
  Widget _timeline() {
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final total = _duration.inMilliseconds;
      final played = _scrub ?? (total > 0 ? _position.inMilliseconds / total : 0.0);
      final buffered = total > 0 ? (_buffer.inMilliseconds / total).clamp(0.0, 1.0) : 0.0;
      double fraction(double dx) => (dx / width).clamp(0.0, 1.0);
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        onHover: (e) => setState(() => _hoverFraction = fraction(e.localPosition.dx)),
        onExit: (_) => setState(() => _hoverFraction = null),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (e) => setState(() => _scrub = fraction(e.localPosition.dx)),
          onHorizontalDragUpdate: (e) => setState(() => _scrub = fraction(e.localPosition.dx)),
          onHorizontalDragEnd: (_) {
            final target = _scrub;
            setState(() => _scrub = null);
            if (target != null) _player.seek(_duration * target);
            _scheduleHide();
          },
          onTapUp: (e) {
            _player.seek(_duration * fraction(e.localPosition.dx));
            _wake();
          },
          child: SizedBox(
            height: 28,
            child: Stack(clipBehavior: Clip.none, alignment: Alignment.centerLeft, children: [
              Container(height: 5, decoration: BoxDecoration(color: const Color(0x40FFFFFF), borderRadius: BorderRadius.circular(3))),
              FractionallySizedBox(
                widthFactor: buffered,
                child: Container(height: 5, decoration: BoxDecoration(color: const Color(0x66FFFFFF), borderRadius: BorderRadius.circular(3))),
              ),
              FractionallySizedBox(
                widthFactor: played.clamp(0.0, 1.0),
                child: Container(height: 5, decoration: BoxDecoration(color: GColor.onImage, borderRadius: BorderRadius.circular(3))),
              ),
              Positioned(
                left: (played.clamp(0.0, 1.0) * width) - 8,
                child: Container(
                  width: 16,
                  height: 16,
                  decoration: const BoxDecoration(
                    color: GColor.onImage,
                    shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: Color(0x66000000), blurRadius: 6)],
                  ),
                ),
              ),
              if (_hoverFraction != null && total > 0)
                Positioned(
                  left: (_hoverFraction! * width - 30).clamp(0.0, width - 60),
                  bottom: 26,
                  child: Container(
                    width: 60,
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: GColor.glassStrong, borderRadius: BorderRadius.circular(12)),
                    child: Text(time(_duration * _hoverFraction!),
                        style: GText.caption.copyWith(color: GColor.onImage, fontWeight: FontWeight.w600, fontFeatures: GText.tabular)),
                  ),
                ),
            ]),
          ),
        ),
      );
    });
  }

  void _openTracks() {
    _hide?.cancel();
    showPanel(context, (_) => _TracksPanel(player: _player)).then((_) => _wake());
  }
}

/// Audio and subtitles: every track the file has.
class _TracksPanel extends StatefulWidget {
  final Player player;
  const _TracksPanel({required this.player});

  @override
  State<_TracksPanel> createState() => _TracksPanelState();
}

class _TracksPanelState extends State<_TracksPanel> {
  StreamSubscription? _tracks;
  StreamSubscription? _track;

  @override
  void initState() {
    super.initState();
    _tracks = widget.player.stream.tracks.listen((_) => setState(() {}));
    _track = widget.player.stream.track.listen((_) => setState(() {}));
  }

  @override
  void dispose() {
    _tracks?.cancel();
    _track?.cancel();
    super.dispose();
  }

  static String _languageName(String? code) => switch (code?.toLowerCase()) {
        'ru' || 'rus' => tr('Русский'),
        'en' || 'eng' => tr('Английский'),
        'uk' || 'ukr' => tr('Украинский'),
        'ja' || 'jpn' => tr('Японский'),
        'de' || 'ger' || 'deu' => tr('Немецкий'),
        'fr' || 'fre' || 'fra' => tr('Французский'),
        'es' || 'spa' => tr('Испанский'),
        null || '' || 'und' => '',
        _ => code!,
      };

  static String? _codec(String? codec) => switch (codec?.toLowerCase()) {
        null => null,
        'subrip' => 'SRT',
        'ass' || 'ssa' => 'ASS',
        'hdmv_pgs_subtitle' => 'PGS',
        'dvd_subtitle' => 'VobSub',
        'eac3' => 'E-AC3',
        'truehd' => 'TrueHD',
        final other => other.toUpperCase(),
      };

  static String _audioDetail(String? codec, String? channels, int? count) {
    final layout = switch (count) {
      1 => '1.0',
      2 => '2.0',
      6 => '5.1',
      8 => '7.1',
      _ => channels != null && !channels.contains('unknown') ? channels : null,
    };
    return [_codec(codec), layout].whereType<String>().join(' ');
  }

  String _label(String? title, String? language, int index) {
    final name = [if (title != null && title.isNotEmpty) title, _languageName(language)].where((p) => p.isNotEmpty).join(' · ');
    return name.isEmpty ? '${tr('Дорожка')} ${index + 1}' : name;
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.player.state;
    final audio = state.tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
    final subtitles = state.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').toList();
    // mpv reports "auto" until a track is picked by hand: that is the first one.
    var currentAudio = state.track.audio.id;
    if (currentAudio == 'auto' && audio.isNotEmpty) {
      currentAudio = (audio.where((t) => t.isDefault == true).firstOrNull ?? audio.first).id;
    }
    var currentSubtitle = state.track.subtitle.id;
    if (currentSubtitle == 'auto') {
      currentSubtitle = (subtitles.where((t) => t.isDefault == true).firstOrNull ?? subtitles.firstOrNull)?.id ?? 'no';
    }
    Widget row(String label, String? detail, bool selected, VoidCallback onTap) => Hover(builder: (context, hovering) {
          return Pressable(
            onTap: onTap,
            pressedScale: 0.99,
            child: AnimatedContainer(
              duration: GMotion.fast,
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(color: hovering ? GColor.raised : const Color(0x00000000), borderRadius: BorderRadius.circular(14)),
              child: Row(children: [
                Expanded(child: Text(label, style: GText.headline.copyWith(fontSize: 15), overflow: TextOverflow.ellipsis)),
                if (detail != null) Text(detail, style: GText.caption),
                const SizedBox(width: 10),
                SizedBox(width: 20, child: selected ? const Icon(Icons.check_rounded, size: 20, color: GColor.textPrimary) : null),
              ]),
            ),
          );
        });
    return Panel(
      title: tr('Озвучка и субтитры'),
      width: 620,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Озвучка'), style: GText.headline.copyWith(fontSize: 17)),
        const SizedBox(height: GSpace.s),
        for (var i = 0; i < audio.length; i++)
          row(
            _label(audio[i].title, audio[i].language, i),
            _audioDetail(audio[i].codec, audio[i].channels, audio[i].channelscount),
            audio[i].id == currentAudio,
            () => widget.player.setAudioTrack(audio[i]),
          ),
        const SizedBox(height: GSpace.l),
        Text(tr('Субтитры'), style: GText.headline.copyWith(fontSize: 17)),
        const SizedBox(height: GSpace.s),
        row(tr('Выключены'), null, currentSubtitle == 'no', () => widget.player.setSubtitleTrack(SubtitleTrack.no())),
        for (var i = 0; i < subtitles.length; i++)
          row(
            _label(subtitles[i].title, subtitles[i].language, i),
            _codec(subtitles[i].codec),
            subtitles[i].id == currentSubtitle,
            () => widget.player.setSubtitleTrack(subtitles[i]),
          ),
      ]),
    );
  }
}
