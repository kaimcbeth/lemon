import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/downloads.dart';
import 'package:lemon/library.dart';
import 'package:lemon/soulseek/client.dart';
import 'package:lemon/soulseek/protocol.dart';
import 'package:lemon/soulseek/shares.dart';
import 'package:lemon/ui/soulseek_view.dart';

class _Settings extends LibraryStore {
  final Map<String, String> values = {};
  @override
  String? getSetting(String key) => values[key];
  @override
  void setSetting(String key, String value) => values[key] = value;
}

void main() {
  testWidgets('format chips filter the results and are remembered', (t) async {
    await t.binding.setSurfaceSize(const Size(1600, 900));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final client = SoulseekClient(ShareIndex());
    final lib = _Settings();
    final s = SearchSession('under your skin', 1)
      ..add(SearchResponse('flacfan', [SlskFile('m\\Lossless Skin\\1.flac', 27 << 20)], true, 5000000, 0))
      ..add(SearchResponse('mp3fan', [SlskFile('m\\Small Skin\\1.mp3', 8 << 20, bitrate: 320)], true, 2000000, 0));
    client.showDemo(s);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body:
            SoulseekView(client: client, library: lib, downloads: DownloadManager(client, lib), onOpenSettings: () {}),
      ),
    ));
    expect(find.text('Lossless Skin'), findsOneWidget);
    expect(find.text('Small Skin'), findsOneWidget);

    await t.tap(find.text('MP3 320  1'));
    await t.pumpAndSettle();
    expect(find.text('Lossless Skin'), findsNothing);
    expect(find.text('Small Skin'), findsOneWidget);
    expect(lib.values['slsk_formats'], 'MP3 320');

    await t.tap(find.text('All formats'));
    await t.pumpAndSettle();
    expect(find.text('Lossless Skin'), findsOneWidget);

    await t.tap(find.text('Best match'));
    await t.pumpAndSettle();
    await t.tap(find.text('Smallest').last);
    await t.pumpAndSettle();
    expect(lib.values['slsk_sort'], 'smallest');
    expect(t.getTopLeft(find.text('Small Skin')).dy, lessThan(t.getTopLeft(find.text('Lossless Skin')).dy));
  });
}
