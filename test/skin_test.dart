import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/demo.dart';
import 'package:lemon/downloads.dart';
import 'package:lemon/library.dart';
import 'package:lemon/main.dart';
import 'package:lemon/player.dart';
import 'package:lemon/soulseek/client.dart';
import 'package:lemon/soulseek/shares.dart';
import 'package:lemon/ui/skin.dart';
import 'package:lemon/ui/widgets.dart';
import 'package:lemon/visualizer.dart';

void main() {
  tearDown(() => Skin.notifier.value = AppSkin.lemon);

  test('an unknown or missing skin setting falls back to Lemon', () {
    expect(AppSkin.parse(null), AppSkin.lemon);
    expect(AppSkin.parse('winamp'), AppSkin.lemon);
    expect(AppSkin.parse('aero'), AppSkin.aero);
  });

  testWidgets('Picking Frutiger Aero in Settings changes the app at once and is remembered', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('lemon-skin');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final lib = LibraryStore();
    await tester.runAsync(lib.open);
    lib.loadDemo(demoTracks());
    lib.setSetting('onboarded', '1');
    final client = SoulseekClient(ShareIndex());
    await tester.pumpWidget(LemonApp(
      library: lib,
      player: PlayerController(lib),
      client: client,
      downloads: DownloadManager(client, lib),
      onSharesChanged: () async {},
      analyzer: AudioAnalyzer(),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Search'), 'sat');
    await tester.pumpAndSettle();

    BoxDecoration backdrop() => tester
        .widget<DecoratedBox>(find.descendant(of: find.byType(SkinBackdrop), matching: find.byType(DecoratedBox)).first)
        .decoration as BoxDecoration;
    Color musicIcon() =>
        tester.widget<Icon>(find.descendant(of: find.byType(Sidebar), matching: find.byIcon(Icons.library_music))).color!;
    expect(backdrop().image, isNull);
    expect(musicIcon(), kLemonColor);

    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('skin-aero')));
    await tester.pumpAndSettle();
    expect(backdrop().image, isNotNull);
    expect(musicIcon(), isNot(kLemonColor));
    expect(lib.getSetting(kSkinSetting), 'aero');
    // Settings is still open and the search is still there behind it.
    expect(find.byType(SkinPicker), findsOneWidget);
    expect(find.text('sat'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('skin-lemon')));
    await tester.pumpAndSettle();
    expect(backdrop().image, isNull);
    expect(musicIcon(), kLemonColor);
    expect(lib.getSetting(kSkinSetting), 'lemon');
  });
}
