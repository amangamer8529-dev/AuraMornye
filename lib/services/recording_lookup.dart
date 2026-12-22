import 'package:flutter/services.dart';
import 'package:mornye/models/extension.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/services/platform_bridge.dart';
import 'package:mornye/services/provider_quality.dart';

/// A provider track ID can be passed to the official player. It is never a
/// direct audio URL. Keep the fallback local to an enabled YouTube Music repo.
abstract final class RecordingLookup {
  static const _apps = MethodChannel('froggy/music-apps');

  /// This returns whether a playback request was accepted by Android.
  /// Only services explicitly enabled in Froggy may receive a query.
  static Future<bool> requestInMusicApp(
    Track track,
    ExtensionState state,
  ) async {
    if (track.isCollection ||
        track.name.trim().isEmpty ||
        track.artistName.trim().isEmpty) {
      return false;
    }
    final providers = [
      for (final id in const ['amazon', youtube])
        if (state.extensions.any((e) => e.enabled && e.id == id)) id,
    ];
    if (providers.isEmpty) return false;
    try {
      return await _apps.invokeMethod<bool>('requestPlayback', {
            'providers': providers,
            'title': track.name.trim(),
            'artist': track.artistName.trim(),
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static const youtube = 'ytmusic-spotiflac';
  static final _videoId = RegExp(r'^[a-zA-Z0-9_-]{11}$');

  static bool _isSpotifyTrack(Track track) =>
      (track.source == 'spotify-web' || track.source == 'spotify') &&
      RegExp(r'^[a-zA-Z0-9]{22}$').hasMatch(track.id);

  static bool hasPlatformId(Track track) =>
      (track.source == youtube && _videoId.hasMatch(track.id)) ||
      _isSpotifyTrack(track);

  static String? videoIdFromLink(String? value) {
    final uri = Uri.tryParse(value ?? '');
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort) {
      return null;
    }
    final id = switch (uri.host) {
      'youtu.be' when uri.pathSegments.length == 1 => uri.pathSegments.single,
      'music.youtube.com' ||
      'youtube.com' ||
      'www.youtube.com' ||
      'm.youtube.com' when uri.path == '/watch' => uri.queryParameters['v'],
      _ => null,
    };
    return id != null && _videoId.hasMatch(id) ? id : null;
  }

  static Future<String?> video(Track track, ExtensionState state) async {
    if (track.isCollection ||
        !state.extensions.any((e) => e.enabled && e.id == youtube)) {
      return null;
    }
    if (track.source == youtube && _videoId.hasMatch(track.id)) return track.id;
    final spotify = _isSpotifyTrack(track) ? track.id : '';
    final isrc = track.isrc?.trim() ?? '';
    Future<String?> linkedVideo() async {
      if (spotify.isEmpty && isrc.isEmpty) return null;
      try {
        final links = await PlatformBridge.getTrackPlatformLinks(
          spotifyId: spotify,
          isrc: isrc,
        ).timeout(const Duration(seconds: 3));
        return videoIdFromLink(links['youtubeMusic']) ??
            videoIdFromLink(links['youtube']);
      } catch (_) {
        return null;
      }
    }

    Future<String?> search() async {
      try {
        final rows = await PlatformBridge.customSearchWithExtension(
          youtube,
          '${track.name} ${primaryPerformer(track.artistName)}',
          options: const {'filter': 'tracks'},
        ).timeout(const Duration(seconds: 6));
        for (final row in rows) {
          try {
            final match = Track.fromBackendMap(row, source: youtube);
            if (_videoId.hasMatch(match.id) && sameRecording(track, match)) {
              return match.id;
            }
          } catch (_) {
            // A malformed item must not discard later matches.
          }
        }
      } catch (_) {
        // The extension might be offline or require a provider session.
      }
      return null;
    }

    // Prefer platform links tied to the recording. Run the fallback search
    // concurrently so a failed link lookup doesn't add a second timeout.
    final exact = linkedVideo();
    final byMetadata = search();
    return await exact ?? await byMetadata;
  }
}
