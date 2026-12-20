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

/// Play only a full stream supplied by the selected provider. Short
/// excerpts are exclusively available through the separate preview button.
class InstantStreamService {
  static const _timeout = Duration(seconds: 8);
  static int _selection = 0;

  static int beginSelection() => ++_selection;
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
    final enabled = state.extensions.where(
      (extension) =>
          extension.enabled && extension.capabilities['streamPlayback'] == true,
    );
    Future<({Track track, String url, int rank})?> resolve(
      Track candidate,
      Extension? extension,
    ) async {
      var url = playableUrl(candidate.streamUrl);
      var quality = candidate.audioQuality;
      if (url == null && extension != null) {
        try {
          final result = await PlatformBridge.invokeExtensionAction(
            extension.id,
            'resolveStream',
            input: {'id': candidate.id},
          ).timeout(_timeout);
          if (result['success'] == false || result['is_preview'] == true) {
            return null;
          }
          url = playableUrl(result['stream_url']?.toString());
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
        final rows = await PlatformBridge.searchTracksWithMetadataProvider(
          extension.id,
          '${track.name} ${track.artistName}',
          limit: 12,
        ).timeout(_timeout);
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
          (a, b) =>
              audioQualityRank(b.audioQuality)
                  .compareTo(audioQualityRank(a.audioQuality)),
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
        if (extension.id != track.source && extension.hasMetadataProvider)
          fromProvider(extension),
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
    final streams = await candidates(track, ref.read(extensionProvider));
    if (!context.mounted || !isCurrentSelection(selection)) return true;
    if (streams.isEmpty) return false;
    try {
      final player = ref.read(musicPlayerControllerProvider);
      if (player.remote == null && await player.ensureInitialized() == null) {
        return false;
      }
      for (final stream in streams) {
        if (!context.mounted || !isCurrentSelection(selection)) return true;
        try {
          await player.playSingle(playableFromTrack(stream.track, stream.url));
          return true;
        } catch (_) {
          _log.w('Playback could not start; trying the next available stream');
        }
      }
    } catch (_) {
      _log.w('Playback could not start');
    }
    return false;
  }
}
