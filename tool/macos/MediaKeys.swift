
// Added by tool/patch_platforms.sh (from tool/macos/MediaKeys.swift).
// The Mac's play/pause, next and previous keys go to the app shown in Now
// Playing, never to its window. This puts Lemon there and passes each key on
// to lib/media_keys.dart over the lemon/media_keys channel.
class LemonMediaKeys {
  private static var channel: FlutterMethodChannel?

  static func register(with controller: FlutterViewController) {
    let channel = FlutterMethodChannel(name: "lemon/media_keys", binaryMessenger: controller.engine.binaryMessenger)
    self.channel = channel
    let center = MPRemoteCommandCenter.shared()
    let pass: [(MPRemoteCommand, String)] = [
      (center.togglePlayPauseCommand, "togglePlayPause"),
      (center.playCommand, "play"),
      (center.pauseCommand, "pause"),
      (center.nextTrackCommand, "next"),
      (center.previousTrackCommand, "previous"),
    ]
    for (command, method) in pass {
      command.isEnabled = true
      command.addTarget { _ in
        channel.invokeMethod(method, arguments: nil)
        return .success
      }
    }
    center.changePlaybackPositionCommand.isEnabled = true
    center.changePlaybackPositionCommand.addTarget { event in
      guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
      channel.invokeMethod("seek", arguments: Int(e.positionTime * 1000))
      return .success
    }
    channel.setMethodCallHandler { call, result in
      if call.method == "update" {
        update(call.arguments as? [String: Any] ?? [:])
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func update(_ a: [String: Any]) {
    let info = MPNowPlayingInfoCenter.default()
    guard let title = a["title"] as? String else {
      info.nowPlayingInfo = nil
      info.playbackState = .stopped
      return
    }
    let playing = a["playing"] as? Bool ?? false
    info.nowPlayingInfo = [
      MPMediaItemPropertyTitle: title,
      MPMediaItemPropertyArtist: a["artist"] as? String ?? "",
      MPMediaItemPropertyAlbumTitle: a["album"] as? String ?? "",
      MPMediaItemPropertyPlaybackDuration: Double(a["durationMs"] as? Int ?? 0) / 1000,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(a["positionMs"] as? Int ?? 0) / 1000,
      MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
    ]
    // macOS picks the app for the media keys by this, not by the info above.
    info.playbackState = playing ? .playing : .paused
  }
}
