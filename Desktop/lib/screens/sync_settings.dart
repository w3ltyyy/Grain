import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../core/device.dart';
import '../core/l10n.dart';
import '../library/library.dart';
import '../sync/sync.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'profile.dart';
import 'settings.dart';

// Sync settings and pairing, like Grain for Mac: show a code (QR for the
// iPhone camera and eight characters for typing) or enter one.

IconData deviceIcon(String name) {
  final lower = name.toLowerCase();
  if (lower.contains('iphone')) return Icons.phone_iphone_rounded;
  if (lower.contains('ipad')) return Icons.tablet_mac_rounded;
  if (lower.contains('imac') || lower.contains('studio') || lower.contains('mac mini')) return Icons.desktop_mac_rounded;
  return Icons.laptop_rounded;
}

class SyncPanel extends StatefulWidget {
  const SyncPanel({super.key});

  @override
  State<SyncPanel> createState() => _SyncPanelState();
}

class _SyncPanelState extends State<SyncPanel> {
  final _sync = LibrarySync.instance;
  final _library = Library.instance;

  @override
  void initState() {
    super.initState();
    _sync.addListener(_changed);
    _library.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _sync.removeListener(_changed);
    _library.removeListener(_changed);
    super.dispose();
  }

  String get _statusTitle {
    if (_sync.isSyncing) return tr('Синхронизация');
    if (_sync.lastError != null) return tr('Ошибка синхронизации');
    return _sync.lastSync == null ? tr('Ещё не синхронизировано') : tr('Синхронизировано');
  }

  String get _status {
    final error = _sync.lastError;
    if (error != null) return error;
    final last = _sync.lastSync;
    if (last == null) return '';
    final time = '${last.hour.toString().padLeft(2, '0')}:${last.minute.toString().padLeft(2, '0')}';
    return tr('В %s').replaceAll('%s', time);
  }

  Future<void> _unlink() async {
    final confirmed = await showPanel<bool>(context, (context) => Panel(
          title: tr('Отвязать это устройство?'),
          width: 460,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('Библиотека на этом устройстве останется, но перестанет обновляться с других.'),
                style: GText.body.copyWith(color: GColor.textSecondary)),
            const SizedBox(height: GSpace.l),
            Row(children: [
              GButton(tr('Отвязать'), onTap: () => Navigator.of(context).pop(true)),
              const SizedBox(width: GSpace.s),
              GButton(tr('Отмена'), variant: GButtonVariant.glass, onTap: () => Navigator.of(context).pop(false)),
            ]),
          ]),
        ));
    if (confirmed == true) await _sync.unlink();
  }

  @override
  Widget build(BuildContext context) {
    return Panel(
      title: tr('Синхронизация'),
      child: _sync.isLinked ? _linked() : _unlinked(),
    );
  }

  Widget _bubble(IconData icon) => Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(color: GColor.raised, shape: BoxShape.circle, border: Border.all(color: GColor.elevated, width: 3)),
        child: Icon(icon, size: 20, color: GColor.textPrimary),
      );

  Widget _unlinked() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          _bubble(Icons.laptop_rounded),
          Transform.translate(offset: const Offset(-8, 0), child: _bubble(Icons.phone_iphone_rounded)),
        ]),
        const SizedBox(height: GSpace.l),
        Text(tr('Одна библиотека на компьютере и iPhone'), style: GText.title.copyWith(fontSize: 20, letterSpacing: -0.4)),
        const SizedBox(height: 6),
        Text(tr('История, списки и источники — общие. Данные шифруются на устройстве.'),
            style: GText.body.copyWith(fontSize: 15, color: GColor.textSecondary)),
        const SizedBox(height: GSpace.l),
        Row(children: [
          Expanded(child: _wide(tr('Показать код'), Icons.qr_code_2_rounded, true, () => showPanel(context, (_) => const PairingPanel(showing: true)))),
          const SizedBox(width: GSpace.s),
          Expanded(child: _wide(tr('У меня есть код'), null, false, () => showPanel(context, (_) => const PairingPanel(showing: false)))),
        ]),
      ]);

  Widget _wide(String label, IconData? icon, bool primary, VoidCallback onTap) => Pressable(
        onTap: onTap,
        child: Container(
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: primary ? GColor.primaryFill : GColor.raised, borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 17, color: primary ? GColor.onPrimary : GColor.textPrimary), const SizedBox(width: 6)],
            Text(label, style: GText.button.copyWith(fontSize: 14, color: primary ? GColor.onPrimary : GColor.textPrimary)),
          ]),
        ),
      );

  Widget _device(IconData icon, String name, String? note, {bool accent = false, VoidCallback? onTap}) {
    final tile = Container(
      width: 128,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: GColor.raised, borderRadius: BorderRadius.circular(22)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: accent ? GColor.primaryFill : GColor.surface, shape: BoxShape.circle),
          child: Icon(icon, size: 20, color: accent ? GColor.onPrimary : GColor.textPrimary),
        ),
        const SizedBox(height: 10),
        Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: GText.headline.copyWith(fontSize: 14.5)),
        if (note != null) Text(note, maxLines: 1, style: GText.caption),
      ]),
    );
    return onTap == null ? tile : Pressable(onTap: onTap, pressedScale: 0.96, child: tile);
  }

  Widget _linked() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 10, runSpacing: 10, children: [
          _device(deviceIcon(deviceName), deviceName, tr('Это устройство')),
          for (final name in _sync.otherDevices) _device(deviceIcon(name), name, null),
          _device(Icons.add_rounded, tr('Добавить'), null, accent: true, onTap: () => showPanel(context, (_) => const PairingPanel(showing: true))),
        ]),
        const SizedBox(height: GSpace.l),
        Container(
          padding: const EdgeInsets.all(GSpace.l),
          decoration: BoxDecoration(color: GColor.raised, borderRadius: BorderRadius.circular(26)),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_statusTitle,
                    style: GText.headline.copyWith(fontSize: 17, color: _sync.lastError == null ? GColor.textPrimary : GColor.warning)),
                if (_status.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(_status, maxLines: 2, style: GText.callout.copyWith(fontSize: 14)),
                ],
              ]),
            ),
            Pressable(
              onTap: _sync.isSyncing ? null : _sync.syncNow,
              tooltip: tr('Синхронизировать сейчас'),
              pressedScale: 0.9,
              child: Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(color: GColor.surface, shape: BoxShape.circle),
                child: _sync.isSyncing
                    ? const Padding(padding: EdgeInsets.all(13), child: CircularProgressIndicator(strokeWidth: 2, color: GColor.textPrimary))
                    : const Icon(Icons.sync_rounded, size: 20, color: GColor.textPrimary),
              ),
            ),
          ]),
        ),
        if (_library.profiles.length > 1) ...[
          const SizedBox(height: GSpace.l),
          Text(tr('Зрители на этом устройстве'), style: GText.headline.copyWith(fontSize: 17)),
          const SizedBox(height: GSpace.s),
          for (final p in _library.profiles)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Opacity(
                  opacity: p.id == _library.activeProfile || !_library.hiddenProfiles.contains(p.id) ? 1 : 0.4,
                  child: ProfileAvatar(look: p.look, size: 40),
                ),
                const SizedBox(width: GSpace.m),
                Expanded(child: Text(viewerName(p), style: GText.headline.copyWith(fontSize: 16))),
                Switch(
                  value: p.id == _library.activeProfile || !_library.hiddenProfiles.contains(p.id),
                  onChanged: p.id == _library.activeProfile ? null : (on) => _library.setHidden(p.id, !on),
                  activeTrackColor: GColor.primaryFill,
                  activeThumbColor: GColor.onPrimary,
                  inactiveTrackColor: GColor.raised,
                  inactiveThumbColor: GColor.textTertiary,
                  trackOutlineColor: const WidgetStatePropertyAll(Color(0x00000000)),
                ),
              ]),
            ),
        ],
        const SizedBox(height: GSpace.l),
        Text(tr('Данные шифруются на устройстве.'), style: GText.callout.copyWith(fontSize: 14)),
        const SizedBox(height: GSpace.l),
        Pressable(
          onTap: _unlink,
          child: Container(
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: GColor.negative.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(24)),
            child: Text(tr('Отвязать это устройство'), style: GText.button.copyWith(color: GColor.negative)),
          ),
        ),
      ]);
}

// MARK: - Pairing

class PairingPanel extends StatefulWidget {
  /// Show this device's code, or enter another's.
  final bool showing;
  const PairingPanel({super.key, required this.showing});

  @override
  State<PairingPanel> createState() => _PairingPanelState();
}

class _PairingPanelState extends State<PairingPanel> {
  final _sync = LibrarySync.instance;
  late bool _showing = widget.showing;
  String? _code;
  String? _error;
  DateTime? _expires;
  Timer? _tick;
  Timer? _poll;
  int _knownDevices = 0;
  String? _linkedWith;
  bool _busy = false;
  final _input = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (_showing) _publish();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _poll?.cancel();
    _input.dispose();
    super.dispose();
  }

  Future<void> _publish() async {
    final code = PairingCode.generate();
    setState(() {
      _code = code;
      _error = null;
      _expires = DateTime.now().add(const Duration(minutes: 10));
    });
    _knownDevices = _sync.devices.length;
    _sync.ensureSpace();
    try {
      await _sync.publishCode(code);
    } catch (e) {
      if (mounted) {
        setState(() => _error = tr('Код не получилось выдать: %s. QR работает и без него.')
            .replaceAll('%s', e is SyncException ? e.message : '$e'));
      }
    }
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_expires != null && DateTime.now().isAfter(_expires!)) {
        _publish();
      } else {
        setState(() {});
      }
    });
    // The other device appears in the space: we are linked.
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 3), (_) async {
      await _sync.syncNow();
      if (!mounted) return;
      if (_sync.devices.length > _knownDevices) {
        _poll?.cancel();
        _tick?.cancel();
        setState(() => _linkedWith = _sync.otherDevices.lastOrNull);
      }
    });
  }

  Future<void> _redeem() async {
    final code = PairingCode.normalize(_input.text);
    if (code.length != PairingCode.length) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final name = await _sync.redeem(code);
      if (mounted) setState(() => _linkedWith = name ?? tr('другим устройством'));
    } catch (e) {
      if (mounted) setState(() => _error = e is SyncException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_linkedWith != null) return _done();
    return Panel(
      title: tr('Связать устройства'),
      width: 520,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        GSegmented<bool>(
          options: [(true, tr('Мой код')), (false, tr('Ввести код'))],
          value: _showing,
          onChanged: (value) {
            setState(() => _showing = value);
            if (value && _code == null) _publish();
          },
        ),
        const SizedBox(height: GSpace.l),
        Text(
          _showing
              ? tr('Наведите камеру iPhone на код или введите его на другом устройстве в «Синхронизации».')
              : tr('Код показан на другом устройстве в разделе «Синхронизация».'),
          style: GText.body.copyWith(fontSize: 15, color: GColor.textSecondary),
        ),
        const SizedBox(height: GSpace.l),
        if (_showing) _showingBody() else _enteringBody(),
        if (_error != null) ...[
          const SizedBox(height: GSpace.m),
          Text(_error!, style: GText.callout.copyWith(color: GColor.warning)),
        ],
      ]),
    );
  }

  Widget _showingBody() {
    final space = _sync.space;
    final code = _code;
    if (space == null || code == null) {
      return const SizedBox(height: 260, child: Center(child: CircularProgressIndicator(strokeWidth: 2, color: GColor.textSecondary)));
    }
    final left = _expires == null ? Duration.zero : _expires!.difference(DateTime.now());
    final seconds = left.inSeconds.clamp(0, 600);
    return Column(children: [
      Center(
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: const Color(0xFFFFFFFF), borderRadius: BorderRadius.circular(22)),
          child: SizedBox(width: 220, height: 220, child: CustomPaint(painter: _QrPainter(space.pairingLink(deviceName).toString()))),
        ),
      ),
      const SizedBox(height: GSpace.l),
      SelectableText(PairingCode.display(code),
          textAlign: TextAlign.center, style: GText.display.copyWith(fontSize: 38, letterSpacing: 4, fontFeatures: GText.tabular)),
      const SizedBox(height: 4),
      Text(tr('Код действует %s').replaceAll('%s', '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}'),
          style: GText.caption.copyWith(fontSize: 13)),
      const SizedBox(height: GSpace.l),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: GColor.textSecondary)),
        const SizedBox(width: 8),
        Text(tr('Ждём второе устройство'), style: GText.callout),
      ]),
    ]);
  }

  Widget _enteringBody() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: GColor.raised, borderRadius: BorderRadius.circular(20)),
          child: TextField(
            controller: _input,
            autofocus: true,
            textAlign: TextAlign.center,
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9 \-]')),
              LengthLimitingTextInputFormatter(10),
            ],
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _redeem(),
            style: GText.display.copyWith(fontSize: 30, letterSpacing: 4),
            cursorColor: GColor.textPrimary,
            decoration: InputDecoration(
              isCollapsed: true,
              border: InputBorder.none,
              hintText: 'K7Q2 M9XD',
              hintStyle: GText.display.copyWith(fontSize: 30, letterSpacing: 4, color: GColor.textTertiary.withValues(alpha: 0.4)),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(tr('Восемь символов, регистр не важен'), textAlign: TextAlign.center, style: GText.caption.copyWith(color: GColor.textTertiary)),
        const SizedBox(height: GSpace.l),
        Pressable(
          onTap: PairingCode.normalize(_input.text).length == 8 && !_busy ? _redeem : null,
          child: Container(
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: PairingCode.normalize(_input.text).length == 8 ? GColor.primaryFill : GColor.raised,
              borderRadius: BorderRadius.circular(24),
            ),
            child: _busy
                ? Row(mainAxisSize: MainAxisSize.min, children: [
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: GColor.onPrimary)),
                    const SizedBox(width: 8),
                    Text(tr('Связываем…'), style: GText.button.copyWith(color: GColor.onPrimary)),
                  ])
                : Text(tr('Связать'),
                    style: GText.button.copyWith(
                        color: PairingCode.normalize(_input.text).length == 8 ? GColor.onPrimary : GColor.textTertiary)),
          ),
        ),
      ]);

  Widget _done() => Panel(
        title: tr('Связано'),
        width: 480,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 56,
              height: 56,
              decoration: const BoxDecoration(color: GColor.positive, shape: BoxShape.circle),
              child: const Icon(Icons.check_rounded, size: 30, color: GColor.onImage),
            ),
          ]),
          const SizedBox(height: GSpace.l),
          Text(tr('С «%s» теперь одна библиотека: история, «Буду смотреть» и озвучки.').replaceAll('%s', _linkedWith!),
              style: GText.body.copyWith(fontSize: 16)),
          const SizedBox(height: GSpace.l),
          GButton(tr('Готово'), onTap: () {
            Navigator.of(context).pop();
            if (LibrarySync.instance.asksWhoIsWatching) {
              LibrarySync.instance.asksWhoIsWatching = false;
              showProfilePicker(context, firstTime: true);
            }
          }),
        ]),
      );
}

class _QrPainter extends CustomPainter {
  final String data;
  _QrPainter(this.data);

  late final QrImage _image = QrImage(QrCode(payload: QrPayload.fromString(data), errorCorrectLevel: QrErrorCorrectLevel.medium));

  @override
  void paint(Canvas canvas, Size size) {
    final count = _image.moduleCount;
    final cell = size.width / count;
    final paint = Paint()..color = const Color(0xFF000000);
    for (var r = 0; r < count; r++) {
      for (var c = 0; c < count; c++) {
        if (_image.isDark(r, c)) canvas.drawRect(Rect.fromLTWH(c * cell, r * cell, cell + 0.4, cell + 0.4), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.data != data;
}
