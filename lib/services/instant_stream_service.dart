import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:mornye/models/track.dart';
import 'package:mornye/providers/music_player_provider.dart';
import 'package:mornye/services/platform_bridge.dart';
import 'package:mornye/services/playable_media.dart';
import 'package:mornye/utils/logger.dart';
import 'package:mornye/widgets/app_snack_bar.dart';

final _log = AppLogger('InstantStream');

/// Resolves an instant playable HTTP/HTTPS stream URL for any searched or
/// trending track so Froggy can play songs immediately on tap like Spotify,
/// without requiring a full download first.
class InstantStreamService {
  static const _timeout = Duration(seconds: 7);

  static Future<bool> streamTrack(
    BuildContext context,
    WidgetRef ref,
    Track track,
  ) async {
    if (context.mounted) {
      showAppSnackBar(
        context,
        content: Text('Playing ${track.name}...'),
        duration: const Duration(seconds: 2),
      );
    }

    final streamUrl = await resolveStreamUrl(track);
    if (streamUrl == null || streamUrl.isEmpty) {
      return false;
    }

    try {
      final media = playableFromTrack(track, streamUrl);
      await ref.read(musicPlayerProvider.notifier).playSingle(media);
      return true;
    } catch (e) {
      _log.w('Failed to start instant stream for ${track.name}: $e');
      return false;
    }
  }

  static Future<String?> resolveStreamUrl(Track track) async {
    final query = '${track.name} ${track.artistName}'.trim();
    if (query.isEmpty) return null;

    // 1. Try full-length high-bitrate stream via public JioSaavn endpoints.
    final saavnUrl = await _searchSaavnStream(query, track.name);
    if (saavnUrl != null) return saavnUrl;

    // 2. Try track's own extension preview URL (including deferred preview).
    final extPreview = await _resolveExtensionPreview(track.previewUrl);
    if (extPreview != null) return extPreview;

    // 3. Fallback to iTunes Search API instant M4A stream.
    final itunesUrl = await _searchItunesStream(query);
    if (itunesUrl != null) return itunesUrl;

    return null;
  }

  static Future<String?> _searchSaavnStream(
    String query,
    String trackTitle,
  ) async {
    final endpoints = <Uri>[
      Uri.https('saavn.dev', '/api/search/songs', {
        'query': query,
        'limit': '5',
      }),
      Uri.https('jiosaavn-api-privatecvc2.vercel.app', '/search/songs', {
        'query': query,
        'limit': '5',
      }),
    ];

    final normalizedTitle = trackTitle.toLowerCase().trim();
    for (final uri in endpoints) {
      try {
        final res = await http.get(uri, headers: {
          'Accept': 'application/json',
        }).timeout(_timeout);
        if (res.statusCode != 200) continue;

        final decoded = jsonDecode(res.body);
        if (decoded is! Map) continue;
        final data = decoded['data'];
        final results = data is Map ? data['results'] : null;
        if (results is! List || results.isEmpty) continue;

        Map? best;
        for (final item in results) {
          if (item is! Map) continue;
          final name = (item['name'] ?? '').toString().toLowerCase().trim();
          if (name == normalizedTitle || name.contains(normalizedTitle)) {
            best = item;
            break;
          }
        }
        best ??= results.first is Map ? results.first as Map : null;
        if (best == null) continue;

        final urls = best['downloadUrl'];
        if (urls is List && urls.isNotEmpty) {
          // Pick highest quality URL (last entry is typically 320kbps).
          for (var i = urls.length - 1; i >= 0; i--) {
            final entry = urls[i];
            if (entry is Map) {
              final link = (entry['url'] ?? entry['link'] ?? '')
                  .toString()
                  .trim();
              if (link.startsWith('https://') || link.startsWith('http://')) {
                return link;
              }
            }
          }
        }
      } catch (e) {
        _log.d('Saavn mirror failed ($uri): $e');
      }
    }
    return null;
  }

  static Future<String?> _resolveExtensionPreview(String? previewUrl) async {
    final raw = previewUrl?.trim() ?? '';
    if (raw.isEmpty) return null;
    if (raw.startsWith('https://') || raw.startsWith('http://')) {
      return raw;
    }
    final uri = Uri.tryParse(raw);
    if (uri != null &&
        uri.scheme == 'mornye-preview' &&
        uri.pathSegments.length == 2) {
      try {
        final result = await PlatformBridge.invokeExtensionAction(
          uri.pathSegments[0],
          'resolvePreview',
          input: {'id': uri.pathSegments[1]},
        );
        final resolved = result['preview_url']?.toString().trim() ?? '';
        if (resolved.startsWith('https://') || resolved.startsWith('http://')) {
          return resolved;
        }
      } catch (e) {
        _log.d('Deferred preview lookup failed: $e');
      }
    }
    return null;
  }

  static Future<String?> _searchItunesStream(String query) async {
    try {
      final uri = Uri.https('itunes.apple.com', '/search', {
        'term': query,
        'media': 'music',
        'entity': 'song',
        'limit': '5',
      });
      final res = await http.get(uri).timeout(_timeout);
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map) return null;
      final results = decoded['results'];
      if (results is! List || results.isEmpty) return null;
      for (final item in results) {
        if (item is Map) {
          final preview = (item['previewUrl'] ?? '').toString().trim();
          if (preview.startsWith('https://') || preview.startsWith('http://')) {
            return preview;
          }
        }
      }
    } catch (e) {
      _log.d('iTunes fallback failed: $e');
    }
    return null;
  }
}
