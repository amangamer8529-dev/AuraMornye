import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/providers/extension_provider.dart';
import 'package:mornye/providers/music_player_provider.dart';
import 'package:mornye/providers/settings_provider.dart';
import 'package:mornye/services/platform_bridge.dart';
import 'package:mornye/services/playable_media.dart';
import 'package:mornye/utils/logger.dart';

final _log = AppLogger('InstantStream');

/// Play only a full stream supplied by the selected provider. Short
/// excerpts are exclusively available through the separate preview button.
class InstantStreamService {
  static const _timeout = Duration(seconds: 8);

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

  static Future<bool> streamTrack(
    BuildContext context,
    WidgetRef ref,
    Track track,
  ) async {
    if (!context.mounted || !ref.read(settingsProvider).usesBuiltInPlayer) {
      return false;
    }
    final source = track.source;
    var current = track;
    var stream = playableUrl(track.streamUrl);
    try {
      if (stream == null && source != null && source.isNotEmpty) {
        final extensions = ref.read(extensionProvider).extensions;
        final extension = extensions
            .where((item) => item.id == source && item.enabled)
            .firstOrNull;
        if (extension?.capabilities['streamPlayback'] == true) {
          final result = await PlatformBridge.invokeExtensionAction(
            source,
            'resolveStream',
            input: {'id': track.id},
          ).timeout(_timeout);
          stream = playableUrl(result['stream_url']?.toString());
        }
      }
    } catch (_) {
      _log.d('The selected extension could not resolve a full stream');
    }
    if (!context.mounted) return false;

    if (stream == null &&
        !track.hasPreview &&
        source != null &&
        source.isNotEmpty) {
      try {
        final results = await PlatformBridge.searchTracksWithMetadataProvider(
          source,
          '${track.name} ${track.artistName}',
          limit: 10,
        ).timeout(_timeout);
        for (final result in results) {
          final candidate = Track.fromBackendMap(result, source: source);
          if (candidate.id != track.id) continue;
          current = candidate;
          stream = playableUrl(candidate.streamUrl);
          break;
        }
      } catch (_) {
        _log.d('The selected provider could not refresh this track');
      }
    }
    if (!context.mounted) return false;

    if (stream == null) return false;
    try {
      final player = ref.read(musicPlayerControllerProvider);
      if (player.remote == null && await player.ensureInitialized() == null) {
        return false;
      }
      if (!context.mounted) return false;
      await player.playSingle(playableFromTrack(current, stream));
      return true;
    } catch (_) {
      _log.w('Playback could not start from the selected source');
      return false;
    }
  }
}
