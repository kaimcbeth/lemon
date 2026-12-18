// Dragging songs (rows of a song list, or album covers) onto a playlist in the sidebar.

import 'package:flutter/material.dart';

import '../library.dart';
import 'widgets.dart';

/// What is carried while songs are dragged. The songs are worked out when the
/// drag starts, not every time a row is built, so a big selection costs nothing
/// until it is actually dragged.
class TrackDrag {
  TrackDrag(this._resolve);
  final List<Track> Function() _resolve;
  late final List<Track> tracks = _resolve();
}

/// Makes [child] draggable as songs. A press-and-move past a few pixels starts
/// the drag, so plain clicks, double-clicks and right-clicks act as before.
class TrackDraggable extends StatelessWidget {
  const TrackDraggable({super.key, required this.tracks, required this.child, this.onDragStarted});

  /// The songs to drag, asked for once when the drag starts.
  final List<Track> Function() tracks;
  final Widget child;
  final VoidCallback? onDragStarted;

  @override
  Widget build(BuildContext context) {
    final data = TrackDrag(tracks);
    return Draggable<TrackDrag>(
      data: data,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: onDragStarted,
      feedback: _DragBadge(data: data),
      child: child,
    );
  }
}

/// The little label that follows the pointer: the song's title, or how many songs.
class _DragBadge extends StatelessWidget {
  const _DragBadge({required this.data});
  final TrackDrag data;

  @override
  Widget build(BuildContext context) {
    final t = data.tracks;
    final label = t.length == 1 ? t.first.title : '${t.length} songs';
    return Transform.translate(
      offset: const Offset(12, 8),
      child: Material(
        color: Colors.transparent,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 260),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF2E2E31),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: kLemonColor.withValues(alpha: 0.7)),
            boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 10, offset: Offset(0, 3))],
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.music_note, size: 14, color: kLemonColor),
            const SizedBox(width: 6),
            Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.w600)),
            ),
          ]),
        ),
      ),
    );
  }
}

/// What to say after songs were dropped on a playlist: [added] of [dropped] were new to it.
String playlistDropMessage(String playlist, int dropped, int added) {
  if (added == 0)
    return dropped == 1 ? 'That song is already in “$playlist”.' : 'Those songs are already in “$playlist”.';
  final what = added == 1 ? '1 song' : '$added songs';
  final skipped = dropped - added;
  final already = skipped == 0 ? '' : ' ($skipped already there)';
  return 'Added $what to “$playlist”$already.';
}
