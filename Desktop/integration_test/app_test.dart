// Runs the real app on the machine it is built for (CI: Windows and Linux):
// walks the screens, starts the engine, plays a clip in the player, and
// saves screenshots and a report to GRAIN_SCREENS (default build/screens).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grain/data/models.dart';
import 'package:grain/engine/engine.dart';
import 'package:grain/main.dart' as app;
import 'package:grain/screens/player.dart';
import 'package:grain/screens/shell.dart';
import 'package:grain/ui/widgets.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final out = Directory(Platform.environment['GRAIN_SCREENS'] ?? 'build/screens')..createSync(recursive: true);
  final report = <String, Object?>{'platform': Platform.operatingSystem};

  Future<void> wait(WidgetTester tester, Duration duration) async {
    final end = DateTime.now().add(duration);
    while (DateTime.now().isBefore(end)) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
  }

  Future<void> shot(WidgetTester tester, String name) async {
    await tester.pump();
    await tester.runAsync(() async {
      final boundary = app.screenKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('${out.path}/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      // On Linux also what the X server shows: tells drawing problems from
      // capture problems.
      if (Platform.isLinux) {
        await Process.run('import', ['-window', 'root', '${out.path}/$name-x11.png']).catchError((_) => ProcessResult(0, 1, '', ''));
      }
    });
  }

  testWidgets('walks the app, starts the engine and plays a clip', (tester) async {
    await tester.runAsync(app.bootstrap);
    await tester.pumpWidget(const app.GrainApp());
    await wait(tester, const Duration(seconds: 10));
    await shot(tester, '1-home');

    final shell = tester.state<ShellState>(find.byType(Shell));
    for (final (tab, name) in [(AppTab.search, '2-search'), (AppTab.profile, '3-profile'), (AppTab.settings, '4-settings')]) {
      shell.select(tab);
      await wait(tester, const Duration(seconds: 4));
      await shot(tester, name);
    }

    shell.select(AppTab.home);
    shell.openTitle(const MediaSummary(id: 157336, kind: MediaKind.movie, title: '', originalTitle: '', overview: ''));
    await wait(tester, const Duration(seconds: 8));
    await shot(tester, '5-title');
    shell.back();
    await wait(tester, const Duration(seconds: 1));

    // The engine: the bundled TorrServer starts and answers.
    report['engineSupported'] = Engine.instance.isSupported;
    if (Engine.instance.isSupported) {
      try {
        await tester.runAsync(() => Engine.instance.ensureRunning());
        report['engine'] = Engine.instance.version;
      } catch (e) {
        report['engine'] = 'failed: $e';
      }
    }

    // The player: a local clip plays, with picture and sound tracks.
    final clip = Platform.environment['GRAIN_CLIP'] ?? '${Directory.current.path}/integration_test/assets/clip.mp4';
    report['clipExists'] = File(clip).existsSync();
    final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
    navigator.push(MaterialPageRoute<void>(
      builder: (_) => PlayerScreen(request: PlaybackRequest(url: Uri.file(clip), title: 'Grain')),
    ));
    await wait(tester, const Duration(seconds: 5));
    final player = currentPlayer;
    report['playerPosition'] = player?.state.position.inMilliseconds;
    report['videoWidth'] = player?.state.width;
    report['audioTracks'] = player?.state.tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').length;
    await shot(tester, '6-player');
    navigator.pop();
    await wait(tester, const Duration(seconds: 1));
    await tester.runAsync(() => Engine.instance.stop());

    // Linux experiment: one large frame drawn four ways, to find which
    // drawing path shows only a strip on some Linux GPUs.
    if (Platform.isLinux) {
      const url = 'https://image.tmdb.org/t/p/original/xJHokMbljvjADYdit5fK5VQsXEG.jpg';
      for (final (name, child) in [
        ('a-plain', Image.network(url, fit: BoxFit.cover)),
        ('e-remote', RemoteImage(Uri.parse(url))),
        ('f-list', ListView(children: [SizedBox(height: 800, child: RemoteImage(Uri.parse(url)))])),
        ('g-hero', ListView(children: [
          SizedBox(
            height: 800,
            child: Stack(fit: StackFit.expand, children: [
              RemoteImage(Uri.parse(url), alignment: Alignment.topRight),
              const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xE6000000), Color(0x00000000)]))),
            ]),
          ),
        ])),
        ('h-hero-plain', ListView(children: [
          SizedBox(
            height: 800,
            child: Stack(fit: StackFit.expand, children: [
              Image.network(url, fit: BoxFit.cover, alignment: Alignment.topRight),
              const DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xE6000000), Color(0x00000000)]))),
            ]),
          ),
        ])),
        ('i-opacity', Opacity(opacity: 0.99, child: Image.network(url, fit: BoxFit.cover))),
      ]) {
        navigator.push(MaterialPageRoute<void>(builder: (_) => ColoredBox(color: const Color(0xFF202020), child: child)));
        await wait(tester, const Duration(seconds: 6));
        await shot(tester, 'x-$name');
        navigator.pop();
        await wait(tester, const Duration(seconds: 1));
      }
    }

    File('${out.path}/report.json').writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
    expect(report['clipExists'], isTrue);
    expect((report['playerPosition'] as int?) ?? 0, greaterThan(500), reason: 'the clip did not play');
    if (Engine.instance.isSupported) expect('${report['engine']}', startsWith('MatriX'));
  });
}
