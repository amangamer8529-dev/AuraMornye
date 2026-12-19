import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/providers/extension_provider.dart';
import 'package:mornye/providers/music_player_provider.dart';
import 'package:mornye/providers/preview_player_provider.dart';
import 'package:mornye/providers/settings_provider.dart';
import 'package:mornye/services/platform_bridge.dart';
import 'package:mornye/services/playable_media.dart';
import 'package:mornye/utils/logger.dart';
import 'package:mornye/widgets/app_snack_bar.dart';

final _log = AppLogger('InstantStream');

/// Only play links supplied by the selected provider. A preview may be
/// shorter than the song and uses the dedicated preview player.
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

    try {
      if (stream != null) {
        await ref
            .read(musicPlayerControllerProvider)
            .playSingle(playableFromTrack(current, stream));
        return true;
      }

      final preview = current.previewUrl?.trim();
      if (preview == null || preview.isEmpty) return false;
      if (playableUrl(preview) == null &&
          Uri.tryParse(preview)?.scheme != deferredPreviewScheme) {
        return false;
      }
      final refresh = ref.read(previewLinkRefreshProvider);
      await ref
          .read(previewPlayerProvider.notifier)
          .play(preview, refresh: () => refresh(current));
      if (!context.mounted) return true;
      if (!ref.read(previewPlayerProvider).isActiveUrl(preview)) return false;
      showAppSnackBar(
        context,
        content: const Text('Playing available preview'),
      );
      return true;
    } catch (_) {
      _log.w('Playback could not start from the selected source');
      return false;
    }
  }
}
