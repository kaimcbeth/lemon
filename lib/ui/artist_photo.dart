// A round artist photo. Until (or unless) a photo is found, it shows the
// artist's first album cover, or a coloured circle with their initial.
import 'package:flutter/material.dart';

import '../artist_photos.dart';
import 'widgets.dart';

class ArtistPhoto extends StatelessWidget {
  const ArtistPhoto({super.key, required this.artist, required this.size, this.coverPath, this.photos});
  final String artist;
  final double size;

  /// A song by the artist whose album cover stands in when there's no photo.
  final String? coverPath;

  final ArtistPhotos? photos;

  @override
  Widget build(BuildContext context) {
    final service = photos ?? ArtistPhotos.instance;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final file = service.photoFor(artist);
        final fallback = coverPath == null
            ? ArtistInitial(artist: artist, size: size)
            : ArtworkThumb(
                path: coverPath!, size: size, radius: 0, placeholder: ArtistInitial(artist: artist, size: size));
        final px = ((size * MediaQuery.devicePixelRatioOf(context)) / 64).ceil() * 64;
        return ClipOval(
          child: SizedBox(
            width: size,
            height: size,
            child: file == null
                ? fallback
                : Image.file(file,
                    key: ValueKey(file.path),
                    fit: BoxFit.cover,
                    cacheWidth: px,
                    gaplessPlayback: true,
                    // Still downloading, or a bad file: show the stand-in.
                    frameBuilder: (context, child, frame, sync) => frame == null && !sync ? fallback : child,
                    errorBuilder: (_, __, ___) => fallback),
          ),
        );
      },
    );
  }
}

/// A soft colour picked from the artist's name, with their initial.
class ArtistInitial extends StatelessWidget {
  const ArtistInitial({super.key, required this.artist, required this.size});
  final String artist;
  final double size;

  @override
  Widget build(BuildContext context) {
    final hue = (artist.hashCode % 360).abs().toDouble();
    final top = HSLColor.fromAHSL(1, hue, 0.35, 0.32).toColor();
    final bottom = HSLColor.fromAHSL(1, (hue + 40) % 360, 0.4, 0.18).toColor();
    var name = artist.trim();
    if (name.toLowerCase().startsWith('the ')) name = name.substring(4);
    final initial = name.characters.isEmpty ? '?' : name.characters.first.toUpperCase();
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [top, bottom]),
      ),
      alignment: Alignment.center,
      child: Text(initial,
          style: TextStyle(
              fontSize: size * 0.4, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: 0.45))),
    );
  }
}
