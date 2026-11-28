import 'dart:ui' show AppExitResponse;

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'core/l10n.dart';
import 'engine/engine.dart';
import 'library/library.dart';
import 'sync/sync.dart';
import 'screens/settings.dart';
import 'screens/shell.dart';
import 'ui/tokens.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await bootstrap();
  runApp(const GrainApp());
}

/// Everything before the first frame; shared with the integration test.
Future<void> bootstrap() async {
  MediaKit.ensureInitialized();
  await AppSettings.instance.load();
  Engine.uploadEnabled = () => AppSettings.instance.shareUpload;
  await Library.instance.load();
  await LibrarySync.instance.load();
}

/// The whole window, for screenshots in the integration test.
final screenKey = GlobalKey();

class GrainApp extends StatefulWidget {
  const GrainApp({super.key});

  @override
  State<GrainApp> createState() => _GrainAppState();
}

class _GrainAppState extends State<GrainApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    AppSettings.instance.addListener(_changed);
    // The engine goes away with the window.
    _lifecycle = AppLifecycleListener(onExitRequested: () async {
      await Library.instance.save();
      await LibrarySync.instance.syncNow();
      await Engine.instance.stop();
      return AppExitResponse.exit;
    });
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _lifecycle.dispose();
    AppSettings.instance.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(key: screenKey, child: MaterialApp(
      title: 'Grain',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        fontFamily: 'Inter',
        scaffoldBackgroundColor: GColor.ground,
        colorScheme: const ColorScheme.dark(
          surface: GColor.ground,
          primary: GColor.primaryFill,
          onPrimary: GColor.onPrimary,
        ),
        splashFactory: NoSplash.splashFactory,
        highlightColor: const Color(0x00000000),
        hoverColor: const Color(0x00000000),
        textSelectionTheme: const TextSelectionThemeData(
          cursorColor: GColor.textPrimary,
          selectionColor: Color(0x55FFFFFF),
        ),
        tooltipTheme: TooltipThemeData(
          decoration: BoxDecoration(color: GColor.raised, borderRadius: BorderRadius.circular(8)),
          textStyle: GText.caption.copyWith(color: GColor.textPrimary),
        ),
      ),
      // A new language rebuilds every screen.
      home: Shell(key: ValueKey(L10n.lang)),
    ));
  }
}
