// A full-window music visualiser in the spirit of early-2000s media players:
// feedback trails, swirling colour, spectrum bars. All effects are original.
//
// The audio is analysed once per song (FFmpeg decodes it to raw samples, then
// an FFT on a background isolate), and the visuals follow the playback position.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'library.dart';
import 'player.dart';

const kBands = 24;
const kFps = 30;
const _sampleRate = 11025;

class Spectrum {
  Spectrum(this.frames, this.bands, this.levels);
  final int frames;
  final Float32List bands; // frames * kBands, 0..1
  final Float32List levels; // frames, 0..1

  int _frame(Duration pos) => (pos.inMilliseconds * kFps ~/ 1000).clamp(0, math.max(0, frames - 1));
  double band(Duration pos, int b) => frames == 0 ? 0 : bands[_frame(pos) * kBands + b];
  double level(Duration pos) => frames == 0 ? 0 : levels[_frame(pos)];
}

// ---------------------------------------------------------------- analysis

void _fft(Float64List re, Float64List im) {
  final n = re.length;
  for (var i = 1, j = 0; i < n; i++) {
    var bit = n >> 1;
    for (; (j & bit) != 0; bit >>= 1) {
      j ^= bit;
    }
    j ^= bit;
    if (i < j) {
      final tr = re[i];
      re[i] = re[j];
      re[j] = tr;
      final ti = im[i];
      im[i] = im[j];
      im[j] = ti;
    }
  }
  for (var len = 2; len <= n; len <<= 1) {
    final ang = -2 * math.pi / len;
    final wr = math.cos(ang), wi = math.sin(ang);
    for (var i = 0; i < n; i += len) {
      var cr = 1.0, ci = 0.0;
      for (var k = 0; k < len ~/ 2; k++) {
        final ar = re[i + k], ai = im[i + k];
        final br = re[i + k + len ~/ 2] * cr - im[i + k + len ~/ 2] * ci;
        final bi = re[i + k + len ~/ 2] * ci + im[i + k + len ~/ 2] * cr;
        re[i + k] = ar + br;
        im[i + k] = ai + bi;
        re[i + k + len ~/ 2] = ar - br;
        im[i + k + len ~/ 2] = ai - bi;
        final ncr = cr * wr - ci * wi;
        ci = cr * wi + ci * wr;
        cr = ncr;
      }
    }
  }
}

/// Turns raw mono 16-bit samples into per-frame band energies.
Spectrum analyzeSamples(Int16List samples) {
  const n = 512;
  final hop = _sampleRate / kFps;
  final frames = math.max(0, ((samples.length - n) / hop).floor());
  final bands = Float32List(frames * kBands);
  final levels = Float32List(frames);
  final window = Float64List.fromList([for (var i = 0; i < n; i++) 0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1))]);
  // Log-spaced band edges over bins 1..255.
  final edges = <int>[for (var b = 0; b <= kBands; b++) math.pow(255, b / kBands).round().clamp(1, 255).toInt()];
  final re = Float64List(n), im = Float64List(n);
  for (var f = 0; f < frames; f++) {
    final start = (f * hop).round();
    var sum = 0.0;
    for (var i = 0; i < n; i++) {
      final v = samples[start + i] / 32768.0;
      sum += v * v;
      re[i] = v * window[i];
      im[i] = 0;
    }
    levels[f] = math.sqrt(sum / n).toDouble();
    _fft(re, im);
    for (var b = 0; b < kBands; b++) {
      final lo = edges[b], hi = math.max(edges[b] + 1, edges[b + 1]);
      var m = 0.0;
      for (var k = lo; k < hi && k < n ~/ 2; k++) {
        m += math.sqrt(re[k] * re[k] + im[k] * im[k]);
      }
      m /= (hi - lo);
      bands[f * kBands + b] = ((math.log(m + 1e-6) / math.ln10 + 1.8) / 3.2).clamp(0.0, 1.0).toDouble();
    }
  }
  // Normalise so loud parts reach near the top.
  double pct(Float32List xs, double q) {
    if (xs.isEmpty) return 1;
    final s = Float32List.fromList(xs)..sort();
    return math.max(0.05, s[(s.length * q).floor().clamp(0, s.length - 1)]);
  }

  final pb = pct(bands, 0.97), pl = pct(levels, 0.97);
  for (var i = 0; i < bands.length; i++) {
    bands[i] = (bands[i] / pb * 0.92).clamp(0.0, 1.0);
  }
  for (var i = 0; i < levels.length; i++) {
    levels[i] = (levels[i] / pl * 0.92).clamp(0.0, 1.0);
  }
  return Spectrum(frames, bands, levels);
}

class AudioAnalyzer {
  final Map<int, Spectrum> _cache = {};
  final Map<int, Future<Spectrum?>> _pending = {};

  Spectrum? cached(Track t) => _cache[t.id];

  Future<Spectrum?> analyze(Track t) {
    final have = _cache[t.id];
    if (have != null) return Future.value(have);
    return _pending[t.id] ??= _run(t).whenComplete(() => _pending.remove(t.id));
  }

  Future<Spectrum?> _run(Track t) async {
    try {
      final dir = await getTemporaryDirectory();
      final raw = p.join(dir.path, 'lemon-vis-${t.id}.raw');
      final session = await FFmpegKit.executeWithArguments(
          ['-y', '-hide_banner', '-i', t.path, '-vn', '-ac', '1', '-ar', '$_sampleRate', '-f', 's16le', raw]);
      if (!ReturnCode.isSuccess(await session.getReturnCode())) return null;
      final spec = await Isolate.run(() {
        final bytes = File(raw).readAsBytesSync();
        final samples = Int16List.view(bytes.buffer, bytes.offsetInBytes, bytes.lengthInBytes ~/ 2);
        return analyzeSamples(samples);
      });
      try {
        await File(raw).delete();
      } catch (_) {}
      if (_cache.length > 8) _cache.remove(_cache.keys.first);
      _cache[t.id] = spec;
      return spec;
    } catch (_) {
      return null;
    }
  }
}

// ---------------------------------------------------------------- screen

enum VisPreset {
  swirl('Lemon Swirl'),
  bars('Battery Acid'),
  tunnel('Star Tunnel'),
  waves('Liquid Neon');

  const VisPreset(this.title);
  final String title;
}

Future<void> openVisualizer(BuildContext context, PlayerController player, AudioAnalyzer analyzer,
    {bool demo = false, int preset = 0}) {
  return Navigator.of(context).push(PageRouteBuilder(
    opaque: true,
    pageBuilder: (_, __, ___) => VisualizerScreen(player: player, analyzer: analyzer, demo: demo, initialPreset: preset),
    transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
  ));
}

class VisualizerScreen extends StatefulWidget {
  const VisualizerScreen(
      {super.key, required this.player, required this.analyzer, this.demo = false, this.initialPreset = 0});
  final int initialPreset;
  final PlayerController player;
  final AudioAnalyzer analyzer;
  final bool demo;

  @override
  State<VisualizerScreen> createState() => _VisualizerScreenState();
}

class _VisualizerScreenState extends State<VisualizerScreen> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  ui.Image? _frame;
  Size _renderSize = Size.zero;
  late int _preset = widget.initialPreset;
  double _t = 0;
  Duration _lastTick = Duration.zero;
  final List<double> _bands = List.filled(kBands, 0);
  final List<double> _peaks = List.filled(kBands, 0);
  double _level = 0;
  Spectrum? _spec;
  int? _specFor;
  DateTime _labelUntil = DateTime.now().add(const Duration(seconds: 4));

  VisPreset get preset => VisPreset.values[_preset];

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick)..start();
    widget.player.addListener(_trackChanged);
    _trackChanged();
  }

  @override
  void dispose() {
    widget.player.removeListener(_trackChanged);
    _ticker.dispose();
    _frame?.dispose();
    super.dispose();
  }

  void _trackChanged() {
    final t = widget.player.current;
    if (t == null || t.id == _specFor) return;
    _specFor = t.id;
    _spec = widget.analyzer.cached(t);
    _labelUntil = DateTime.now().add(const Duration(seconds: 4));
    if (_spec == null && !widget.demo) {
      widget.analyzer.analyze(t).then((s) {
        if (mounted && _specFor == t.id) _spec = s;
      });
    }
  }

  void _nextPreset(int d) => setState(() {
        _preset = (_preset + d) % VisPreset.values.length;
        if (_preset < 0) _preset += VisPreset.values.length;
        _labelUntil = DateTime.now().add(const Duration(seconds: 3));
      });

  void _tick(Duration elapsed) {
    final dt = ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _lastTick = elapsed;
    _t += dt;
    // Target values: real analysis when playing, otherwise a gentle idle motion.
    final playing = widget.player.playing;
    final pos = widget.player.position;
    final spec = _spec;
    for (var b = 0; b < kBands; b++) {
      double target;
      if (spec != null && (playing || widget.demo)) {
        target = spec.band(pos, b);
      } else if (widget.demo || playing) {
        target = (0.55 + 0.45 * math.sin(_t * (1.3 + b * 0.17) + b * 0.9)) * (1 - b / kBands * 0.5) *
            (0.6 + 0.4 * math.sin(_t * 2.1).abs());
      } else {
        target = 0.08 + 0.05 * math.sin(_t + b);
      }
      // Fast attack, slow release.
      _bands[b] += (target - _bands[b]) * (target > _bands[b] ? 0.6 : 0.15);
      _peaks[b] = math.max(_peaks[b] - dt * 0.35, _bands[b]);
    }
    final lvlTarget = spec != null && playing ? spec.level(pos) : _bands.reduce((a, b) => a + b) / kBands;
    _level += (lvlTarget - _level) * 0.3;
    if (_renderSize.isEmpty) return;
    final img = _render(_renderSize);
    setState(() {
      _frame?.dispose();
      _frame = img;
    });
  }

  double get _bass => (_bands[0] + _bands[1] + _bands[2] + _bands[3]) / 4;
  double get _treble => (_bands[16] + _bands[18] + _bands[20] + _bands[22]) / 4;

  static ColorFilter _hueFade(double angle, double keep) {
    final c = math.cos(angle), s = math.sin(angle);
    const lr = 0.213, lg = 0.715, lb = 0.072;
    List<double> row(double a, double b, double cc) => [a * keep, b * keep, cc * keep, 0, 0];
    return ColorFilter.matrix([
      ...row(lr + c * (1 - lr) + s * (-lr), lg + c * (-lg) + s * (-lg), lb + c * (-lb) + s * (1 - lb)),
      ...row(lr + c * (-lr) + s * 0.143, lg + c * (1 - lg) + s * 0.140, lb + c * (-lb) + s * (-0.283)),
      ...row(lr + c * (-lr) + s * (-(1 - lr)), lg + c * (-lg) + s * lg, lb + c * (1 - lb) + s * lb),
      0, 0, 0, 1, 0,
    ]);
  }

  void _feedback(Canvas c, Size s, {double zoom = 1.02, double rotate = 0.0, double keep = 0.9, double hue = 0.02, Offset drift = Offset.zero}) {
    final prev = _frame;
    if (prev == null) return;
    final center = s.center(Offset.zero);
    c.save();
    c.translate(center.dx + drift.dx, center.dy + drift.dy);
    c.rotate(rotate);
    c.scale(zoom);
    c.translate(-center.dx, -center.dy);
    c.drawImageRect(
      prev,
      Offset.zero & Size(prev.width.toDouble(), prev.height.toDouble()),
      Offset.zero & s,
      Paint()
        ..colorFilter = _hueFade(hue, keep)
        ..filterQuality = FilterQuality.low,
    );
    c.restore();
  }

  Color _hsv(double h, [double sat = 1, double v = 1]) =>
      HSVColor.fromAHSV(1, (h % 360 + 360) % 360, sat.clamp(0.0, 1.0), v.clamp(0.0, 1.0)).toColor();

  ui.Image _render(Size s) {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(Offset.zero & s, Paint()..color = Colors.black);
    final center = s.center(Offset.zero);
    final r0 = s.shortestSide;
    final glow = Paint()
      ..blendMode = BlendMode.plus
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    switch (preset) {
      case VisPreset.swirl:
        _feedback(c, s, zoom: 1.012 + _bass * 0.03, rotate: 0.012 + _bass * 0.03, keep: 0.93, hue: 0.03);
        for (var i = 0; i < kBands; i++) {
          final a = i / kBands * 2 * math.pi + _t * 0.7;
          final rad = r0 * (0.12 + _bands[i] * 0.28);
          final p1 = center + Offset(math.cos(a), math.sin(a)) * rad;
          glow
            ..color = _hsv(_t * 40 + i * 15, 0.9, 0.5 + _bands[i] * 0.5)
            ..style = PaintingStyle.fill;
          c.drawCircle(p1, 2 + _bands[i] * r0 * 0.025, glow);
          final p2 = center + Offset(math.cos(-a * 1.5), math.sin(-a * 1.5)) * rad * 0.6;
          c.drawCircle(p2, 1.5 + _bands[i] * r0 * 0.015, glow..color = _hsv(_t * 40 + 180 + i * 10, 0.8, 0.8));
        }
      case VisPreset.bars:
        _feedback(c, s, zoom: 1.0, keep: 0.75, hue: 0.01, drift: Offset(0, -2 - _bass * 6));
        final w = s.width / kBands;
        for (var i = 0; i < kBands; i++) {
          final h = _bands[i] * s.height * 0.42;
          final x = i * w + w * 0.12;
          final rect = Rect.fromLTWH(x, center.dy - h, w * 0.76, h * 2);
          c.drawRect(
            rect,
            Paint()
              ..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter, [
                _hsv(i * 8 + _t * 20, 0.9, 1),
                _hsv(i * 8 + _t * 20 + 60, 1, 0.5),
                _hsv(i * 8 + _t * 20, 0.9, 1),
              ], [0, 0.5, 1]),
          );
          final py = _peaks[i] * s.height * 0.42;
          final cap = Paint()..color = Colors.white.withValues(alpha: 0.9);
          c.drawRect(Rect.fromLTWH(x, center.dy - py - 4, w * 0.76, 3), cap);
          c.drawRect(Rect.fromLTWH(x, center.dy + py + 1, w * 0.76, 3), cap);
        }
      case VisPreset.tunnel:
        _feedback(c, s, zoom: 0.965 - _bass * 0.02, rotate: -0.02 - _treble * 0.03, keep: 0.94, hue: -0.04);
        final points = 5 + (_level * 4).round();
        for (var ring = 0; ring < 2; ring++) {
          final path = Path();
          for (var k = 0; k <= points * 2; k++) {
            final a = k / (points * 2) * 2 * math.pi + _t * (ring == 0 ? 0.8 : -1.1);
            final b = _bands[(k * 3 + ring * 7) % kBands];
            final rad = r0 * (k.isEven ? 0.34 + b * 0.12 : 0.16 + b * 0.08) * (ring == 0 ? 1 : 0.6);
            final pt = center + Offset(math.cos(a), math.sin(a)) * rad;
            if (k == 0) {
              path.moveTo(pt.dx, pt.dy);
            } else {
              path.lineTo(pt.dx, pt.dy);
            }
          }
          c.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2 + _level * 4
              ..blendMode = BlendMode.plus
              ..color = _hsv(_t * 60 + ring * 140, 0.85, 1),
          );
        }
      case VisPreset.waves:
        _feedback(c, s, zoom: 1.0, keep: 0.9, hue: 0.05, drift: Offset(0, 3 + _bass * 8));
        for (var line = 0; line < 3; line++) {
          final path = Path();
          for (var x = 0.0; x <= s.width; x += 6) {
            final u = x / s.width;
            final bi = (u * (kBands - 1));
            final b = _bands[bi.floor()] * (1 - (bi - bi.floor())) + _bands[math.min(kBands - 1, bi.floor() + 1)] * (bi - bi.floor());
            final y = center.dy +
                math.sin(u * math.pi * (3 + line) + _t * (2 + line)) * s.height * 0.08 * (0.5 + _level) +
                (line - 1) * s.height * 0.12 -
                b * s.height * 0.22 * (line.isEven ? 1 : -1);
            if (x == 0) {
              path.moveTo(x, y);
            } else {
              path.lineTo(x, y);
            }
          }
          c.drawPath(
            path,
            glow
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3 + _level * 5
              ..color = _hsv(_t * 30 + line * 110, 0.9, 0.9),
          );
        }
    }
    final pic = rec.endRecording();
    final img = pic.toImageSync(s.width.ceil(), s.height.ceil());
    pic.dispose();
    return img;
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.player.current;
    final showLabel = DateTime.now().isBefore(_labelUntil);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: (_, e) {
          if (e is! KeyDownEvent) return KeyEventResult.ignored;
          if (e.logicalKey == LogicalKeyboardKey.escape) {
            Navigator.pop(context);
          } else if (e.logicalKey == LogicalKeyboardKey.arrowRight) {
            _nextPreset(1);
          } else if (e.logicalKey == LogicalKeyboardKey.arrowLeft) {
            _nextPreset(-1);
          } else if (e.logicalKey == LogicalKeyboardKey.space) {
            widget.player.toggle();
          } else {
            return KeyEventResult.ignored;
          }
          return KeyEventResult.handled;
        },
        child: MouseRegion(
          onHover: (_) => _labelUntil = DateTime.now().add(const Duration(seconds: 2)),
          child: GestureDetector(
            onTap: () => _nextPreset(1),
            onDoubleTap: () => Navigator.pop(context),
            child: LayoutBuilder(builder: (context, box) {
              // Render at half resolution: smoother, and it looks the part.
              _renderSize = Size((box.maxWidth / 2).floorToDouble(), (box.maxHeight / 2).floorToDouble());
              return Stack(children: [
                Positioned.fill(child: CustomPaint(painter: _FramePainter(_frame))),
                AnimatedOpacity(
                  opacity: showLabel ? 1 : 0,
                  duration: const Duration(milliseconds: 400),
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          if (t != null)
                            Text(t.title,
                                style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, color: Colors.white,
                                    shadows: [Shadow(blurRadius: 8)])),
                          if (t != null)
                            Text('${t.artist}${t.album.isEmpty ? '' : ' — ${t.album}'}',
                                style: const TextStyle(fontSize: 15, color: Colors.white70, shadows: [Shadow(blurRadius: 8)])),
                          const SizedBox(height: 6),
                          Text('Visualisation: ${preset.title}   ·   click or ← → to change   ·   Esc to close',
                              style: const TextStyle(fontSize: 12, color: Colors.white54)),
                        ]),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ]),
                  ),
                ),
              ]);
            }),
          ),
        ),
      ),
    );
  }
}

class _FramePainter extends CustomPainter {
  _FramePainter(this.image);
  final ui.Image? image;

  @override
  void paint(Canvas canvas, Size size) {
    final img = image;
    if (img == null) return;
    canvas.drawImageRect(
      img,
      Offset.zero & Size(img.width.toDouble(), img.height.toDouble()),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_FramePainter old) => !identical(old.image, image);
}
