import 'package:flutter/material.dart';

/// The looks Lemon can wear, chosen in Settings → Appearance.
enum AppSkin {
  lemon('Lemon', 'Dark, with lemon'),
  aero('Frutiger Aero', 'Glass, sky and wet grass');

  const AppSkin(this.label, this.blurb);
  final String label, blurb;

  static AppSkin parse(String? s) => values.where((k) => k.name == s).firstOrNull ?? lemon;
}

/// The setting that remembers the chosen skin.
const kSkinSetting = 'skin';

/// The meadow behind the Frutiger Aero skin (painted by tool/make_aero_background.html).
const _meadow = AssetImage('assets/skins/aero.webp');

/// Every colour that changes with the skin. Widgets read these while building, so they can't be const where
/// they use one; [use] rebuilds the whole app when the skin changes.
abstract final class Skin {
  static final notifier = ValueNotifier(AppSkin.lemon);
  static AppSkin get current => notifier.value;
  static bool get aero => current == AppSkin.aero;

  static void use(AppSkin skin) {
    if (skin == current) return;
    notifier.value = skin;
    // Widgets read the colours directly rather than through the theme, so each one has to build again. This
    // keeps their state: the open dialog, the scroll positions, the text in the search box.
    void rebuild(Element e) {
      e.markNeedsBuild();
      e.visitChildren(rebuild);
    }

    final root = WidgetsBinding.instance.rootElement;
    if (root != null) rebuild(root);
  }

  // ---------------------------------------------------------------- highlights

  /// Lemon, or the lime of the Aero skin: ratings, the playing song, whatever is switched on.
  static Color get accent => aero ? const Color(0xFFD2FF52) : const Color(0xFFF5D90A);
  static Color get red => aero ? const Color(0xFFFFD0C4) : Colors.redAccent;
  static Color get orange => aero ? const Color(0xFFFFDD9B) : Colors.orangeAccent;
  static Color get green => aero ? const Color(0xFF8DFF6A) : Colors.greenAccent;

  // ---------------------------------------------------------------- text and lines

  // Faint greys that read well on near-black disappear on a blue sky, so Aero's are stronger.
  static Color get white10 => aero ? const Color(0x2EFFFFFF) : Colors.white10;
  static Color get white12 => aero ? const Color(0x47FFFFFF) : Colors.white12;
  static Color get white24 => aero ? const Color(0x8CFFFFFF) : Colors.white24;
  static Color get white30 => aero ? const Color(0xC2FFFFFF) : Colors.white30;
  static Color get white38 => aero ? const Color(0xD1FFFFFF) : Colors.white38;
  static Color get white54 => aero ? const Color(0xE0FFFFFF) : Colors.white54;
  static Color get white60 => aero ? const Color(0xE8FFFFFF) : Colors.white60;
  static Color get white70 => aero ? const Color(0xF2FFFFFF) : Colors.white70;

  /// White text at [alpha], for the strengths Flutter has no name for.
  static Color text(double alpha) => Colors.white.withValues(alpha: aero ? 0.7 + alpha * 0.3 : alpha);

  // ---------------------------------------------------------------- surfaces

  /// Behind everything. Aero's is only seen until the picture has loaded.
  static Color get window => aero ? const Color(0xFF1B66B5) : const Color(0xFF1C1C1E);

  /// The page inside the main panel: see-through on glass.
  static Color get page => aero ? Colors.transparent : const Color(0xFF1C1C1E);

  /// Toolbars, column headers and other strips across a page. Each keeps its own [lemon] grey.
  static Color strip(Color lemon) => aero ? const Color(0x1FFFFFFF) : lemon;

  /// Stands in for missing artwork. Solid on glass, or the cover's shadow would show through it.
  static Color get noArt => aero ? const Color(0xFF3F88D0) : Colors.white10;

  /// A solid backing for something small that sits on top of a page.
  static Color get field => aero ? const Color(0xFF14549B) : const Color(0xFF1C1C1E);

  /// Things that float: drag labels, chart tooltips, suggestion lists.
  static Color popup(Color lemon) => aero ? const Color(0xF50F4C92) : lemon;

  /// The phone's mini player.
  static Color get miniPlayer => aero ? const Color(0xD90B4A7C) : const Color(0xFF2A2A2C);

  /// The top of an artist's, album's or genre's page.
  static List<Color> get pageHeader =>
      aero ? const [Color(0x2EFFFFFF), Color(0x0AFFFFFF)] : const [Color(0xFF3A3726), Color(0xFF232325)];

  /// Fades the picture at the top of a playlist into the page.
  static List<Color> get playlistFade =>
      aero ? const [Color(0x000B4488), Color(0x660B4488)] : const [Color(0x001C1C1E), Color(0xFF1C1C1E)];

  /// A row in a song list. Always a decoration, so picking a row never changes its widget tree.
  static BoxDecoration row({bool selected = false, bool odd = false}) {
    if (!aero) {
      return BoxDecoration(
          color: selected
              ? accent.withValues(alpha: 0.28)
              : (odd ? Colors.white.withValues(alpha: 0.03) : Colors.transparent));
    }
    return selected ? _glassHighlight : BoxDecoration(color: odd ? const Color(0x0FFFFFFF) : Colors.transparent);
  }

  static const _glassHighlight = BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0x73FFFFFF), Color(0x2EFFFFFF), Color(0x1AFFFFFF), Color(0x40FFFFFF)],
      stops: [0, 0.48, 0.52, 1],
    ),
  );

  /// The chosen item in the sidebar.
  static BoxDecoration sidebarItem(bool selected) {
    final radius = BorderRadius.circular(aero ? 9 : 6);
    if (!selected) return BoxDecoration(borderRadius: radius);
    return aero
        ? _glassHighlight.copyWith(borderRadius: radius, border: Border.all(color: const Color(0x80FFFFFF)))
        : BoxDecoration(color: accent.withValues(alpha: 0.18), borderRadius: radius);
  }

  /// The lit part of a switch with a few choices. Its text is black on both skins.
  static BoxDecoration pill(bool on, {double radius = 5}) => BoxDecoration(
        color: on ? accent : Colors.transparent,
        gradient: on && aero ? gel : null,
        borderRadius: BorderRadius.circular(radius),
      );

  /// Green gel: bright on top, a hard line across the middle, light pooling at the bottom.
  static const gel = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFFE9FFC2), Color(0xFFA6EE4B), Color(0xFF74D61C), Color(0xFFB4F24E)],
    stops: [0, 0.49, 0.51, 1],
  );

  // ---------------------------------------------------------------- theme

  static ThemeData get theme {
    final lemonScheme = ColorScheme.fromSeed(seedColor: const Color(0xFFF5D90A), brightness: Brightness.dark);
    if (!aero) {
      return ThemeData(
        colorScheme: lemonScheme,
        useMaterial3: true,
        visualDensity: VisualDensity.compact,
        scaffoldBackgroundColor: window,
        dividerColor: Colors.white12,
      );
    }
    const ink = Color(0xFF0A2E14), panel = Color(0xFF14549B);
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF1F7BD6), brightness: Brightness.dark).copyWith(
      primary: accent,
      onPrimary: ink,
      secondary: accent,
      onSecondary: ink,
      secondaryContainer: const Color(0xFF2E86D8),
      onSecondaryContainer: Colors.white,
      surface: panel,
      surfaceContainerLowest: panel,
      surfaceContainerLow: panel,
      surfaceContainer: panel,
      surfaceContainerHigh: panel,
      surfaceContainerHighest: const Color(0xFF2C70B8),
      onSurface: Colors.white,
      onSurfaceVariant: const Color(0xFFE3F2FF),
      outline: const Color(0xB3FFFFFF),
      outlineVariant: const Color(0x59FFFFFF),
      error: red,
      onError: const Color(0xFF5A1207),
    );
    const edge = BorderSide(color: Color(0x8CFFFFFF));
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      visualDensity: VisualDensity.compact,
      scaffoldBackgroundColor: Colors.transparent,
      dividerColor: const Color(0x40FFFFFF),
      dividerTheme: const DividerThemeData(color: Color(0x40FFFFFF)),
      appBarTheme: const AppBarTheme(backgroundColor: Color(0x8C0B4A8C), scrolledUnderElevation: 0),
      navigationBarTheme: const NavigationBarThemeData(backgroundColor: Color(0xD90B4A7C), indicatorColor: Color(0x59FFFFFF)),
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xF714549B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: edge),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: const Color(0xF514549B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: edge),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: Color(0xFFEAF6FF),
        contentTextStyle: TextStyle(color: Color(0xFF0B3A6B)),
        actionTextColor: Color(0xFF0B5FB5),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? white38 : ink),
          backgroundBuilder: (context, states, child) => DecoratedBox(
            decoration: states.contains(WidgetState.disabled)
                ? const BoxDecoration()
                : const ShapeDecoration(shape: StadiumBorder(side: BorderSide(color: Color(0xCCFFFFFF))), gradient: gel),
            child: child,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.disabled) ? white38 : Colors.white),
          side: const WidgetStatePropertyAll(edge),
          backgroundBuilder: (context, states, child) =>
              DecoratedBox(decoration: _glassHighlight.copyWith(borderRadius: BorderRadius.circular(40)), child: child),
        ),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: Color(0x2EFFFFFF),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(10)), borderSide: edge),
        hintStyle: TextStyle(color: Color(0xE0FFFFFF)),
      ),
      sliderTheme: const SliderThemeData(thumbColor: Colors.white, inactiveTrackColor: Color(0x66FFFFFF)),
    );
  }
}

/// The very back of a screen: a plain dark window, or the Aero meadow. [dim] tints the picture for phone
/// screens, whose text sits straight on it with no glass panel in between.
class SkinBackdrop extends StatelessWidget {
  const SkinBackdrop({super.key, required this.child, this.dim = false});
  final bool dim;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: Skin.window,
          // The sun and the tall grass are on the right, so keep those when a narrow window crops the picture.
          image: Skin.aero
              ? DecorationImage(
                  image: _meadow,
                  fit: BoxFit.cover,
                  alignment: const Alignment(0.7, 1),
                  colorFilter: dim ? const ColorFilter.mode(Color(0x99094C8C), BlendMode.srcATop) : null,
                )
              : null,
        ),
        child: child,
      );
}

/// One part of the main window: flat in [lemon] grey, or a rounded sheet of glass with [margin] around it.
/// The widgets are the same on both skins, so switching keeps the state of everything inside.
class SkinPanel extends StatelessWidget {
  const SkinPanel({super.key, required this.lemon, required this.child, this.margin = EdgeInsets.zero});
  final Color lemon;
  final EdgeInsets margin;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final aero = Skin.aero;
    final radius = BorderRadius.circular(aero ? 14 : 0);
    return Padding(
      padding: aero ? margin : EdgeInsets.zero,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: aero ? Border.all(color: const Color(0x99FFFFFF)) : null,
        ),
        child: ClipRRect(
          clipBehavior: aero ? Clip.antiAlias : Clip.none,
          borderRadius: radius,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: aero ? null : lemon,
              gradient: aero
                  ? const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      // Deepest where the sun is, so white text over it stays readable.
                      colors: [Color(0x991C66BC), Color(0xB3094C9A), Color(0x8C094C9A), Color(0x8C06404F)],
                      stops: [0, 0.12, 0.42, 1],
                    )
                  : null,
            ),
            child: Material(type: MaterialType.transparency, child: child),
          ),
        ),
      ),
    );
  }
}

/// The big play/pause symbol: a lemon disc, or a green gel button.
class PlayPauseIcon extends StatelessWidget {
  const PlayPauseIcon({super.key, required this.playing});
  final bool playing;

  @override
  Widget build(BuildContext context) {
    if (!Skin.aero) return Icon(playing ? Icons.pause_circle_filled : Icons.play_circle_filled);
    final size = IconTheme.of(context).size ?? 38;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0xE6FFFFFF), width: size / 26),
        gradient: const RadialGradient(
          center: Alignment(0, 0.75),
          radius: 0.95,
          colors: [Color(0xFFD9FF7A), Color(0xFF6FD51B), Color(0xFF2E9A12)],
          stops: [0, 0.55, 1],
        ),
        boxShadow: const [BoxShadow(color: Color(0x8CB9FF5A), blurRadius: 8)],
      ),
      child: Stack(alignment: Alignment.center, children: [
        // The shine across the top half.
        Align(
          alignment: const Alignment(0, -0.85),
          child: Container(
            width: size * 0.66,
            height: size * 0.36,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.all(Radius.elliptical(size * 0.33, size * 0.18)),
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xE6FFFFFF), Color(0x1AFFFFFF)],
              ),
            ),
          ),
        ),
        Icon(playing ? Icons.pause : Icons.play_arrow, size: size * 0.6, color: const Color(0xFF0A2E14)),
      ]),
    );
  }
}

/// Settings → Appearance: a little picture of each skin. Clicking one puts it on straight away.
class SkinPicker extends StatelessWidget {
  const SkinPicker({super.key, required this.onPick});
  final ValueChanged<AppSkin> onPick;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 14, runSpacing: 12, children: [
        for (final s in AppSkin.values)
          Semantics(
            button: true,
            selected: s == Skin.current,
            child: InkWell(
              key: ValueKey('skin-${s.name}'),
              borderRadius: BorderRadius.circular(10),
              onTap: () => onPick(s),
              child: SizedBox(
                width: 176,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _SkinThumb(skin: s, on: s == Skin.current),
                  const SizedBox(height: 6),
                  Row(children: [
                    Flexible(
                        child: Text(s.label,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
                    if (s == Skin.current) ...[
                      const SizedBox(width: 5),
                      Icon(Icons.check_circle, size: 14, color: Skin.accent),
                    ],
                  ]),
                  Text(s.blurb, style: TextStyle(fontSize: 11, color: Skin.white54)),
                ]),
              ),
            ),
          ),
      ]);
}

class _SkinThumb extends StatelessWidget {
  const _SkinThumb({required this.skin, required this.on});
  final AppSkin skin;
  final bool on;

  @override
  Widget build(BuildContext context) {
    final aero = skin == AppSkin.aero;
    final radius = BorderRadius.circular(aero ? 4 : 0);
    Widget box({double? width, double? height, Widget? child}) => Container(
          width: width,
          height: height,
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: aero ? const Color(0x80094C9A) : const Color(0xFF2A2A2C),
            borderRadius: radius,
            border: aero ? Border.all(color: const Color(0x99FFFFFF), width: 0.7) : null,
          ),
          child: child,
        );
    Widget line(double width, Color color) =>
        Container(width: width, height: 3, margin: const EdgeInsets.only(bottom: 5), color: color);
    final accent = aero ? const Color(0xFFA6EE4B) : const Color(0xFFF5D90A);
    final gap = aero ? 4.0 : 1.0;
    return Container(
      height: 104,
      padding: EdgeInsets.all(aero ? 5 : 0),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: on ? Skin.accent : Skin.white24, width: on ? 2.5 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF1C1C1E),
        borderRadius: BorderRadius.circular(8),
        image: aero ? const DecorationImage(image: _meadow, fit: BoxFit.cover, alignment: Alignment(0.7, 1)) : null,
      ),
      child: Column(children: [
        box(
          height: 20,
          child: Row(children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: accent, shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Expanded(child: Container(height: 2, color: Colors.white54)),
          ]),
        ),
        SizedBox(height: gap),
        Expanded(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            box(
              width: 42,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                line(26, accent),
                line(22, Colors.white54),
                line(24, Colors.white54),
              ]),
            ),
            SizedBox(width: gap),
            Expanded(
              child: box(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  line(70, Colors.white70),
                  line(84, Colors.white38),
                  line(62, accent),
                  line(78, Colors.white38),
                ]),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}
