import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mornye/l10n/l10n.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/providers/download_queue_provider.dart';
import 'package:mornye/providers/music_player_provider.dart';
import 'package:mornye/services/recording_links.dart';
import 'package:mornye/widgets/app_snack_bar.dart';
import 'package:mornye/widgets/player_artwork.dart';
import 'package:mornye/widgets/track_detail_actions.dart';
import 'package:url_launcher/url_launcher.dart';

/// Foreground player for a catalog item that has no direct audio URL.
/// The embedded provider owns playback and its controls. The arrow always
/// refers to the original catalog item, never to the embedded player.
class RecordingPlayer extends ConsumerStatefulWidget {
  const RecordingPlayer({super.key, required this.track});
  final Track track;

  @override
  ConsumerState<RecordingPlayer> createState() => _RecordingPlayerState();
}

class _RecordingPlayerState extends ConsumerState<RecordingPlayer> {
  String? _id;
  int _request = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_resolve());
  }

  Future<void> _resolve() async {
    final request = ++_request;
    try {
      final id = await RecordingLinks.resolve(
        widget.track,
      ).timeout(const Duration(seconds: 14), onTimeout: () => null);
      if (!mounted || request != _request) return;
      if (id != null) {
        final controller = ref.read(musicPlayerControllerProvider);
        if (controller.remote == null) await controller.togglePlayPause(true);
      }
      if (!mounted || request != _request) return;
      setState(() {
        _id = id;
        _loading = false;
      });
    } catch (_) {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _openProvider() async {
    final track = widget.track;
    final query = [track.artistName, track.name].join(' ');
    final uri = _id == null
        ? Uri.https('www.youtube.com', '/results', {'search_query': query})
        : Uri.https('www.youtube.com', '/watch', {'v': _id});
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) {
      showAppSnackBar(context, content: Text(context.l10n.streamCannotPlay));
    }
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final busy = ref.watch(
      downloadQueueLookupProvider.select(
        (state) => state.byTrackId.containsKey(track.id),
      ),
    );
    final width = math.min(MediaQuery.sizeOf(context).width, 720.0);
    final height = math.max(208.0, width * 9 / 16);
    final safe = MediaQuery.paddingOf(context);
    final viewport = MediaQuery.sizeOf(context).height - safe.vertical;
    final compact = viewport < height + 100;
    final video = _id;
    return Scaffold(
      backgroundColor: const Color(0xff101012),
      appBar: compact
          ? null
          : AppBar(
              backgroundColor: Colors.transparent,
              foregroundColor: Colors.white,
              centerTitle: true,
              leading: const BackButton(),
              title: const Text('Froggy'),
            ),
      body: SafeArea(
        child: Center(
          child: SizedBox(
            width: width,
            child: SingleChildScrollView(
              physics: const ClampingScrollPhysics(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (compact)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: BackButton(color: Colors.white),
                    ),
                  SizedBox(
                    width: width,
                    height: compact
                        ? (viewport - 48).clamp(200.0, height).toDouble()
                        : height,
                    child: video != null && width >= 200
                        ? AndroidView(
                            key: ValueKey(video),
                            viewType: 'com.amangamer.froggy/recording',
                            creationParams: video,
                            creationParamsCodec: const StandardMessageCodec(),
                            gestureRecognizers: {
                              Factory<OneSequenceGestureRecognizer>(
                                EagerGestureRecognizer.new,
                              ),
                            },
                          )
                        : Center(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(18),
                              child: SizedBox.square(
                                dimension: math.min(190.0, width * .6),
                                child: PlayerArtwork(
                                  artUri: track.coverUrl,
                                  colorScheme: scheme,
                                  cacheWidth: 520,
                                ),
                              ),
                            ),
                          ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 24, 22, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 26,
                            letterSpacing: -.7,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          track.artistName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xffc1c0c6),
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 22),
                        if (_loading)
                          const LinearProgressIndicator()
                        else if (video == null)
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  l10n.streamUnavailable,
                                  style: const TextStyle(color: Colors.white70),
                                ),
                              ),
                              IconButton(
                                onPressed: () {
                                  setState(() => _loading = true);
                                  unawaited(_resolve());
                                },
                                icon: const Icon(
                                  Icons.refresh,
                                  color: Colors.white,
                                ),
                                tooltip: l10n.dialogRetry,
                              ),
                            ],
                          ),
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 12,
                          runSpacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            FilledButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => downloadSingleTrack(
                                      context,
                                      ref,
                                      track,
                                      useSavedQuality: true,
                                    ),
                              onLongPress: busy
                                  ? null
                                  : () => downloadSingleTrack(
                                      context,
                                      ref,
                                      track,
                                      forceQualityPicker: true,
                                    ),
                              icon: Icon(
                                busy
                                    ? Icons.schedule_rounded
                                    : Icons.download_rounded,
                              ),
                              label: Text(l10n.dialogDownload),
                            ),
                            if (!_loading)
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: _openProvider,
                                icon: Icon(
                                  video == null
                                      ? Icons.search_rounded
                                      : Icons.open_in_new_rounded,
                                  size: 18,
                                ),
                                label: const Text('YouTube'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
