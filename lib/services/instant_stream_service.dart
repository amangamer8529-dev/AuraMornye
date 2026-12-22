import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:mornye/services/froggy_catalog.dart';
import 'package:mornye/services/recording_lookup.dart';
import 'package:mornye/widgets/official_video_player.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/providers/extension_provider.dart';
import 'package:mornye/providers/music_player_provider.dart';
import 'package:mornye/providers/settings_provider.dart';
import 'package:mornye/services/platform_bridge.dart';
import 'package:mornye/services/playable_media.dart';
import 'package:mornye/services/provider_quality.dart';
import 'package:mornye/utils/logger.dart';

final _log = AppLogger('InstantStream');

/// Play only full streams supplied by enabled providers. Short
/// excerpts are exclusively available through the separate preview button.
class InstantStreamService {
  static const _timeout = Duration(seconds: 5);
  static final resolving = ValueNotifier<Track?>(null);

  // These registry releases expose metadata or download actions only.
  // Don't fan out every tap to all of them. A new version or a declared
  // playback capability gets probed normally.
  static const _metadataReleases = {
    'spotify-web': '1.10.9',
    'amazon': '2.3.24',
    'apple-music': '1.5.9',
    'soundcloud': '1.0.16',
    'ytmusic-spotiflac': '2.4.10',
    'deezer': '1.3.13',
    'qobuz-web': '1.2.31',
    'tidal-web': '1.2.23',
    'bugs-music': '2.0.7',
    'genie-music': '2.0.7',
    'melon-music': '2.0.7',
    'jiosaavn': '1.0.10',
    'beatport': '1.0.2',
    'jellyfin': '1.1.1',
  };

  static bool _searchable(Extension extension) =>
      (extension.hasMetadataProvider || extension.hasCustomSearch) &&
      (extension.capabilities['streamPlayback'] == true ||
          _metadataReleases[extension.id] != extension.version);

  // Without a recording ID, title, artist and duration are all necessary
  // to establish a match. Never search every catalog for a bare feed title.
  static bool _canMatch(Track track) =>
      (track.isrc ?? '').trim().isNotEmpty ||
      (track.duration > 0 &&
          track.artistName.trim().isNotEmpty &&
          track.name.trim().isNotEmpty);

  static Future<Track?> _publicMatch(Track track) async {
    if (!_canMatch(track)) return null;
    final client = http.Client();
    try {
      final rows = await FroggyCatalog(client)
          .songs('${track.name} ${primaryPerformer(track.artistName)}')
          .timeout(const Duration(seconds: 3));
      return rows.where((song) => sameRecording(track, song)).firstOrNull;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  static int _selection = 0;

  static int beginSelection() {
    resolving.value = null;
    return ++_selection;
  }

  static bool isCurrentSelection(int selection) => selection == _selection;

  static String? playableUrl(String? value) {
    final uri = Uri.tryParse(value?.trim() ?? '');
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri.toString();
  }

  /// Resolve only streams returned by enabled providers. Download capability
  /// never grants access to a stream, and preview URLs are never promoted.
  static Future<List<({Track track, String url, int rank})>> candidates(
    Track track,
    ExtensionState state,
  ) async {
    final enabled = state.extensions.where((extension) => extension.enabled);
    Future<({Track track, String url, int rank})?> resolve(
      Track candidate,
      Extension? extension,
    ) async {
      var url = playableUrl(candidate.streamUrl);
      var quality = candidate.audioQuality;
      if (url == null &&
          extension != null &&
          extension.capabilities['streamPlayback'] == true) {
        try {
          final result = await PlatformBridge.invokeExtensionAction(
            extension.id,
            'resolveStream',
            input: {
              'id': candidate.id,
              if (extension.id == 'amazon') 'quality': 'best',
            },
          ).timeout(_timeout);
          if (result['success'] == false ||
              result['is_preview'] == true ||
              result['isPreview'] == true) {
            return null;
          }
          url = playableUrl(
            (result['stream_url'] ?? result['streamUrl'])?.toString(),
          );
          quality =
              result['audio_quality']?.toString() ??
              result['quality']?.toString() ??
              quality;
        } catch (_) {
          return null;
        }
      }
      if (url == null || url == playableUrl(candidate.previewUrl)) return null;
      return (track: candidate, url: url, rank: audioQualityRank(quality));
    }

    Future<({Track track, String url, int rank})?> fromProvider(
      Extension extension,
    ) async {
      try {
        final query = '${track.name} ${track.artistName}';
        final rows =
            await (extension.hasMetadataProvider
                    ? PlatformBridge.searchTracksWithMetadataProvider(
                        extension.id,
                        query,
                        limit: 12,
                      )
                    : PlatformBridge.customSearchWithExtension(
                        extension.id,
                        query,
                      ))
                .timeout(_timeout);
        final matches = <Track>[];
        for (final row in rows) {
          try {
            final candidate = Track.fromBackendMap(row, source: extension.id);
            if (sameRecording(track, candidate)) matches.add(candidate);
          } catch (_) {
            // One malformed search result must not disqualify the provider.
          }
        }
        matches.sort(
          (a, b) => audioQualityRank(
            b.audioQuality,
          ).compareTo(audioQualityRank(a.audioQuality)),
        );
        final resolved = await Future.wait(
          matches.take(3).map((match) => resolve(match, extension)),
        );
        final valid = resolved.nonNulls.toList();
        valid.sort((a, b) => b.rank.compareTo(a.rank));
        return valid.firstOrNull;
      } catch (_) {
        return null;
      }
    }

    final results = await Future.wait([
      resolve(
        track,
        enabled.where((ext) => ext.id == track.source).firstOrNull,
      ),
      for (final extension in enabled)
        if (extension.id != track.source &&
            _canMatch(track) &&
            _searchable(extension))
          fromProvider(extension).timeout(_timeout, onTimeout: () => null),
    ]);
    final seen = <String>{};
    final ordered = results.nonNulls.toList().asMap().entries.toList();
    ordered.sort((a, b) {
      final rank = b.value.rank.compareTo(a.value.rank);
      return rank == 0 ? a.key.compareTo(b.key) : rank;
    });
    return [
      for (final entry in ordered)
        if (seen.add(entry.value.url)) entry.value,
    ];
  }

  static Future<bool> streamTrack(
    BuildContext context,
    WidgetRef ref,
    Track track,
  ) async {
    if (!context.mounted || !ref.read(settingsProvider).usesBuiltInPlayer) {
      return false;
    }
    final selection = beginSelection();
    final providers = ref.read(extensionProvider);
    resolving.value = track;
    bool current() => context.mounted && isCurrentSelection(selection);
    try {
      final streams = await candidates(track, providers);
      if (!current()) return true;
      if (streams.isEmpty &&
          !_canMatch(track) &&
          !RecordingLookup.hasPlatformId(track)) {
        return false;
      }
      final player = ref.read(musicPlayerControllerProvider);

      Future<bool> play(Track song, String url) async {
        try {
          if (player.remote == null &&
              await player.ensureInitialized() == null) {
            return false;
          }
          if (!current()) return true;
          await player.playSingle(playableFromTrack(song, url));
          return !player.streamStartFailed;
        } catch (_) {
          _log.w('Playback could not start; trying the next available stream');
          return false;
        }
      }

      for (final stream in streams) {
        if (!current() || await play(stream.track, stream.url)) return true;
      }
      if (!current()) return true;
      // For catalog-only results check the same recording, never a preview,
      // a download operation or the first unrelated text-search result.
      final video = Platform.isAndroid && player.remote == null
          ? RecordingLookup.video(track, providers)
          : Future<String?>.value(null);
      if (track.source != 'audius' && track.source != RecordingLookup.youtube) {
        final publicSong = await _publicMatch(track);
        if (!current()) return true;
        if (publicSong != null &&
            await play(publicSong, publicSong.streamUrl!)) {
          return true;
        }
      }
      final videoId = await video;
      if (!context.mounted || !isCurrentSelection(selection)) return true;
      if (videoId == null) {
        if (!Platform.isAndroid ||
            player.remote != null ||
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed) {
          return false;
        }
        final sent = await RecordingLookup.requestInMusicApp(
          track,
          ref.read(extensionProvider),
        );
        return sent || !current();
      }
      if (ref.read(playbackPlayingProvider)) await player.togglePlayPause(true);
      if (!context.mounted || !isCurrentSelection(selection)) return true;
      resolving.value = null;
      await OfficialVideoPlayer.show(context, track, videoId);
      return true;
    } catch (_) {
      _log.w('Playback could not start');
      return false;
    } finally {
      if (isCurrentSelection(selection)) resolving.value = null;
    }
  }
}
