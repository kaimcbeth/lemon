// YouTube: turns a pasted link into MP3s in the music folder.
//
// Lemon fetches the video's audio-only stream (no video is downloaded),
// converts it to MP3 at the chosen bitrate with FFmpeg, adds the title,
// artist and the video's thumbnail as cover art, and saves it in
// Music folder/YouTube/Artist/Title.mp3.

import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

/// What a pasted link points at.
sealed class YouTubeLink {
  const YouTubeLink();

  /// Reads a pasted link. Null if it isn't YouTube.
  /// A link to a video inside a playlist (watch?v=…&list=…) means just that
  /// video; a link to the playlist itself means every video in it.
  static YouTubeLink? parse(String text) {
    final s = text.trim();
    if (s.isEmpty) return null;
    final looksLikeYouTube =
        RegExp(r'(^|\.|//)(youtube\.com|youtu\.be|youtube-nocookie\.com)(/|$)', caseSensitive: false).hasMatch(s);
    if (!looksLikeYouTube) return null;
    final video = VideoId.parseVideoId(s);
    if (video != null) return YouTubeVideoLink(video);
    final list = PlaylistId.parsePlaylistId(s);
    if (list != null) return YouTubePlaylistLink(list);
    return null;
  }
}

class YouTubeVideoLink extends YouTubeLink {
  const YouTubeVideoLink(this.id);
  final String id;
}

class YouTubePlaylistLink extends YouTubeLink {
  const YouTubePlaylistLink(this.id);
  final String id;
}

/// Bits that YouTube titles add which aren't part of the song's name.
final _noise = RegExp(
  r'\s*[\(\[](official\s*(music\s*)?(video|audio|lyric\s*video|visuali[sz]er)|music\s*video|lyrics?(\s*video)?|audio|hd|hq|4k|visuali[sz]er|explicit|clean)[\)\]]',
  caseSensitive: false,
);

/// Works out artist and title from a video's title and channel name.
/// "Artist - Song (Official Video)" gives Artist / Song; otherwise the
/// channel is the artist ("Artist - Topic" channels lose the " - Topic").
({String artist, String title}) guessArtistTitle(String videoTitle, String channel) {
  var t = videoTitle.replaceAll(_noise, '').trim();
  final ch = channel
      .replaceFirst(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
      .replaceFirst(RegExp(r'VEVO$'), '')
      .trim();
  final m = RegExp(r'^(.+?)\s+[-–—]\s+(.+)$').firstMatch(t);
  if (m != null) {
    final artist = m.group(1)!.trim();
    final title = m.group(2)!.replaceAll(RegExp(r'^"(.*)"$'), r'$1').trim();
    if (artist.isNotEmpty && title.isNotEmpty) return (artist: artist, title: title);
  }
  if (t.isEmpty) t = videoTitle.trim();
  return (artist: ch.isEmpty ? 'Unknown Artist' : ch, title: t.isEmpty ? 'Untitled' : t);
}

/// One video's details once looked up.
class YouTubeVideoInfo {
  YouTubeVideoInfo(
      {required this.id, required this.artist, required this.title, required this.size, required this.extension});
  final String id;
  final String artist, title;
  final int size; // bytes of audio to fetch
  final String extension; // m4a or webm
}

class YouTubeFetcher {
  YoutubeExplode? _yt;
  YoutubeExplode get yt => _yt ??= YoutubeExplode();

  /// The video ids in a playlist, in order.
  Future<List<String>> playlistVideos(String playlistId) async {
    return [await for (final v in yt.playlists.getVideos(playlistId)) v.id.value];
  }

  /// Looks up a video and picks its best audio stream.
  Future<(YouTubeVideoInfo, AudioOnlyStreamInfo)> lookUp(String id) async {
    final video = await yt.videos.get(id);
    final manifest = await yt.videos.streamsClient.getManifest(id);
    final audio = manifest.audioOnly;
    if (audio.isEmpty) throw Exception('no audio found');
    // AAC (in mp4) converts everywhere; fall back to whatever there is.
    final mp4 = audio.where((a) => a.container == StreamContainer.mp4);
    final pick = mp4.isNotEmpty ? mp4.withHighestBitrate() : audio.withHighestBitrate();
    final music = video.musicData.firstOrNull;
    final guess = guessArtistTitle(video.title, video.author);
    final info = YouTubeVideoInfo(
      id: id,
      artist: (music?.artist?.trim().isNotEmpty ?? false) ? music!.artist!.trim() : guess.artist,
      title: (music?.song?.trim().isNotEmpty ?? false) ? music!.song!.trim() : guess.title,
      size: pick.size.totalBytes,
      extension: pick.container == StreamContainer.mp4 ? 'm4a' : pick.container.name,
    );
    return (info, pick);
  }

  /// Saves the audio stream to [to], reporting bytes as they arrive.
  Future<void> download(AudioOnlyStreamInfo stream, File to, void Function(int received) onProgress) async {
    final sink = to.openWrite();
    var received = 0;
    try {
      await for (final chunk in yt.videos.streamsClient.get(stream)) {
        sink.add(chunk);
        received += chunk.length;
        onProgress(received);
      }
    } finally {
      await sink.close();
    }
  }

  /// The video's thumbnail as a JPEG, or null if none could be fetched.
  Future<File?> thumbnail(String id, File to) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      for (final name in ['maxresdefault', 'hqdefault']) {
        try {
          final req = await client.getUrl(Uri.parse('https://i.ytimg.com/vi/$id/$name.jpg'));
          final res = await req.close().timeout(const Duration(seconds: 20));
          if (res.statusCode != 200) {
            await res.drain<void>();
            continue;
          }
          await res.pipe(to.openWrite());
          if (await to.length() > 2000) return to;
        } catch (_) {}
      }
      return null;
    } finally {
      client.close(force: true);
    }
  }

  void close() {
    _yt?.close();
    _yt = null;
  }
}

/// Converts the downloaded audio to MP3 with tags and cover art.
Future<void> convertYouTubeAudio({
  required String input,
  required String output,
  required int kbps,
  required YouTubeVideoInfo info,
  String? cover,
}) async {
  await Directory(File(output).parent.path).create(recursive: true);
  Future<bool> run(List<String> args) async {
    final session = await FFmpegKit.executeWithArguments(args);
    return ReturnCode.isSuccess(await session.getReturnCode());
  }

  final tags = [
    '-metadata',
    'title=${info.title}',
    '-metadata',
    'artist=${info.artist}',
    '-metadata',
    'comment=https://www.youtube.com/watch?v=${info.id}',
  ];
  final audio = ['-c:a', 'libmp3lame', '-b:a', '${kbps}k', '-id3v2_version', '3'];
  var ok = false;
  if (cover != null) {
    ok = await run([
      '-y',
      '-hide_banner',
      '-i',
      input,
      '-i',
      cover,
      '-map',
      '0:a:0',
      '-map',
      '1:v:0',
      '-c:v',
      'copy',
      '-disposition:v',
      'attached_pic',
      '-metadata:s:v',
      'title=Album cover',
      '-metadata:s:v',
      'comment=Cover (front)',
      '-map_metadata',
      '-1',
      ...tags,
      ...audio,
      output,
    ]);
  }
  if (!ok)
    ok = await run(
        ['-y', '-hide_banner', '-i', input, '-map', '0:a:0', '-vn', '-map_metadata', '-1', ...tags, ...audio, output]);
  if (!ok) throw Exception('conversion failed');
}

/// A short, plain reason for a failed YouTube download.
String youTubeErrorText(Object e) => switch (e) {
      VideoRequiresPurchaseException() => 'this video has to be bought',
      VideoUnavailableException() => "the video isn't available (private, removed or blocked)",
      VideoUnplayableException() => "YouTube won't play this one (age limit or region?)",
      RequestLimitExceededException() => 'YouTube is turning away requests; try again later',
      SocketException() || HttpException() => 'no connection to YouTube',
      YoutubeExplodeException() => "YouTube didn't answer as expected",
      _ when '$e'.contains('conversion failed') => 'could not convert to MP3',
      _ => 'something went wrong (${_short('$e')})',
    };

String _short(String s) {
  final line = s.split('\n').first.trim();
  return line.length > 80 ? '${line.substring(0, 80)}…' : line;
}
