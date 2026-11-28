import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/config.dart';
import '../core/l10n.dart';
import '../core/storage.dart';
import '../engine/engine.dart';
import '../release/core.dart' show sizeText;
import '../sources/sources.dart';
import '../sync/sync.dart';
import 'sync_settings.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';

/// Viewer settings saved between launches.
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final instance = AppSettings._();

  /// Largest release Grain picks by itself, in gigabytes; 0 — no limit.
  int maxSizeGb = 40;

  /// 'system', 'ru' or 'en'.
  String language = 'system';

  /// Cam recordings are hidden unless asked for.
  bool allowScreeners = false;

  /// Give a little back while watching: peers answer in kind.
  bool shareUpload = true;

  Future<void> load() async {
    final json = await Storage.read('settings');
    maxSizeGb = (json?['maxSizeGb'] as num?)?.toInt() ?? 40;
    language = json?['language'] as String? ?? 'system';
    allowScreeners = json?['allowScreeners'] as bool? ?? false;
    shareUpload = json?['shareUpload'] as bool? ?? true;
    _applyLanguage();
  }

  Future<void> setAllowScreeners(bool value) async {
    allowScreeners = value;
    notifyListeners();
    await _save();
  }

  Future<void> setShareUpload(bool value) async {
    shareUpload = value;
    notifyListeners();
    await _save();
    await Engine.instance.applySettings();
  }

  void _applyLanguage() {
    if (Uri.base.queryParameters.containsKey('lang')) return;
    L10n.lang = switch (language) {
      'ru' => Lang.ru,
      'en' => Lang.en,
      _ => L10n.systemLang,
    };
  }

  Future<void> _save() => Storage.write('settings', {
        'maxSizeGb': maxSizeGb,
        'language': language,
        'allowScreeners': allowScreeners,
        'shareUpload': shareUpload,
      });

  Future<void> setMaxSize(int gb) async {
    maxSizeGb = gb;
    notifyListeners();
    await _save();
  }

  Future<void> setLanguage(String value) async {
    language = value;
    _applyLanguage();
    notifyListeners();
    await _save();
  }
}

// MARK: - Panel

/// A panel that grows over the window: settings details, release choice.
class Panel extends StatelessWidget {
  final String title;
  final Widget child;
  final double width;
  const Panel({super.key, required this.title, required this.child, this.width = 560});

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: math.min(width, MediaQuery.sizeOf(context).width - 48),
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height - 80),
        padding: const EdgeInsets.fromLTRB(26, 20, 20, 26),
        decoration: BoxDecoration(
          color: GColor.elevated,
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: GColor.hairline),
          boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 60, offset: Offset(0, 24))],
        ),
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(child: Text(title, style: GText.title.copyWith(fontSize: 28))),
              GIconButton(Icons.close_rounded, size: 32, glass: false, onTap: () => Navigator.of(context).maybePop()),
            ]),
            const SizedBox(height: GSpace.xl),
            Padding(padding: const EdgeInsets.only(right: 6), child: child),
          ]),
        ),
      ),
    );
  }
}

Future<T?> showPanel<T>(BuildContext context, Widget Function(BuildContext) builder) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: tr('Закрыть'),
    barrierColor: const Color(0x8C000000),
    transitionDuration: GMotion.base,
    pageBuilder: (context, _, _) => Center(child: builder(context)),
    transitionBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(parent: animation, curve: GMotion.emphasized);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(curved), child: child),
      );
    },
  );
}

// MARK: - Settings screen

/// Settings as a control board of tiles, like Grain for Mac: two columns of
/// groups, details grow into a panel from the row.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _sources = SourceStore.instance;
  final _engine = Engine.instance;
  final _settings = AppSettings.instance;

  @override
  void initState() {
    super.initState();
    _sources.load();
    for (final listenable in [_sources, _engine, _settings, LibrarySync.instance]) {
      listenable.addListener(_changed);
    }
    _measureCache();
  }

  void _changed() => setState(() {});

  int? _cacheBytes;

  Future<void> _measureCache() async {
    final bytes = await Engine.instance.cacheBytes();
    if (mounted) setState(() => _cacheBytes = bytes);
  }

  @override
  void dispose() {
    for (final listenable in [_sources, _engine, _settings, LibrarySync.instance]) {
      listenable.removeListener(_changed);
    }
    super.dispose();
  }

  String get _engineValue => switch (_engine.state) {
        EngineState.running => '${tr('Работает')} · ${_engine.version ?? ''}',
        EngineState.starting => tr('Запускается'),
        EngineState.failed => tr('Не запустился'),
        EngineState.unsupported => tr('Недоступен'),
        EngineState.stopped => _engine.isSupported ? tr('Запустится при просмотре') : tr('Недоступен'),
      };

  String get _languageValue => switch (_settings.language) {
        'ru' => 'Русский',
        'en' => 'English',
        _ => tr('Как в системе'),
      };

  @override
  Widget build(BuildContext context) {
    final left = [
      _Group(tr('Библиотека'), [
        SettingsRow(
          icon: Icons.cell_tower_rounded,
          title: tr('Источники'),
          value: _sources.isEmpty ? tr('Не добавлены') : '${_sources.enabled.length}',
          onTap: () => showPanel(context, (_) => const SourcesPanel()),
        ),
        SettingsRow(
          icon: Icons.sync_rounded,
          title: tr('Синхронизация'),
          value: !LibrarySync.instance.isLinked
              ? tr('Выключена')
              : LibrarySync.instance.otherDevices.isEmpty
                  ? tr('Включена')
                  : plural(LibrarySync.instance.otherDevices.length + 1, 'устройство', 'устройства', 'устройств',
                      en: 'device', enMany: 'devices'),
          onTap: () => showPanel(context, (_) => const SyncPanel()),
        ),
      ]),
      _Group(tr('Просмотр'), [
        SettingsRow(
          icon: Icons.storage_rounded,
          title: tr('Максимальный размер'),
          value: _settings.maxSizeGb == 0 ? tr('Без ограничения') : '${_settings.maxSizeGb} ${tr('ГБ')}',
          onTap: () => showPanel(context, (_) => const _SizePanel()),
        ),
        SettingsToggle(
          icon: Icons.videocam_rounded,
          title: tr('Записи с экрана кинотеатра'),
          value: _settings.allowScreeners,
          onChanged: _settings.setAllowScreeners,
        ),
        SettingsToggle(
          icon: Icons.swap_vert_rounded,
          title: tr('Раздавать при просмотре'),
          value: _settings.shareUpload,
          onChanged: _settings.setShareUpload,
        ),
      ]),
      _Group(tr('Хранилище'), [
        SettingsRow(
          icon: Icons.sd_storage_rounded,
          title: tr('Кэш'),
          value: _cacheBytes == null ? null : sizeText(_cacheBytes!),
          onTap: () => showPanel(context, (_) => const _CachePanel()).then((_) => _measureCache()),
        ),
      ]),
    ];
    final right = [
      _Group(tr('Оформление'), [
        SettingsRow(
          icon: Icons.language_rounded,
          title: tr('Язык'),
          value: _languageValue,
          onTap: () => showPanel(context, (_) => const _LanguagePanel()),
        ),
      ]),
      _Group(tr('Приложение'), [
        SettingsRow(
          icon: Icons.bolt_rounded,
          title: tr('Движок'),
          value: _engineValue,
          onTap: _engine.isSupported && _engine.state != EngineState.running
              ? () => _engine.ensureRunning().catchError((_) => _engine.client!)
              : null,
        ),
        SettingsRow(
          icon: Icons.info_outline_rounded,
          title: tr('О приложении'),
          value: 'Grain Desktop 0.1',
          onTap: () => showPanel(context, (_) => const _AboutPanel()),
        ),
      ]),
    ];
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth > 900;
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(0, 56, 0, 120),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: GSpace.xxl),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('Настройки'), style: GText.display.copyWith(fontSize: 40)),
                const SizedBox(height: GSpace.xl),
                if (wide)
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: left)),
                    const SizedBox(width: GSpace.l),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: right)),
                  ])
                else
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [...left, ...right]),
              ]),
            ),
          ),
        ),
      );
    });
  }
}

class _Group extends StatelessWidget {
  final String title;
  final List<Widget> rows;
  const _Group(this.title, this.rows);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: GSpace.xl),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: GText.headline.copyWith(fontSize: 17)),
        const SizedBox(height: GSpace.s + 2),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 6),
          decoration: BoxDecoration(color: GColor.surface, borderRadius: BorderRadius.circular(GRadius.xl)),
          child: Column(children: rows),
        ),
      ]),
    );
  }
}

class SettingsRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? value;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool showsChevron;
  const SettingsRow(
      {super.key, required this.icon, required this.title, this.value, this.onTap, this.trailing, this.showsChevron = true});

  @override
  Widget build(BuildContext context) {
    return Hover(builder: (context, hovering) {
      return Pressable(
        onTap: onTap,
        pressedScale: 0.99,
        child: AnimatedContainer(
          duration: GMotion.fast,
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: hovering && onTap != null ? GColor.raised : const Color(0x00000000),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(children: [
            Container(
              width: 36,
              height: 36,
              decoration: const BoxDecoration(color: GColor.raised, shape: BoxShape.circle),
              child: Icon(icon, size: 18, color: GColor.textSecondary),
            ),
            const SizedBox(width: 14),
            Expanded(child: Text(title, style: GText.headline.copyWith(fontSize: 15.5))),
            if (value != null)
              Text(value!, style: GText.body.copyWith(color: GColor.textSecondary, fontSize: 14.5)),
            ?trailing,
            if (onTap != null && showsChevron) ...[
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right_rounded, size: 20, color: GColor.textTertiary),
            ],
          ]),
        ),
      );
    });
  }
}

/// A row with a switch, like the Mac's settings toggles.
class SettingsToggle extends StatelessWidget {
  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;
  const SettingsToggle({super.key, required this.icon, required this.title, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return SettingsRow(
      icon: icon,
      title: title,
      onTap: () => onChanged(!value),
      showsChevron: false,
      trailing: Switch(
        value: value,
        onChanged: onChanged,
        activeTrackColor: GColor.primaryFill,
        activeThumbColor: GColor.onPrimary,
        inactiveTrackColor: GColor.raised,
        inactiveThumbColor: GColor.textTertiary,
        trackOutlineColor: const WidgetStatePropertyAll(Color(0x00000000)),
      ),
    );
  }
}

// MARK: - Sources panel

class SourcesPanel extends StatefulWidget {
  const SourcesPanel({super.key});

  @override
  State<SourcesPanel> createState() => _SourcesPanelState();
}

class _SourcesPanelState extends State<SourcesPanel> {
  final _store = SourceStore.instance;
  final _address = TextEditingController();
  final _key = TextEditingController();
  bool _adding = false;
  String? _error;
  String? _guide;

  @override
  void initState() {
    super.initState();
    _store.addListener(_changed);
    _address.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _store.removeListener(_changed);
    _address.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    setState(() {
      _adding = true;
      _error = null;
    });
    try {
      final found = await SourceProbe.detect(_address.text, _key.text.trim().isEmpty ? null : _key.text.trim());
      await _store.add(SourceConfig(
        id: SourceConfig.newId(),
        kind: found.kind,
        name: found.name,
        address: found.address,
        apiKey: found.apiKey,
      ));
      _address.clear();
      _key.clear();
    } catch (error) {
      _error = error.toString();
    }
    if (mounted) setState(() => _adding = false);
  }

  static const _guides = {
    'Jackett': 'Откройте Jackett, скопируйте адрес из строки браузера (обычно http://адрес-компьютера:9117) и API Key в правом верхнем углу.',
    'Prowlarr': 'В Prowlarr откройте индексатор → Torznab, скопируйте адрес вида http://адрес:9696/1/api и API Key из настроек.',
    'Stremio': 'Вставьте ссылку на дополнение — она заканчивается на manifest.json. Ключ не нужен.',
    'JacRed': 'Вставьте адрес сервера JacRed. Ключ нужен, только если сервер закрытый.',
  };

  @override
  Widget build(BuildContext context) {
    return Panel(
      title: tr('Источники'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final source in _store.all) ...[
          _SourceRow(source: source, status: _store.statuses[source.id]),
          const SizedBox(height: GSpace.s),
        ],
        if (_store.all.isNotEmpty) const SizedBox(height: GSpace.m),
        Text(tr('Новый источник'), style: GText.headline.copyWith(fontSize: 17)),
        const SizedBox(height: GSpace.m),
        _Field(controller: _address, icon: Icons.link_rounded, hint: tr('Адрес'), onSubmit: _add),
        const SizedBox(height: GSpace.s + 2),
        _Field(controller: _key, icon: Icons.key_rounded, hint: tr('Ключ доступа, если требуется'), onSubmit: _add, obscure: true),
        const SizedBox(height: GSpace.s + 2),
        Pressable(
          onTap: _address.text.trim().isEmpty || _adding ? null : _add,
          child: AnimatedContainer(
            duration: GMotion.base,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _address.text.trim().isEmpty ? GColor.raised : GColor.primaryFill,
              borderRadius: BorderRadius.circular(22),
            ),
            child: _adding
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: GColor.onPrimary))
                : Text(tr('Добавить'),
                    style: GText.button.copyWith(color: _address.text.trim().isEmpty ? GColor.textTertiary : GColor.onPrimary)),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: GSpace.s),
          Text(_error!, style: GText.callout.copyWith(color: GColor.negative)),
        ],
        const SizedBox(height: GSpace.xl),
        Text(tr('Как добавить'), style: GText.headline.copyWith(fontSize: 17)),
        const SizedBox(height: GSpace.m),
        Wrap(spacing: GSpace.s, runSpacing: GSpace.s, children: [
          for (final name in _guides.keys)
            Pressable(
              onTap: () => setState(() => _guide = _guide == name ? null : name),
              child: AnimatedContainer(
                duration: GMotion.base,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                decoration: BoxDecoration(
                  color: _guide == name ? GColor.primaryFill : GColor.raised,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(name, style: GText.button.copyWith(fontSize: 13.5, color: _guide == name ? GColor.onPrimary : GColor.textPrimary)),
              ),
            ),
        ]),
        AnimatedSize(
          duration: GMotion.base,
          curve: GMotion.emphasized,
          child: _guide == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: GSpace.m),
                  child: Text(tr(_guides[_guide]!), style: GText.callout.copyWith(color: GColor.textPrimary)),
                ),
        ),
        const SizedBox(height: GSpace.xl),
        Text(
          tr('Grain не содержит и не распространяет материалы. Используйте источники и материалы, на которые у вас есть права.'),
          style: GText.caption,
        ),
      ]),
    );
  }
}

class _SourceRow extends StatelessWidget {
  final SourceConfig source;
  final SourceStatus? status;
  const _SourceRow({required this.source, this.status});

  @override
  Widget build(BuildContext context) {
    final store = SourceStore.instance;
    final (Color dot, String state) = status == null
        ? (GColor.textTertiary, tr('Проверяем'))
        : status!.ok
            ? (GColor.positive, '${tr('Отвечает')} · ${status!.milliseconds} ${tr('мс')}')
            : (GColor.negative, status!.error ?? tr('Не отвечает'));
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: GColor.surface, borderRadius: BorderRadius.circular(GRadius.xl)),
      child: Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: const BoxDecoration(color: GColor.raised, shape: BoxShape.circle),
          child: const Icon(Icons.search_rounded, size: 20, color: GColor.textPrimary),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(source.name, style: GText.headline.copyWith(fontSize: 15.5), overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            Row(children: [
              Container(width: 7, height: 7, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
              const SizedBox(width: 6),
              Flexible(
                child: Text('${source.kind.label} · $state', style: GText.caption, overflow: TextOverflow.ellipsis),
              ),
            ]),
          ]),
        ),
        Switch(
          value: source.enabled,
          onChanged: (_) => store.toggle(source),
          activeTrackColor: GColor.primaryFill,
          activeThumbColor: GColor.onPrimary,
          inactiveTrackColor: GColor.raised,
          inactiveThumbColor: GColor.textTertiary,
          trackOutlineColor: const WidgetStatePropertyAll(Color(0x00000000)),
        ),
        const SizedBox(width: 4),
        Pressable(
          onTap: () => store.check(source),
          tooltip: tr('Проверить'),
          child: const SizedBox(width: 32, height: 32, child: Icon(Icons.refresh_rounded, size: 19, color: GColor.textSecondary)),
        ),
        Pressable(
          onTap: () => store.remove(source),
          tooltip: tr('Удалить'),
          child: const SizedBox(width: 32, height: 32, child: Icon(Icons.delete_outline_rounded, size: 19, color: GColor.textSecondary)),
        ),
      ]),
    );
  }
}

class _Field extends StatelessWidget {
  final TextEditingController controller;
  final IconData icon;
  final String hint;
  final VoidCallback onSubmit;
  final bool obscure;
  const _Field({required this.controller, required this.icon, required this.hint, required this.onSubmit, this.obscure = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(color: GColor.raised, borderRadius: BorderRadius.circular(23)),
      child: Row(children: [
        Icon(icon, size: 18, color: GColor.textTertiary),
        const SizedBox(width: 10),
        Expanded(
          child: TextField(
            controller: controller,
            obscureText: obscure,
            onSubmitted: (_) => onSubmit(),
            style: GText.body.copyWith(fontSize: 15),
            cursorColor: GColor.textPrimary,
            decoration: InputDecoration(
              isCollapsed: true,
              border: InputBorder.none,
              hintText: hint,
              hintStyle: GText.body.copyWith(fontSize: 15, color: GColor.textTertiary),
            ),
          ),
        ),
      ]),
    );
  }
}

// MARK: - Small panels

class _SizePanel extends StatelessWidget {
  const _SizePanel();

  /// What fits into that size — so the choice is clear.
  static const _options = [
    (3, 'HD'),
    (5, 'Full HD, сериалы'),
    (10, 'Full HD, фильмы'),
    (20, 'Full HD'),
    (40, '4K'),
    (80, '4K Remux'),
    (0, null),
  ];

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings.instance;
    return Panel(
      title: tr('Максимальный размер'),
      width: 460,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Раздачи тяжелее Grain сам не выбирает. Вручную их можно выбрать в «Перевод и качество».'), style: GText.callout),
        const SizedBox(height: GSpace.l),
        for (final (gb, fits) in _options)
          _Choice(
            label: gb == 0 ? tr('Без ограничения') : '$gb ${tr('ГБ')}',
            detail: fits == null ? null : tr(fits),
            selected: settings.maxSizeGb == gb,
            onTap: () {
              settings.setMaxSize(gb);
              Navigator.of(context).pop();
            },
          ),
      ]),
    );
  }
}

class _CachePanel extends StatefulWidget {
  const _CachePanel();

  @override
  State<_CachePanel> createState() => _CachePanelState();
}

class _CachePanelState extends State<_CachePanel> {
  int? _bytes;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    Engine.instance.cacheBytes().then((b) {
      if (mounted) setState(() => _bytes = b);
    });
  }

  Future<void> _clear() async {
    setState(() => _clearing = true);
    await Engine.instance.clearCache();
    final bytes = await Engine.instance.cacheBytes();
    if (mounted) {
      setState(() {
        _bytes = bytes;
        _clearing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final empty = (_bytes ?? 0) == 0;
    return Panel(
      title: tr('Кэш'),
      width: 460,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_bytes == null ? ' ' : sizeText(_bytes!),
            style: GText.display.copyWith(fontSize: 46, letterSpacing: -1.5, fontFeatures: GText.tabular)),
        const SizedBox(height: GSpace.s),
        Text(tr('Фрагменты для быстрого запуска и перемотки. Остановленный просмотр начинается с места без повторной загрузки.'),
            style: GText.body.copyWith(fontSize: 15, color: GColor.textSecondary)),
        const SizedBox(height: GSpace.l),
        Pressable(
          onTap: empty || _clearing ? null : _clear,
          child: Container(
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: empty ? GColor.raised : GColor.negative.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(24),
            ),
            child: _clearing
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: GColor.negative))
                : Text(tr('Очистить кэш'), style: GText.button.copyWith(color: empty ? GColor.textTertiary : GColor.negative)),
          ),
        ),
      ]),
    );
  }
}

class _LanguagePanel extends StatelessWidget {
  const _LanguagePanel();

  @override
  Widget build(BuildContext context) {
    final settings = AppSettings.instance;
    return Panel(
      title: tr('Язык'),
      width: 420,
      child: Column(children: [
        for (final (value, label) in [('system', tr('Как в системе')), ('ru', 'Русский'), ('en', 'English')])
          _Choice(
            label: label,
            selected: settings.language == value,
            onTap: () {
              Navigator.of(context).pop();
              settings.setLanguage(value);
            },
          ),
      ]),
    );
  }
}

class _Choice extends StatelessWidget {
  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback onTap;
  const _Choice({required this.label, required this.selected, required this.onTap, this.detail});

  @override
  Widget build(BuildContext context) {
    return Hover(builder: (context, hovering) {
      return Pressable(
        onTap: onTap,
        pressedScale: 0.99,
        child: AnimatedContainer(
          duration: GMotion.fast,
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: hovering ? GColor.raised : const Color(0x00000000),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(children: [
            Expanded(child: Text(label, style: GText.headline.copyWith(fontSize: 15.5))),
            if (detail != null) ...[Text(detail!, style: GText.callout.copyWith(fontSize: 14)), const SizedBox(width: 10)],
            SizedBox(width: 20, child: selected ? const Icon(Icons.check_rounded, size: 20, color: GColor.textPrimary) : null),
          ]),
        ),
      );
    });
  }
}

class _AboutPanel extends StatelessWidget {
  const _AboutPanel();

  @override
  Widget build(BuildContext context) {
    Widget link(String label, String url) => SettingsRow(
          icon: Icons.link_rounded,
          title: label,
          value: Uri.parse(url).host,
          onTap: () {
            Clipboard.setData(ClipboardData(text: url));
            showToast(context, tr('Ссылка скопирована'));
          },
        );
    return Panel(
      title: 'Grain Desktop',
      width: 480,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Кинотеатр для Windows и Linux: каталог, свои источники и встроенный торрент-движок. Открытый код, GPL-3.0.'),
            style: GText.callout),
        const SizedBox(height: GSpace.l),
        link(tr('Сайт'), Config.website),
        link('GitHub', Config.repository),
      ]),
    );
  }
}
