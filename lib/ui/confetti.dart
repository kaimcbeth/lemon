import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'skin.dart';

/// A little party over the whole window whenever a song is rated 10/10.
///
/// Sits above every screen and dialog (it wraps the app's navigator) and never
/// takes clicks. If the 10 came from dragging a rating number, the confetti
/// bursts out of that number; otherwise (keyboard, dialog) two cannons fire in
/// from the bottom corners.
///
/// It also celebrates an album's score being revealed (a small puff out of its
/// cover, see [burstAt]) and the library passing a rating milestone (the
/// cannons, plus a note at the top of the window).
class Confetti extends StatefulWidget {
  const Confetti({super.key, required this.perfectTens, this.milestones, required this.child});

  /// Fires once each time one or more songs go up to 10.
  final Stream<int> perfectTens;

  /// Fires with a percentage when that share of the library has been rated.
  final Stream<int>? milestones;
  final Widget child;

  static _ConfettiState? _current;

  /// A small puff of confetti out of [globalPosition], e.g. a cover whose score was just revealed.
  static void burstAt(Offset globalPosition) => _current?._puff(globalPosition);

  /// What the note at the top says when [percent] of the library has been rated.
  static String milestoneMessage(int percent) =>
      percent >= 100 ? 'Every song in your library is rated!' : "You've rated $percent% of your library!";

  /// Where the last rating drag let go (window coordinates) and when.
  static Offset? _origin;
  static DateTime _originAt = DateTime(0);

  /// Called by the rating number when a drag ends, so the burst starts there.
  static void noteOrigin(Offset globalPosition) {
    _origin = globalPosition;
    _originAt = DateTime.now();
  }

  static Offset? _takeOrigin() {
    final o = _origin;
    _origin = null;
    if (o == null || DateTime.now().difference(_originAt) > const Duration(seconds: 3)) return null;
    return o;
  }

  @override
  State<Confetti> createState() => _ConfettiState();
}

class _ConfettiState extends State<Confetti> with SingleTickerProviderStateMixin {
  static const _life = 2.6; // seconds a burst lasts
  static const _colors = [
    Color(0xFFF5D90A), // lemon
    Color(0xFFFFF3A0), // pale lemon
    Color(0xFFFF5C8A), // pink
    Color(0xFF39D7FF), // cyan
    Color(0xFF7CFF6B), // lime
    Color(0xFFFF9F1C), // orange
    Color(0xFFB98CFF), // lilac
  ];

  final _rng = math.Random();
  final _pieces = <_Piece>[];
  late final Ticker _ticker;
  final _repaint = ValueNotifier<double>(0);
  StreamSubscription<int>? _sub, _milestoneSub;
  Duration _last = Duration.zero;

  /// The milestone note showing at the top, if any.
  String? _note;
  Timer? _noteTimer;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    Confetti._current = this;
    _listen();
  }

  @override
  void didUpdateWidget(Confetti old) {
    super.didUpdateWidget(old);
    if (old.perfectTens != widget.perfectTens || old.milestones != widget.milestones) {
      _sub?.cancel();
      _milestoneSub?.cancel();
      _listen();
    }
  }

  void _listen() {
    _sub = widget.perfectTens.listen((_) => _burst());
    _milestoneSub = widget.milestones?.listen(_milestone);
  }

  bool get _lessMotion => MediaQuery.maybeOf(context)?.disableAnimations ?? false;

  void _milestone(int percent) {
    if (!mounted) return;
    _noteTimer?.cancel();
    setState(() => _note = Confetti.milestoneMessage(percent));
    _noteTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _note = null);
    });
    Confetti._origin = null; // milestones always get the big cannons
    _burst();
  }

  void _puff(Offset at) {
    if (!mounted || _lessMotion) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final local = box.globalToLocal(at);
    for (var i = 0; i < 45; i++) {
      final angle = -math.pi / 2 + (_rng.nextDouble() - 0.5) * math.pi * 1.2;
      _pieces.add(_piece(local, angle, 220 + _rng.nextDouble() * 320));
    }
    _start();
  }

  void _start() {
    if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _burst() {
    if (!mounted) return;
    final origin = Confetti._takeOrigin();
    // People who've asked their system for less motion don't get confetti.
    if (_lessMotion) return;
    final size = (context.findRenderObject() as RenderBox?)?.size;
    if (size == null || size.isEmpty) return;
    final scale = (size.shortestSide / 500).clamp(0.8, 1.6);

    if (origin != null) {
      // A fountain out of the number that was just dragged to 10.
      for (var i = 0; i < 110; i++) {
        final angle = -math.pi / 2 + (_rng.nextDouble() - 0.5) * math.pi * 0.9;
        final speed = (380 + _rng.nextDouble() * 520) * scale;
        _pieces.add(_piece(origin, angle, speed));
      }
    } else {
      // Two cannons from the bottom corners, aimed up and in.
      for (final left in [true, false]) {
        final from = Offset(left ? 0 : size.width, size.height);
        for (var i = 0; i < 70; i++) {
          final aim = left ? -math.pi * 0.32 : -math.pi * 0.68;
          final angle = aim + (_rng.nextDouble() - 0.5) * 0.6;
          final speed = (650 + _rng.nextDouble() * 650) * scale;
          _pieces.add(_piece(from, angle, speed));
        }
      }
    }
    _start();
  }

  _Piece _piece(Offset at, double angle, double speed) => _Piece(
        pos: at,
        vel: Offset(math.cos(angle), math.sin(angle)) * speed,
        color: _colors[_rng.nextInt(_colors.length)],
        size: 5 + _rng.nextDouble() * 6,
        shape: _rng.nextInt(10) < 7 ? _Shape.strip : (_rng.nextBool() ? _Shape.dot : _Shape.star),
        spin: _rng.nextDouble() * math.pi * 2,
        spinSpeed: (_rng.nextDouble() - 0.5) * 14,
        flip: _rng.nextDouble() * math.pi * 2,
        flipSpeed: 6 + _rng.nextDouble() * 10,
        life: _life * (0.75 + _rng.nextDouble() * 0.25),
      );

  void _tick(Duration elapsed) {
    final realDt = (elapsed - _last).inMicroseconds / 1e6;
    _last = elapsed;
    // Big gaps between frames (window hidden, slow machine) don't make pieces jump.
    final dt = realDt.clamp(0.0, 1 / 20);
    const gravity = 900.0;
    for (final p in _pieces) {
      p.age += realDt;
      // Air drag slows the burst quickly, so the pieces hang and flutter down.
      final drag = math.pow(0.12, dt).toDouble();
      p.vel = Offset(p.vel.dx * drag + math.sin(p.flip) * 30 * dt, p.vel.dy * drag + gravity * dt * 0.55);
      p.pos += p.vel * dt;
      p.spin += p.spinSpeed * dt;
      p.flip += p.flipSpeed * dt;
    }
    _pieces.removeWhere((p) => p.age >= p.life);
    if (_pieces.isEmpty) _ticker.stop();
    _repaint.value = elapsed.inMicroseconds / 1e6;
  }

  @override
  void dispose() {
    if (Confetti._current == this) Confetti._current = null;
    _sub?.cancel();
    _milestoneSub?.cancel();
    _noteTimer?.cancel();
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      widget.child,
      Positioned.fill(
        child: IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(painter: _ConfettiPainter(_pieces, _repaint)),
          ),
        ),
      ),
      Positioned(
        top: 54,
        left: 0,
        right: 0,
        child: IgnorePointer(
          child: Center(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: ScaleTransition(scale: Tween(begin: 0.85, end: 1.0).animate(a), child: child),
              ),
              child: _note == null ? const SizedBox.shrink() : _MilestoneNote(_note!, key: ValueKey(_note)),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// The pill at the top of the window when a milestone is reached.
class _MilestoneNote extends StatelessWidget {
  const _MilestoneNote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Material(
      key: const ValueKey('milestone-note'),
      color: Skin.popup(const Color(0xFF2C2C2E)),
      elevation: 8,
      shape: const StadiumBorder(side: BorderSide(color: Color(0xFFF5D90A), width: 1.5)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Text('🍋', style: TextStyle(fontSize: 16)),
          const SizedBox(width: 8),
          Text(text, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white)),
        ]),
      ),
    );
  }
}

enum _Shape { strip, dot, star }

class _Piece {
  _Piece({
    required this.pos,
    required this.vel,
    required this.color,
    required this.size,
    required this.shape,
    required this.spin,
    required this.spinSpeed,
    required this.flip,
    required this.flipSpeed,
    required this.life,
  });

  Offset pos, vel;
  final Color color;
  final double size;
  final _Shape shape;
  double spin, flip;
  final double spinSpeed, flipSpeed, life;
  double age = 0;
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.pieces, Listenable repaint) : super(repaint: repaint);

  final List<_Piece> pieces;

  static final Path _star = () {
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final r = i.isEven ? 1.0 : 0.45;
      final a = -math.pi / 2 + i * math.pi / 5;
      final pt = Offset(math.cos(a) * r, math.sin(a) * r);
      i == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
    }
    return path..close();
  }();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (final p in pieces) {
      final left = p.life - p.age;
      final fade = left < 0.5 ? (left / 0.5).clamp(0.0, 1.0) : 1.0;
      // Flipping over: squash one side, and darken a little when facing away.
      final face = math.cos(p.flip);
      final shade = 0.75 + 0.25 * face.abs();
      paint.color = Color.lerp(Colors.black, p.color, shade)!.withValues(alpha: fade);
      canvas.save();
      canvas.translate(p.pos.dx, p.pos.dy);
      canvas.rotate(p.spin);
      switch (p.shape) {
        case _Shape.strip:
          canvas.scale(1, face.abs().clamp(0.15, 1.0));
          canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: p.size * 1.6, height: p.size * 0.8), paint);
        case _Shape.dot:
          canvas.scale(face.abs().clamp(0.3, 1.0), 1);
          canvas.drawCircle(Offset.zero, p.size * 0.45, paint);
        case _Shape.star:
          canvas.scale(p.size * 0.8 * face.abs().clamp(0.3, 1.0), p.size * 0.8);
          canvas.drawPath(_star, paint);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) => false;
}
