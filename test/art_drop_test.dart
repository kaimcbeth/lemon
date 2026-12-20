import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/ui/art_drop.dart';

Future<Uint8List> _png() async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 4, 4), Paint()..color = const Color(0xFFFF0000));
  final img = await rec.endRecording().toImage(4, 4);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

// A 1×1 GIF.
final _gif = Uint8List.fromList(const [
  0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x01, 0x00, 0x01, 0x00, 0x80, 0x00, 0x00, 0xFF, 0x00, 0x00, 0x00, 0x00, //
  0x00, 0x21, 0xF9, 0x04, 0x01, 0x00, 0x00, 0x00, 0x00, 0x2C, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, //
  0x00, 0x02, 0x02, 0x44, 0x01, 0x00, 0x3B,
]);

const _pasteboard = MethodChannel('pasteboard');

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('art-drop-test'));
  tearDown(() {
    tmp.deleteSync(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_pasteboard, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  void mockClipboard({Uint8List? image, List<String> files = const [], String? text}) {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(_pasteboard, (call) async => switch (call.method) {
          'image' => image,
          'files' => files,
          _ => null,
        });
    m.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return text == null ? null : {'text': text};
      if (call.method == 'Clipboard.hasStrings') return {'value': text != null};
      return null;
    });
  }

  testWidgets('JPEG and PNG are kept, other pictures become PNG, anything else is refused', (tester) async {
    await tester.runAsync(() async {
      final jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3]);
      expect((await artFromBytes(jpeg))!.mime, 'image/jpeg');
      final png = await _png();
      final keptPng = (await artFromBytes(png))!;
      expect(keptPng.mime, 'image/png');
      expect(keptPng.bytes, png);
      final fromGif = (await artFromBytes(_gif))!;
      expect(fromGif.mime, 'image/png');
      expect(fromGif.bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      expect(await artFromBytes(Uint8List.fromList(List.filled(50, 7))), isNull);
      expect(await artFromBytes(null), isNull);
    });
  });

  testWidgets('a picture file dropped on the box is taken; a song or a drop beside it is not', (tester) async {
    final png = (await tester.runAsync(_png))!;
    final picture = File('${tmp.path}/cover.png')..writeAsBytesSync(png);
    final song = File('${tmp.path}/song.mp3')..writeAsBytesSync([0x49, 0x44, 0x33, 0, 0, 0]);
    PickedArt? got;
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: ArtDropZone(
            onArt: (a) => got = a,
            child: SizedBox(key: key, width: 100, height: 100),
          ),
        ),
      ),
    ));
    final inside = tester.getCenter(find.byKey(key));
    const outside = Offset(400, 400);

    expect(ArtDrops.hover(outside), isFalse);
    expect(ArtDrops.hover(inside), isTrue);
    await tester.pump();
    expect(find.byIcon(Icons.add_photo_alternate_outlined), findsOneWidget);

    expect(ArtDrops.drop(outside, [picture.path]), isFalse);
    await tester.runAsync(() async {
      expect(ArtDrops.drop(inside, [song.path]), isTrue);
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    expect(got, isNull);
    expect(find.text("That isn't a picture"), findsOneWidget);

    await tester.runAsync(() async {
      expect(ArtDrops.drop(inside, [song.path, picture.path]), isTrue);
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    expect(got?.mime, 'image/png');
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a box under an open dialog does not take drops', (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Column(children: [
            ArtDropZone(onArt: (_) {}, child: SizedBox(key: key, width: 300, height: 300)),
            TextButton(
              onPressed: () => showDialog<void>(context: context, builder: (_) => const AlertDialog(title: Text('Hi'))),
              child: const Text('open'),
            ),
          ]),
        ),
      ),
    ));
    final inside = tester.getCenter(find.byKey(key));
    expect(ArtDrops.hover(inside), isTrue);
    ArtDrops.clear();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(ArtDrops.hover(inside), isFalse);
  });

  testWidgets('right-click → Paste takes the copied picture', (tester) async {
    final png = (await tester.runAsync(_png))!;
    mockClipboard(image: png);
    PickedArt? got;
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ArtDropZone(onArt: (a) => got = a, child: SizedBox(key: key, width: 120, height: 120)),
      ),
    ));
    await tester.tap(find.byKey(key), buttons: 2); // kSecondaryButton
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste'));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    expect(got?.bytes, png);
  });

  testWidgets('a copied picture file is pasted from its path', (tester) async {
    final png = (await tester.runAsync(_png))!;
    final picture = File('${tmp.path}/copied.png')..writeAsBytesSync(png);
    mockClipboard(files: [picture.path]);
    final art = await tester.runAsync(artFromClipboard);
    expect(art?.bytes, png);
  });

  testWidgets('Ctrl+V pastes a picture; with no picture copied, the text field gets the text', (tester) async {
    final png = (await tester.runAsync(_png))!;
    PickedArt? got;
    final field = TextEditingController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ArtPasteShortcut(
          onArt: (a) => got = a,
          child: TextField(controller: field, autofocus: true),
        ),
      ),
    ));
    await tester.pump();

    mockClipboard(image: png);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    expect(got?.bytes, png);
    expect(field.text, isEmpty);

    got = null;
    mockClipboard(text: 'Uni year 2');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    expect(got, isNull);
    expect(field.text, 'Uni year 2');
  });
}
