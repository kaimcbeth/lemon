// The Browse / Tracks / Albums / Artists / Genres switch at the top left of the library.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'widgets.dart';

/// What the library shows: the column browser, a big track list with covers, or a grid of albums, artists or genres.
enum LibraryView {
  songs('Browse', Icons.view_column),
  tracks('Tracks', Icons.view_list),
  albums('Albums', Icons.album),
  artists('Artists', Icons.person),
  genres('Genres', Icons.category);

  const LibraryView(this.label, this.icon);
  final String label;
  final IconData icon;
}

class ViewSwitch extends StatelessWidget {
  const ViewSwitch({super.key, required this.value, required this.onChanged, this.compact = false});
  final LibraryView value;
  final ValueChanged<LibraryView> onChanged;

  /// Icons only, for narrow windows.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final mod = defaultTargetPlatform == TargetPlatform.macOS ? '⌘' : 'Ctrl+';
    return Container(
      height: 26,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(7)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final v in LibraryView.values)
          Tooltip(
            message: '${v.label} ($mod${v.index + 1})',
            waitDuration: const Duration(milliseconds: 600),
            child: InkWell(
              key: ValueKey('view-${v.name}'),
              onTap: () => onChanged(v),
              borderRadius: BorderRadius.circular(5),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 11),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: v == value ? kLemonColor : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(v.icon, size: 14, color: v == value ? Colors.black : Colors.white70),
                  if (!compact) ...[
                    const SizedBox(width: 5),
                    Text(v.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: v == value ? FontWeight.w700 : FontWeight.w500,
                          color: v == value ? Colors.black : Colors.white70,
                        )),
                  ],
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}
