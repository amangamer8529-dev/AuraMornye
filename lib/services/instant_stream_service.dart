import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:mornye/screens/recording_player.dart';
import 'package:mornye/services/froggy_catalog.dart';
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

  static String? fullAudio(Track track, String? url) {
    final candidate = playableUrl(url);
    return candidate == track.previewUrl?.trim() ? null : candidate;
  }

  static Future<String?> _resolve(String source, Track track) async {
    try {
      final result = await PlatformBridge.invokeExtensionAction(
        source,
        'resolveStream',
        input: {'id': track.id},
      ).timeout(_timeout);
      return fullAudio(track, result['stream_url']?.toString());
    } catch (_) {
      return null;
    }
  }

  /// Extensions use their own track IDs. Never supply a foreign ID or
  /// accept the first title hit as a substitute for the selected song.
  static Future<String?> _matchingStream(String source, Track track) async {
    try {
      final rows=await PlatformBridge.searchTracksWithMetadataProvider(
        source, '${track.artistName} ${track.name}',limit:8,
      ).timeout(const Duration(seconds:3));
      for (final row in rows) {
        final other=Track.fromBackendMap(row,source:source);
        if (!FroggyCatalog.sameRecording(track,other)) continue;
        final direct=fullAudio(other,other.streamUrl);
        if (direct!=null) return direct;
        if (other.id.isNotEmpty) return await _resolve(source,other);
      }
    } catch (_) {
      // A provider can be offline or unable to play this song.
    }
    return null;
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
    var stream = fullAudio(track,track.streamUrl);
    if(stream==null){
      final enabled=ref.read(extensionProvider).extensions.where(
        (e)=>e.enabled && e.capabilities['streamPlayback']==true,
      ).toList();
      if(source!=null && enabled.any((e)=>e.id==source)){
        stream=await _resolve(source,track);
      }
      if (!context.mounted || selection!=_selection) return true;
      if (stream==null && ref.read(settingsProvider).useExtensionProviders) {
        final sources=enabled.where((e)=>e.id!=source && e.hasMetadataProvider).take(2);
        if(sources.isNotEmpty) {
          final results=await Future.wait(sources.map((e)=>_matchingStream(e.id,track)
              .timeout(const Duration(seconds:4), onTimeout:()=>null)));
          stream=results.whereType<String>().firstOrNull;
        }
      }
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
