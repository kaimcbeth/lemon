// Dragging songs (rows of a song list, or album covers) onto a playlist in the sidebar, or out of the
// window as files.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../file_drag.dart';
import '../library.dart';
import 'skin.dart';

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
  const TrackDraggable(
      {super.key, required this.tracks, required this.child, this.onDragStarted, this.enabled = true});

  /// When false, nothing can be dragged from [child] (it still gets its clicks).
  final bool enabled;

  /// The songs to drag, asked for once when the drag starts.
  final List<Track> Function() tracks;
  final Widget child;
  final VoidCallback? onDragStarted;

  @override
  Widget build(BuildContext context) {
    final data = TrackDrag(tracks);
    return SlopDraggable<TrackDrag>(
      data: data,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      onDragStarted: () {
        FileDrag.instance.begin(() => data.tracks);
        onDragStarted?.call();
      },
      maxSimultaneousDrags: enabled ? null : 0,
      feedback: _DragBadge(data: data),
      child: child,
    );
  }
}

/// How far the pointer has to move, holding the button, before a drag starts.
/// Clicks often wobble a pixel or two, and the stock [Draggable] starts as soon
/// as a mouse moves one pixel, so a plain click flashed the drag label.
const double kDragStartDistance = 8;

/// A [Draggable] that starts only once the pointer has moved [kDragStartDistance]
/// while pressed, in any direction. Until then nothing is shown, so a click,
/// double-click or right-click on the child never flashes the drag feedback.
class SlopDraggable<T extends Object> extends Draggable<T> {
  const SlopDraggable({
    super.key,
    required super.child,
    required super.feedback,
    super.data,
    super.axis,
    super.childWhenDragging,
    super.maxSimultaneousDrags,
    super.dragAnchorStrategy,
    super.onDragStarted,
    super.onDragEnd,
    super.onDraggableCanceled,
    super.onDragCompleted,
  });

  @override
  MultiDragGestureRecognizer createRecognizer(GestureMultiDragStartCallback onStart) =>
      _SlopMultiDragGestureRecognizer(allowedButtonsFilter: allowedButtonsFilter)..onStart = onStart;
}

class _SlopMultiDragGestureRecognizer extends MultiDragGestureRecognizer {
  _SlopMultiDragGestureRecognizer({super.debugOwner, super.allowedButtonsFilter});

  @override
  MultiDragPointerState createNewPointerState(PointerDownEvent event) =>
      _SlopPointerState(event.position, event.kind, gestureSettings);

  @override
  String get debugDescription => 'slop multidrag';
}

class _SlopPointerState extends MultiDragPointerState {
  _SlopPointerState(super.initialPosition, super.kind, super.gestureSettings);

  GestureMultiDragStartCallback? _starter;
  bool _farEnough = false;

  @override
  void checkForResolutionAfterMove() {
    if (_farEnough || pendingDelta!.distance <= kDragStartDistance) return;
    _farEnough = true;
    final starter = _starter;
    if (starter != null) {
      // Already won the arena (say, nothing else wanted the press): start now.
      _starter = null;
      starter(initialPosition);
    } else {
      resolve(GestureDisposition.accepted);
    }
  }

  // The arena can hand us the pointer before it has moved (when no one else
  // claims it), so hold off starting the drag until it has really moved.
  @override
  void accepted(GestureMultiDragStartCallback starter) {
    if (_farEnough) {
      starter(initialPosition);
    } else {
      _starter = starter;
    }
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
    return ValueListenableBuilder(
      valueListenable: FileDrag.instance.active,
      builder: (context, asFiles, child) => asFiles ? const SizedBox() : child!,
      child: Transform.translate(
      offset: const Offset(12, 8),
      child: Material(
        color: Colors.transparent,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 260),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: Skin.popup(const Color(0xFF2E2E31)),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Skin.accent.withValues(alpha: 0.7)),
            boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 10, offset: Offset(0, 3))],
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.music_note, size: 14, color: Skin.accent),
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
