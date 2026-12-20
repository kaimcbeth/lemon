// Pictures for album art and playlist pictures from anywhere: dropped files, the clipboard
// (Cmd/Ctrl+V, or right-click → Paste) and web links.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;

import 'widgets.dart';

/// A picture ready to save: always JPEG or PNG, the two kinds every tag reader shows.
class PickedArt {
  const PickedArt(this.bytes, this.mime);
  final Uint8List bytes;
  final String mime;

  String get extension => mime == 'image/png' ? '.png' : '.jpg';

  /// Writes the picture to a new temporary file (for things that keep a picture as a file).
  Future<String> toTempFile() async {
    final dir = await Directory.systemTemp.createTemp('lemon-art-');
    final file = File(p.join(dir.path, 'picture$extension'));
    await file.writeAsBytes(bytes);
    return file.path;
  }
}

const _maxBytes = 40 * 1024 * 1024;
const _pictureExtensions = {'.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.tif', '.tiff', '.heic'};

bool _isJpeg(Uint8List b) => b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;
bool _isPng(Uint8List b) =>
    b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 && b[4] == 0x0D && b[5] == 0x0A;

/// [bytes] as a picture to save. JPEG and PNG are kept as they are; anything else Flutter can
/// read (WebP, GIF, BMP, …) becomes a PNG. Null when it isn't a picture.
Future<PickedArt?> artFromBytes(Uint8List? bytes) async {
  if (bytes == null || bytes.isEmpty || bytes.length > _maxBytes) return null;
  if (_isJpeg(bytes)) return PickedArt(bytes, 'image/jpeg');
  if (_isPng(bytes)) return PickedArt(bytes, 'image/png');
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
    frame.image.dispose();
    codec.dispose();
    if (png == null) return null;
    return PickedArt(png.buffer.asUint8List(), 'image/png');
  } catch (_) {
    return null;
  }
}

bool _isWebLink(String s) => s.startsWith('http://') || s.startsWith('https://');

Future<Uint8List?> _download(String url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.getUrl(Uri.parse(url));
    final res = await req.close().timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) return null;
    final out = BytesBuilder(copy: false);
    await for (final chunk in res.timeout(const Duration(seconds: 30))) {
      out.add(chunk);
      if (out.length > _maxBytes) return null;
    }
    return out.takeBytes();
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// A picture from a file path, a file:// link or a web link. Null when it isn't one.
Future<PickedArt?> artFromPath(String path) async {
  path = path.trim();
  if (path.isEmpty) return null;
  if (_isWebLink(path)) return artFromBytes(await _download(path));
  if (path.startsWith('file://')) {
    final uri = Uri.tryParse(path);
    if (uri == null) return null;
    path = uri.toFilePath();
  }
  try {
    final f = File(path);
    if (!f.existsSync() || f.lengthSync() > _maxBytes) return null;
    return await artFromBytes(await f.readAsBytes());
  } catch (_) {
    return null;
  }
}

/// The first picture among dropped files (or links).
Future<PickedArt?> artFromPaths(Iterable<String> paths) async {
  for (final path in paths) {
    final art = await artFromPath(path);
    if (art != null) return art;
  }
  return null;
}

/// Whether this platform can read pictures off the clipboard (the desktop apps).
bool get canPasteArt => Platform.isMacOS || Platform.isWindows || Platform.isLinux;

/// The picture on the clipboard: a copied picture file (from Finder or File Explorer), a copied
/// image (from a browser or an image app), or a copied link to an image. Null when there's none.
Future<PickedArt?> artFromClipboard() async {
  if (!canPasteArt) return null;
  try {
    // Copied files come first. For a copied file that isn't a picture, the clipboard's "image"
    // can be the file's icon, so that isn't taken either.
    final files = await Pasteboard.files();
    if (files.isNotEmpty) {
      final art = await artFromPaths(files);
      if (art != null) return art;
      if (!files.any((f) => _pictureExtensions.contains(p.extension(f).toLowerCase()))) return null;
    }
  } catch (_) {}
  try {
    final art = await artFromBytes(await Pasteboard.image);
    if (art != null) return art;
  } catch (_) {}
  try {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    if (text != null && !text.contains('\n') && (_isWebLink(text) || text.startsWith('file://') || p.isAbsolute(text))) {
      return await artFromPath(text);
    }
  } catch (_) {}
  return null;
}

bool _isCmdV(KeyEvent e) =>
    e is KeyDownEvent &&
    e.logicalKey == LogicalKeyboardKey.keyV &&
    (HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed);

/// Cmd+V (Ctrl+V elsewhere) anywhere inside [child] pastes a copied picture into [onArt].
/// With no picture on the clipboard, a text field that has the focus gets the usual paste.
class ArtPasteShortcut extends StatelessWidget {
  const ArtPasteShortcut({super.key, required this.onArt, required this.child});
  final ValueChanged<PickedArt> onArt;
  final Widget child;

  Future<void> _paste() async {
    final art = await artFromClipboard();
    if (art != null) {
      onArt(art);
      return;
    }
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx != null && ctx.mounted) {
      Actions.maybeInvoke(ctx, const PasteTextIntent(SelectionChangedCause.keyboard));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!canPasteArt) return child;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, e) {
        if (!_isCmdV(e)) return KeyEventResult.ignored;
        _paste();
        return KeyEventResult.handled;
      },
      child: child,
    );
  }
}

/// A picture box that takes a new picture: drop an image file (or a picture dragged from a
/// browser) on it, or right-click → Paste. The window's own drop target hands drops over through
/// [ArtDrops], so dropping a picture here doesn't also try to add it to the library as music.
class ArtDropZone extends StatefulWidget {
  const ArtDropZone({
    super.key,
    required this.onArt,
    required this.child,
    this.contextMenu = true,
    this.extraMenu = const [],
    this.radius = 8,
  });

  final ValueChanged<PickedArt> onArt;
  final Widget child;

  /// Right-click shows Paste (and [extraMenu]). Off where the box's parent has its own menu.
  final bool contextMenu;
  final List<(String, VoidCallback)> extraMenu;
  final double radius;

  @override
  State<ArtDropZone> createState() => ArtDropZoneState();
}

class ArtDropZoneState extends State<ArtDropZone> {
  bool _hover = false;
  bool _busy = false;
  String? _note;
  Timer? _noteTimer;

  @override
  void initState() {
    super.initState();
    ArtDrops._zones.add(this);
  }

  @override
  void dispose() {
    ArtDrops._zones.remove(this);
    _noteTimer?.cancel();
    super.dispose();
  }

  /// Whether a drop at [global] (window coordinates) lands here, on the page in front.
  bool _hits(Offset global) {
    if (!mounted) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    return (Offset.zero & box.size).contains(box.globalToLocal(global));
  }

  void _setHover(bool v) {
    if (_hover != v && mounted) setState(() => _hover = v);
  }

  void _say(String note) {
    _noteTimer?.cancel();
    setState(() => _note = note);
    _noteTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _note = null);
    });
  }

  Future<void> _take(Future<PickedArt?> art, String failed) async {
    setState(() => _busy = true);
    final a = await art;
    if (!mounted) return;
    setState(() => _busy = false);
    if (a == null) {
      _say(failed);
    } else {
      widget.onArt(a);
    }
  }

  /// Takes the first picture among [paths], as dropped.
  Future<void> takePaths(List<String> paths) => _take(artFromPaths(paths), "That isn't a picture");

  /// Takes the picture on the clipboard.
  Future<void> paste() => _take(artFromClipboard(), 'No picture copied');

  Future<void> _menu(Offset position) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice = await showMenu<int>(
      context: context,
      position: RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        if (canPasteArt) const PopupMenuItem(value: -1, child: Text('Paste')),
        for (var i = 0; i < widget.extraMenu.length; i++)
          PopupMenuItem(value: i, child: Text(widget.extraMenu[i].$1)),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice == -1) {
      await paste();
    } else {
      widget.extraMenu[choice].$2();
    }
  }

  @override
  Widget build(BuildContext context) {
    final menu = widget.contextMenu && (canPasteArt || widget.extraMenu.isNotEmpty);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: menu ? (d) => _menu(d.globalPosition) : null,
      child: Stack(children: [
        widget.child,
        if (_hover || _busy || _note != null)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(widget.radius),
                  border: _hover ? Border.all(color: kLemonColor, width: 3) : null,
                ),
                alignment: Alignment.center,
                padding: const EdgeInsets.all(6),
                child: _busy
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                    : _hover
                        ? const Icon(Icons.add_photo_alternate_outlined, color: kLemonColor, size: 34)
                        : Text(_note!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 12, color: Colors.white70)),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Routes drags over the window to the picture box under the pointer.
abstract final class ArtDrops {
  static final _zones = <ArtDropZoneState>{};

  static ArtDropZoneState? _at(Offset global) {
    ArtDropZoneState? hit;
    for (final z in _zones) {
      if (z._hits(global)) hit = z; // The last one added is the innermost (or newest) box.
    }
    return hit;
  }

  /// A drag moved to [global]: lights up the box under it. True when there is one.
  static bool hover(Offset global) {
    final hit = _at(global);
    for (final z in _zones) {
      z._setHover(identical(z, hit));
    }
    return hit != null;
  }

  /// The drag left the window.
  static void clear() {
    for (final z in _zones) {
      z._setHover(false);
    }
  }

  /// Something was dropped at [global]: true when a picture box took it.
  static bool drop(Offset global, List<String> paths) {
    final hit = _at(global);
    clear();
    if (hit == null) return false;
    hit.takePaths(paths);
    return true;
  }
}
