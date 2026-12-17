// Unrated radio: plays only songs with no rating yet, with big rating buttons for the song that's on.

import 'package:flutter/material.dart';

import '../id3.dart' show formatRating;
import '../library.dart';
import '../player.dart';
import 'confetti.dart';
import 'widgets.dart' show kLemonColor;

/// How many songs in [library] have no rating yet.
int unratedCount(LibraryStore library) => library.tracks.where((t) => t.rating == null).length;

/// Starts unrated radio, or says there's nothing left to rate.
Future<void> startUnratedRadio(BuildContext context, PlayerController player) async {
  final started = await player.playUnratedRadio();
  if (!started && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Every song has a rating. Nothing left for the radio to play!')));
  }
}

/// The big rating buttons shown while unrated radio is on: 1 to 10, a half-point button, Next and Stop.
/// [compact] lays it out for a phone (two rows of five).
class RadioRatingPanel extends StatelessWidget {
  const RadioRatingPanel({
    super.key,
    required this.player,
    required this.library,
    required this.onRate,
    this.compact = false,
  });

  final PlayerController player;
  final LibraryStore library;
  final void Function(Track track, double? rating) onRate;
  final bool compact;

  void _rate(BuildContext button, Track t, double value) {
    if (value == 10) {
      final box = button.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) Confetti.noteOrigin(box.localToGlobal(box.size.center(Offset.zero)));
    }
    onRate(t, value);
  }

  @override
  Widget build(BuildContext context) {
    final t = player.current;
    final left = unratedCount(library);
    final rating = t?.rating;
    final whole = rating?.floor();
    final hasHalf = rating != null && rating != whole;

    Widget number(int n) => Builder(
          builder: (button) {
            final on = whole == n;
            return Padding(
              padding: const EdgeInsets.all(3),
              child: SizedBox(
                width: compact ? 54 : 52,
                height: compact ? 54 : 52,
                child: FilledButton(
                  key: ValueKey('radio-rate-$n'),
                  style: FilledButton.styleFrom(
                    padding: EdgeInsets.zero,
                    backgroundColor: on ? kLemonColor : Colors.white.withValues(alpha: 0.08),
                    foregroundColor: on ? Colors.black : Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: t == null ? null : () => _rate(button, t, n.toDouble()),
                  child: Text('$n', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                ),
              ),
            );
          },
        );

    final half = Padding(
      padding: const EdgeInsets.all(3),
      child: SizedBox(
        width: compact ? 54 : 52,
        height: compact ? 54 : 52,
        child: OutlinedButton(
          key: const ValueKey('radio-half'),
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.zero,
            foregroundColor: hasHalf ? Colors.black : kLemonColor,
            backgroundColor: hasHalf ? kLemonColor : null,
            side: const BorderSide(color: kLemonColor),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          // Adds half a point to the number picked (7 → 7.5), or takes it off again.
          onPressed: t == null || whole == null || (whole >= 10 && !hasHalf)
              ? null
              : () => onRate(t, hasHalf ? whole.toDouble() : whole + 0.5),
          child: const Text('+½', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        ),
      ),
    );

    final header = Row(children: [
      const Icon(Icons.radio, color: kLemonColor, size: 20),
      const SizedBox(width: 8),
      const Text('Unrated Radio', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(width: 10),
      Flexible(
        child: Text(
          left == 0 ? 'Everything is rated!' : '$left song${left == 1 ? '' : 's'} left to rate',
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: Colors.white54),
        ),
      ),
      if (compact) const Spacer(),
      if (rating != null && !compact) ...[
        const SizedBox(width: 10),
        Text('Rated ${formatRating(rating)}',
            style: const TextStyle(fontSize: 12, color: kLemonColor, fontWeight: FontWeight.w600)),
      ],
      if (!compact) const Spacer(),
      TextButton.icon(
        key: const ValueKey('radio-next'),
        onPressed: t == null ? null : player.next,
        icon: const Icon(Icons.skip_next, size: 18),
        label: Text(rating == null ? 'Skip' : 'Next'),
      ),
      IconButton(
        key: const ValueKey('radio-stop'),
        tooltip: 'Stop the radio (the song keeps playing)',
        icon: const Icon(Icons.close, size: 18),
        onPressed: player.stopRadio,
      ),
    ]);

    if (compact) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        header,
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [for (var n = 1; n <= 5; n++) number(n)]),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [for (var n = 6; n <= 10; n++) number(n)]),
        half,
      ]);
    }
    return Container(
      key: const ValueKey('radio-panel'),
      color: const Color(0xFF242426),
      padding: const EdgeInsets.fromLTRB(16, 6, 8, 8),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        header,
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [for (var n = 1; n <= 10; n++) number(n), const SizedBox(width: 10), half]),
        ),
      ]),
    );
  }
}
