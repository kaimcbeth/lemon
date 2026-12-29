// What Cmd+Z (Ctrl+Z on Windows) takes back.

import 'dart:async';

/// One thing you did, and how to put it back.
class UndoStep {
  UndoStep(this.label, this.revert, {this.group, this.bytes = 0});

  /// What it was, to follow "Undid": "rating “Song”", "deleting “Road Trip”".
  final String label;

  /// Puts things back. Returns how many songs (or pictures) couldn't be.
  final Future<int> Function() revert;

  /// Steps sharing a group count as one when they come straight after each other: "7" then "." rates twice, but
  /// it's one rating to you.
  final Object? group;

  /// Roughly how much memory it holds on to (old artwork, mostly).
  final int bytes;
}

/// How an undo went: what was undone, and how many songs couldn't be put back.
typedef UndoResult = ({String label, int failed});

/// The things done since Lemon opened, newest last.
class UndoSteps {
  static const maxSteps = 100;
  static const maxBytes = 200 << 20;

  final _steps = <UndoStep>[];
  final _writing = <Future<void>>{};
  Future<void> _undoing = Future.value();

  int get length => _steps.length;
  UndoStep? get last => _steps.isEmpty ? null : _steps.last;

  void add(UndoStep step) {
    _steps.add(step);
    var bytes = _steps.fold(0, (n, s) => n + s.bytes);
    while (_steps.length > 1 && (_steps.length > maxSteps || bytes > maxBytes)) {
      bytes -= _steps.removeAt(0).bytes;
    }
  }

  /// Drops [step], which turned out to have changed nothing.
  void discard(UndoStep step) => _steps.remove(step);

  /// Keeps undo waiting until [work] (writing files, say) is done, so it never undoes half of something.
  Future<T> track<T>(Future<T> work) {
    final done = work.then<void>((_) {}, onError: (_) {});
    _writing.add(done);
    done.whenComplete(() => _writing.remove(done));
    return work;
  }

  /// Takes back the newest step. Null when there's nothing to undo. Pressed again while one is still being put
  /// back, it waits its turn.
  Future<UndoResult?> undo() {
    final result = _undoing.then((_) async {
      while (_writing.isNotEmpty) {
        await Future.wait(_writing.toList());
      }
      if (_steps.isEmpty) return null;
      final step = _steps.removeLast();
      final failed = await step.revert();
      return (label: step.label, failed: failed);
    });
    _undoing = result.then<void>((_) {}, onError: (_) {});
    return result;
  }
}
