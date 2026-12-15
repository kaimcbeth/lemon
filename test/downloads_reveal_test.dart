import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/downloads.dart';
import 'package:lemon/library.dart';
import 'package:lemon/soulseek/client.dart';
import 'package:lemon/soulseek/protocol.dart';
import 'package:lemon/soulseek/shares.dart';
import 'package:lemon/ui/soulseek_view.dart';

void main() {
  testWidgets('double-clicking a finished download shows it in the library', (t) async {
    // A Mac-sized window (the test font is much wider than the real one).
    await t.binding.setSurfaceSize(const Size(1600, 800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final client = SoulseekClient(ShareIndex());
    final downloads = DownloadManager(client, LibraryStore());
    downloads.items
      ..add(DownloadItem('sharer', SlskFile('music\\Band\\Album\\01 Done.mp3', 1000), 'Album')
        ..state = DlState.done
        ..output = '/Music/Soulseek/Album/01 Done.mp3')
      ..add(DownloadItem('sharer', SlskFile('music\\Band\\Album\\02 Busy.mp3', 1000), 'Album')
        ..state = DlState.transferring);
    final revealed = <String>[];
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: DownloadsView(downloads: downloads, client: client, onReveal: revealed.add)),
    ));

    // Still downloading: nothing to show yet.
    await t.tap(find.text('02 Busy.mp3'));
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(find.text('02 Busy.mp3'));
    await t.pumpAndSettle();
    expect(revealed, isEmpty);

    await t.tap(find.text('01 Done.mp3'));
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(find.text('01 Done.mp3'));
    await t.pumpAndSettle();
    expect(revealed, ['/Music/Soulseek/Album/01 Done.mp3']);

    // The button does the same.
    await t.tap(find.byIcon(Icons.library_music));
    await t.pumpAndSettle(const Duration(milliseconds: 400));
    expect(revealed, hasLength(2));
    expect(find.byIcon(Icons.library_music), findsOneWidget);
  });
}
