import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mornye/l10n/l10n.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/widgets/app_snack_bar.dart';
import 'package:url_launcher/url_launcher.dart';

/// An official player must stay visible, with its playback controls intact.
/// Removing the platform view also stops playback when the app is hidden.
class OfficialVideoPlayer extends StatefulWidget {
  const OfficialVideoPlayer({
    super.key,
    required this.videoId,
    required this.track,
  });
  final String videoId;
  final Track track;

  static Future<void> show(BuildContext context, Track track, String videoId) {
    return Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => OfficialVideoPlayer(videoId: videoId, track: track),
      ),
    );
  }

  @override
  State<OfficialVideoPlayer> createState() => _OfficialVideoPlayerState();
}

class _OfficialVideoPlayerState extends State<OfficialVideoPlayer> {
  bool _visible = true;
  bool _autoplay = true;
  int _attempt = 0;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () => setState(() {
        _visible = false;
        _autoplay = false;
      }),
      onShow: () => setState(() => _visible = true),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      if (await launchUrl(
        Uri.https('www.youtube.com', '/watch', {'v': widget.videoId}),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {
      // The device might have no handler for HTTPS links.
    }
    if (mounted) {
      showAppSnackBar(
        context,
        content: Text(context.l10n.extensionBrowserOpenFailed),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('YouTube'),
        actions: [
          IconButton(
            tooltip: context.l10n.dialogRetry,
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => setState(() {
              _attempt++;
              _autoplay = true;
            }),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final height = math.max(
              200.0,
              math.min(
                constraints.maxWidth * 9 / 16,
                constraints.maxHeight - 140,
              ),
            );
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_visible && constraints.maxWidth >= 200)
                    SizedBox(
                      height: height,
                      width: double.infinity,
                      child: AndroidView(
                        key: ValueKey(_attempt),
                        viewType: 'froggy/official-video',
                        creationParams: {
                          'id': widget.videoId,
                          'autoplay': _autoplay,
                        },
                        creationParamsCodec: const StandardMessageCodec(),
                        gestureRecognizers: {
                          Factory<OneSequenceGestureRecognizer>(
                            EagerGestureRecognizer.new,
                          ),
                        },
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.track.name,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          widget.track.artistName,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 18),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.open_in_new_rounded),
                          onPressed: _open,
                          label: const Text('YouTube'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
