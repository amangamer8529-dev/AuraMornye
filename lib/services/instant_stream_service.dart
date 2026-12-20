import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:mornye/screens/recording_player.dart';
import 'package:mornye/services/recording_links.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/providers/extension_provider.dart';
import 'package:mornye/providers/music_player_provider.dart';
import 'package:mornye/providers/settings_provider.dart';
import 'package:mornye/services/platform_bridge.dart';
import 'package:mornye/services/playable_media.dart';
import 'package:mornye/utils/logger.dart';

final _log = AppLogger('InstantStream');

/// Resolve direct audio first, then the same recording in a visible
/// provider player. No play action can add a song to Downloads.
class InstantStreamService {
  static const _timeout = Duration(seconds: 6);
  static int _selection = 0;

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
    if (track.isCollection || track.source == 'local') return false;
    final selection = ++_selection;
    final source = track.source;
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
    if (!context.mounted || selection != _selection) return true;
    if (stream == track.previewUrl?.trim()) stream = null;
    final video = RecordingLinks.youtubeId(stream);
    if (stream == null || video != null) {
      if (!Platform.isAndroid) return false;
      final selected = video == null
          ? track
          : track.copyWith(streamUrl: stream);
      unawaited(
        Navigator.of(context, rootNavigator: true).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => RecordingPlayer(track: selected),
          ),
        ),
      );
      return true;
    }
    try {
      final player = ref.read(musicPlayerControllerProvider);
      if (player.remote == null && await player.ensureInitialized() == null) {
        return false;
      }
      if (!context.mounted || selection != _selection) return true;
      await player.playSingle(playableFromTrack(track, stream));
      return true;
    } catch (_) {
      _log.w('Playback could not start from the selected source');
      return false;
    }
  }
}
