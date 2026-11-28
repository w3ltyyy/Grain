import 'package:material_ui/material_ui.dart';

import 'screens/shell.dart';
import 'ui/tokens.dart';

void main() {
  runApp(const GrainApp());
}

class GrainApp extends StatelessWidget {
  const GrainApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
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
      home: const Shell(),
    );
  }
}
