import 'package:http/http.dart' as http;
import 'package:mornye/models/track.dart';
import 'package:mornye/services/froggy_catalog.dart';
import 'package:mornye/services/platform_bridge.dart';

typedef RecordingLookup =
    Future<Map<String, String>> Function({String spotifyId, String isrc});

/// Music links only. Audio never passes through the download worker.
class RecordingLinks {
  static final _video = RegExp(r'^[a-zA-Z0-9_-]{11}$');
  static final _spotify = RegExp(r'^[a-zA-Z0-9]{22}$');

  // Starter picks for an empty Home. Pair each release with its official
  // player and retain artist and edition checks for other catalogs.
  static const picks = <({Track song, String video})>[
    (
      song: Track(
        id: 'deezer:140295501',
        source: 'deezer',
        name: 'Faded',
        artistName: 'Alan Walker',
        albumName: 'Faded',
        duration: 212,
        isrc: 'NOG841549010',
        coverUrl: 'https://api.deezer.com/album/15103893/image?size=big',
      ),
      video: 'pIWaVJPl0-c',
    ),
    (
      song: Track(
        id: 'deezer:2104071737',
        source: 'deezer',
        name: 'Kesariya',
        artistName: 'Pritam, Arijit Singh, Amitabh Bhattacharya',
        albumName: 'Brahmastra',
        duration: 257,
        isrc: 'INS172300194',
        coverUrl: 'https://api.deezer.com/album/395391917/image?size=big',
      ),
      video: 'NJAv_7lHUIU',
    ),
    (
      song: Track(
        id: 'deezer:908604612',
        source: 'deezer',
        name: 'Blinding Lights',
        artistName: 'The Weeknd',
        albumName: 'After Hours',
        duration: 200,
        isrc: 'USUG11904206',
        coverUrl: 'https://api.deezer.com/album/137217782/image?size=big',
      ),
      video: 'fHI8X4OXluQ',
    ),
    (
      song: Track(
        id: 'deezer:645583792',
        source: 'deezer',
        name: 'On My Way',
        artistName: 'Alan Walker, Sabrina Carpenter, Farruko',
        albumName: 'On My Way',
        duration: 193,
        isrc: 'NOG841901010',
        coverUrl: 'https://api.deezer.com/album/89766992/image?size=big',
      ),
      video: 'Hkvopu9hVd8',
    ),
  ];

  static String? youtubeId(String? url) {
    final uri = Uri.tryParse(url?.trim() ?? '');
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort) {
      return null;
    }
    final parts = uri.pathSegments;
    final id = switch (uri.host) {
      'youtu.be' when parts.length == 1 => parts.first,
      'youtube.com' ||
      'www.youtube.com' ||
      'music.youtube.com' ||
      'm.youtube.com' when uri.path == '/watch' => uri.queryParameters['v'],
      'www.youtube.com' || 'www.youtube-nocookie.com'
          when parts.length == 2 && parts.first == 'embed' =>
        parts.last,
      _ => null,
    };
    return id != null && _video.hasMatch(id) ? id : null;
  }

  static String? embeddedId(Track track) {
    if (track.isCollection) return null;
    final direct = youtubeId(track.streamUrl) ?? youtubeId(track.id);
    if (direct != null) return direct;
    final source = track.source?.toLowerCase() ?? '';
    final id = track.id.trim();
    final raw = id.split(':').last;
    if (_video.hasMatch(raw) &&
        (id.startsWith('youtube:') ||
            id.startsWith('ytmusic:') ||
            source == 'youtube' ||
            source == 'ytmusic' ||
            source == 'youtube_music')) {
      return raw;
    }
    for (final pick in picks) {
      if (FroggyCatalog.sameRecording(track, pick.song)) return pick.video;
    }
    return null;
  }

  static String? spotifyId(String id) {
    final uri = Uri.tryParse(id);
    final value =
        uri != null &&
            uri.host == 'open.spotify.com' &&
            uri.pathSegments.length >= 2 &&
            uri.pathSegments[uri.pathSegments.length - 2] == 'track'
        ? uri.pathSegments.last
        : id.replaceFirst(RegExp(r'^spotify:(track:)?'), '');
    return _spotify.hasMatch(value) ? value : null;
  }

  static Future<String?> resolve(
    Track track, {
    RecordingLookup? lookup,
    http.Client? client,
  }) async {
    if (track.isCollection || track.source == 'local') return null;
    final known = embeddedId(track);
    if (known != null) return known;
    final spotify = spotifyId(track.id.trim());
    var code = FroggyCatalog.isrc(track.isrc);
    final transport=client??http.Client();
    try {
      final catalog=FroggyCatalog(transport);
      if (lookup == null || client != null) {
        try {
          final links=await catalog.videoLinks(track);
          for (final url in links) {
            final id=youtubeId(url);
            if (id!=null) return id;
          }
        } catch (_) {
          // The native catalog can still resolve a Spotify ID or an ISRC.
        }
      }
      if (spotify == null && code == null) {
        if (track.name.trim().isEmpty || track.artistName.trim().isEmpty) {
          return null;
        }
        try {
          code = await catalog.lookupIsrc(track);
        } catch (_) {
          return null;
        }
        if (code == null) return null;
        final found = embeddedId(track.copyWith(isrc: code));
        if (found != null) return found;
      }
    } finally {
      if (client == null) transport.close();
    }
    final resolveLinks=lookup??PlatformBridge.getTrackPlatformLinks;
    // Resolve by recording, never by the top text search hit.
    for (final entry in [
      if (spotify != null) (spotify, ''),
      if (code != null) ('', code),
    ]) {
      try {
        final links = await resolveLinks(
          spotifyId: entry.$1,
          isrc: entry.$2,
        ).timeout(const Duration(seconds: 9));
        final video =
            youtubeId(links['youtubeMusic']) ?? youtubeId(links['youtube']);
        if (video != null) return video;
      } catch (_) {
        // A second recording identifier can still have a working link.
      }
    }
    return null;
  }
}
