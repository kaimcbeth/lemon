// The Timeline page: your average rating by release year (or decade), so your favourite eras jump out.
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../library.dart';
import '../timeline.dart';
import 'widgets.dart';

const _surface = Color(0xFF1C1C1E);

class RatingTimelineView extends StatefulWidget {
  const RatingTimelineView({super.key, required this.library, required this.onPlay});
  final LibraryStore library;

  /// Plays an album from the list under the chart.
  final void Function(List<Track> tracks) onPlay;

  @override
  State<RatingTimelineView> createState() => _RatingTimelineViewState();
}

class _RatingTimelineViewState extends State<RatingTimelineView> {
  bool _decades = false;

  /// The year (or decade) under the mouse.
  int? _hover;

  /// The year (or decade) picked by clicking; the favourite one until then.
  int? _picked;

  @override
  Widget build(BuildContext context) {
    final lib = widget.library;
    final prior = lib.ratingPrior;
    final points = ratingTimeline(lib.tracks, prior, decades: _decades);
    final fav = favouriteEra(points);
    final selected = points.where((p) => p.start == _picked).firstOrNull ?? fav ?? points.lastOrNull;
    final years = _decades ? ratingTimeline(lib.tracks, prior) : points;
    final decades = _decades ? points : ratingTimeline(lib.tracks, prior, decades: true);
    final favYear = favouriteEra(years), favDecade = favouriteEra(decades);

    return Container(
      color: _surface,
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text(_decades ? 'Ratings by Decade' : 'Ratings by Year',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const Spacer(),
          _Toggle(
            decades: _decades,
            onChanged: (d) => setState(() {
              _decades = d;
              _hover = null;
              _picked = null;
            }),
          ),
        ]),
        const SizedBox(height: 4),
        Text(
          [
            if (favDecade != null) 'Favourite decade: ${favDecade.label} (${favDecade.score.toStringAsFixed(1)})',
            if (favYear != null) 'Best year: ${favYear.label} (${favYear.score.toStringAsFixed(1)})',
            if (points.isNotEmpty) 'Your average: ${prior.mean.toStringAsFixed(1)}',
          ].join('   ·   '),
          key: const ValueKey('timeline-summary'),
          style: const TextStyle(fontSize: 12, color: Colors.white60),
        ),
        const SizedBox(height: 12),
        if (points.isEmpty)
          const Expanded(
            child: Center(
              child: Text('Rate some songs that have a year in their tags to see your favourite eras.',
                  style: TextStyle(color: Colors.white54)),
            ),
          )
        else ...[
          Expanded(
            flex: 3,
            child: _Chart(
              points: points,
              average: prior.mean,
              favourite: fav,
              hover: _hover == null ? null : points.indexWhere((p) => p.start == _hover),
              selected: selected,
              onHover: (i) => setState(() => _hover = i == null ? null : points[i].start),
              onPick: (i) => setState(() => _picked = points[i].start),
            ),
          ),
          const SizedBox(height: 12),
          if (selected != null) Expanded(flex: 2, child: _EraDetails(point: selected, onPlay: widget.onPlay)),
        ],
      ]),
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({required this.decades, required this.onChanged});
  final bool decades;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget seg(String label, bool value) => InkWell(
          key: ValueKey('timeline-$label'),
          onTap: () => onChanged(value),
          borderRadius: BorderRadius.circular(5),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
            decoration: BoxDecoration(
                color: decades == value ? kLemonColor : Colors.transparent, borderRadius: BorderRadius.circular(5)),
            child: Text(label,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: decades == value ? FontWeight.w700 : FontWeight.w500,
                    color: decades == value ? Colors.black : Colors.white70)),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(7)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [seg('Years', false), seg('Decades', true)]),
    );
  }
}

/// Where everything on the chart goes, shared by the painter and the mouse.
class _Geometry {
  _Geometry(this.size, this.points, double average) {
    final scores = [...points.map((p) => p.score), average];
    lo = math.max(0, scores.reduce(math.min).floorToDouble() - 0.5);
    hi = math.min(10, scores.reduce(math.max).ceilToDouble() + 0.5);
    if (hi - lo < 2) {
      lo = math.max(0, hi - 2);
      hi = math.min(10, lo + 2);
    }
    first = points.first.start;
    last = points.last.start;
    maxRated = points.map((p) => p.rated).reduce(math.max);
  }

  static const left = 34.0, right = 18.0, top = 14.0, bottom = 24.0;
  final Size size;
  final List<EraPoint> points;
  late double lo, hi;
  late int first, last, maxRated;

  Rect get plot => Rect.fromLTRB(left, top, size.width - right, size.height - bottom);

  double x(num year) {
    final p = plot;
    if (first == last) return p.center.dx;
    // Half a step of room at each end so the end dots aren't cut off.
    final span = points.first.span;
    return p.left + (year - first + span / 2) / (last - first + span) * p.width;
  }

  double y(double score) => plot.bottom - (score - lo) / (hi - lo) * plot.height;

  Offset at(int i) => Offset(x(points[i].start), y(points[i].score));

  /// Dot size grows with how many songs back it up.
  double radius(int i) => 3 + 4 * math.sqrt(points[i].rated / maxRated);

  /// The point nearest the mouse across, if it's close enough.
  int? hit(Offset pos) {
    int? best;
    var dist = 28.0;
    for (var i = 0; i < points.length; i++) {
      final d = (x(points[i].start) - pos.dx).abs();
      if (d < dist) {
        dist = d;
        best = i;
      }
    }
    return best;
  }
}

class _Chart extends StatelessWidget {
  const _Chart({
    required this.points,
    required this.average,
    required this.favourite,
    required this.hover,
    required this.selected,
    required this.onHover,
    required this.onPick,
  });
  final List<EraPoint> points;
  final double average;
  final EraPoint? favourite, selected;
  final int? hover;
  final ValueChanged<int?> onHover;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final g = _Geometry(box.biggest, points, average);
      final h = hover == null || hover! < 0 ? null : hover;
      return MouseRegion(
        cursor: h == null ? MouseCursor.defer : SystemMouseCursors.click,
        onHover: (e) {
          final i = g.hit(e.localPosition);
          if (i != h) onHover(i);
        },
        onExit: (_) => onHover(null),
        child: GestureDetector(
          key: const ValueKey('timeline-chart'),
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            final i = g.hit(d.localPosition);
            if (i != null) onPick(i);
          },
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _TimelinePainter(g, average, favourite, h, points.indexOf(selected ?? points.first),
                    DefaultTextStyle.of(context).style),
              ),
            ),
            if (h != null) _tooltip(g, h),
          ]),
        ),
      );
    });
  }

  Widget _tooltip(_Geometry g, int i) {
    final p = points[i];
    final o = g.at(i);
    const w = 170.0;
    final leftSide = o.dx + 14 + w > g.size.width;
    return Positioned(
      left: leftSide ? o.dx - 14 - w : o.dx + 14,
      top: (o.dy - 30).clamp(0.0, math.max(0.0, g.size.height - 70)).toDouble(),
      width: w,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0xFF2C2C2E),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.white12),
            boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 8)],
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(p.label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text('Score ${p.score.toStringAsFixed(1)}', style: const TextStyle(fontSize: 12)),
            Text('${p.rated} rated song${p.rated == 1 ? '' : 's'} · avg ${p.average.toStringAsFixed(1)}',
                style: const TextStyle(fontSize: 11, color: Colors.white60)),
            if (p.albums.isNotEmpty && p.albums.first.score != null)
              Text('Top: ${p.albums.first.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: Colors.white60)),
          ]),
        ),
      ),
    );
  }
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter(this.g, this.average, this.favourite, this.hover, this.selected, this.font);
  final _Geometry g;
  final TextStyle font;
  final double average;
  final EraPoint? favourite;
  final int? hover;
  final int selected;

  void _text(Canvas c, String s, Offset at,
      {Color color = Colors.white38,
      double size = 10,
      bool alignRight = false,
      bool center = false,
      FontWeight? weight}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: font.copyWith(fontSize: size, color: color, fontWeight: weight)),
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = alignRight ? at.dx - tp.width : (center ? at.dx - tp.width / 2 : at.dx);
    tp.paint(c, Offset(dx, at.dy - tp.height / 2));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final plot = g.plot;
    final grid = Paint()
      ..color = Colors.white10
      ..strokeWidth = 1;

    // Score grid, one line per point of rating.
    for (var v = g.lo.ceil(); v <= g.hi; v++) {
      final y = g.y(v.toDouble());
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
      _text(canvas, '$v', Offset(plot.left - 8, y), alignRight: true);
    }

    // Year labels, spaced so they don't collide.
    final span = g.points.first.span;
    final perYear = g.first == g.last ? plot.width : (g.x(g.first + span) - g.x(g.first)) / span;
    var step = span;
    for (final s in span == 10 ? const [10, 20, 50, 100] : const [1, 2, 5, 10, 20, 50]) {
      step = s;
      if (s * perYear >= (span == 10 ? 46 : 38)) break;
    }
    for (var yr = (g.first / step).ceil() * step; yr <= g.last; yr += step) {
      _text(canvas, span == 10 ? '${yr}s' : '$yr', Offset(g.x(yr), plot.bottom + 13), center: true);
    }

    // Your library-wide average, dashed.
    final ay = g.y(average);
    final dash = Paint()
      ..color = Colors.white38
      ..strokeWidth = 1;
    for (var x = plot.left; x < plot.right; x += 8) {
      canvas.drawLine(Offset(x, ay), Offset(math.min(x + 4, plot.right), ay), dash);
    }
    // Its label sits on a patch of background at the left, so the line never runs through it.
    final avgLabel = TextPainter(
      text: TextSpan(
          text: 'your average ${average.toStringAsFixed(1)}',
          style: font.copyWith(fontSize: 10, color: Colors.white54)),
      textDirection: TextDirection.ltr,
    )..layout();
    final labelAt = Offset(plot.left + 6, ay - avgLabel.height / 2);
    canvas.drawRRect(RRect.fromRectAndRadius((labelAt & avgLabel.size).inflate(3), const Radius.circular(3)),
        Paint()..color = _surface);
    avgLabel.paint(canvas, labelAt);

    // Crosshair on the hovered point.
    if (hover != null) {
      final x = g.x(g.points[hover!].start);
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), Paint()..color = Colors.white24);
    }

    // The line, with a soft fill under it.
    final pts = [for (var i = 0; i < g.points.length; i++) g.at(i)];
    if (pts.length > 1) {
      final line = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (final p in pts.skip(1)) {
        line.lineTo(p.dx, p.dy);
      }
      final area = Path.from(line)
        ..lineTo(pts.last.dx, plot.bottom)
        ..lineTo(pts.first.dx, plot.bottom)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [kLemonColor.withValues(alpha: 0.22), kLemonColor.withValues(alpha: 0.0)],
          ).createShader(plot),
      );
      canvas.drawPath(
        line,
        Paint()
          ..color = kLemonColor
          ..strokeWidth = 2
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // Dots: bigger when more songs back them up, ringed in the background colour.
    for (var i = 0; i < pts.length; i++) {
      final r = g.radius(i) + (i == hover || i == selected ? 2 : 0);
      canvas.drawCircle(pts[i], r + 2, Paint()..color = _surface);
      canvas.drawCircle(pts[i], r, Paint()..color = kLemonColor);
      if (i == selected) {
        canvas.drawCircle(
            pts[i],
            r + 4,
            Paint()
              ..color = Colors.white70
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5);
      }
    }

    // Name the favourite on the chart itself.
    final fav = favourite;
    if (fav != null) {
      final i = g.points.indexOf(fav);
      final o = pts[i];
      _text(canvas, '★ ${fav.label}', Offset(o.dx, math.max(plot.top - 4, o.dy - g.radius(i) - 22)),
          center: true, color: Colors.white, size: 11, weight: FontWeight.w700);
    }
  }

  @override
  bool shouldRepaint(_TimelinePainter old) =>
      old.g.size != g.size ||
      old.g.points != g.points ||
      old.hover != hover ||
      old.selected != selected ||
      old.average != average;
}

/// The picked year's best albums.
class _EraDetails extends StatelessWidget {
  const _EraDetails({required this.point, required this.onPlay});
  final EraPoint point;
  final void Function(List<Track> tracks) onPlay;

  @override
  Widget build(BuildContext context) {
    final p = point;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text.rich(
        TextSpan(children: [
          TextSpan(text: p.label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          TextSpan(
            text: '   Score ${p.score.toStringAsFixed(1)} · ${p.rated} rated song${p.rated == 1 ? '' : 's'} · '
                '${p.albums.length} album${p.albums.length == 1 ? '' : 's'}',
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
        ]),
        key: const ValueKey('timeline-details'),
      ),
      const SizedBox(height: 6),
      Expanded(
        child: ListView.builder(
          itemCount: p.albums.length,
          itemExtent: 34,
          itemBuilder: (context, i) {
            final a = p.albums[i];
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(children: [
                SizedBox(
                  width: 26,
                  child: Text(a.score == null ? '' : '${i + 1}', style: const TextStyle(fontSize: 12, color: Colors.white38)),
                ),
                ArtworkThumb(path: a.tracks.first.path, size: 26),
                const SizedBox(width: 10),
                Expanded(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: a.title, style: const TextStyle(fontSize: 13)),
                      TextSpan(text: '  ${a.artist}', style: const TextStyle(fontSize: 12, color: Colors.white54)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (a.score == null)
                  const Text('Single', style: TextStyle(fontSize: 12, color: Colors.white38))
                else
                  Text(a.score!.toStringAsFixed(1),
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: kLemonColor)),
                IconButton(
                  tooltip: 'Play',
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.play_arrow),
                  onPressed: () => onPlay(a.tracks),
                ),
              ]),
            );
          },
        ),
      ),
    ]);
  }
}
