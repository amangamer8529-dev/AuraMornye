import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mornye/models/extension.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/services/instant_stream_service.dart';

Extension provider(String id) => Extension(
  id: id,
  name: id,
  displayName: id,
  version: '1',
  description: '',
  enabled: true,
  status: 'loaded',
  hasMetadataProvider: true,
  capabilities: {'streamPlayback': true},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.zarz.mornye/backend');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'picks the best matching playable full stream, then falls back',
    () async {
      final resolved = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = Map<String, dynamic>.from(
          call.arguments as Map<Object?, Object?>,
        );
        final id = args['extension_id'] as String;
        switch (call.method) {
          case 'searchTracksWithMetadataProvider':
            if (id == 'denied') {
              throw PlatformException(code: 'verification_required');
            }
            return [
              {
                'id': id,
                'name': 'Song',
                'artists': id == 'wrong' ? 'Another artist' : 'Artist',
                'duration_ms': 180000,
              },
            ];
          case 'invokeExtensionAction':
            resolved.add(id);
            expect(args['action'], 'resolveStream');
            return jsonEncode({
              'stream_url': 'https://example.test/$id',
              'audio_quality': id == 'best' ? 'HI_RES_LOSSLESS' : 'MP3_320',
              'is_preview': id == 'preview',
            });
          default:
            fail('Unexpected provider call: ${call.method}');
        }
      });
      const original = Track(
        id: 'original',
        name: 'Song',
        artistName: 'Artist',
        albumName: 'Album',
        duration: 180,
        streamUrl: 'https://example.test/original',
        audioQuality: 'LOSSLESS',
      );
      final streams = await InstantStreamService.candidates(
        original,
        ExtensionState(
          extensions: [
            for (final id in ['low', 'best', 'denied', 'wrong', 'preview'])
              provider(id),
          ],
        ),
      );
      expect(streams.map((stream) => stream.url), [
        'https://example.test/best',
        'https://example.test/original',
        'https://example.test/low',
      ]);
      expect(resolved, isNot(contains('wrong')));
      expect(resolved, isNot(contains('denied')));
    },
  );
}
