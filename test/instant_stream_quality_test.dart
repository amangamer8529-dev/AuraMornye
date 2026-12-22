import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mornye/models/extension.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/services/instant_stream_service.dart';
import 'package:mornye/services/recording_lookup.dart';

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

  test(
    'accepts full streams from metadata providers without custom actions',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'searchTracksWithMetadataProvider');
        return [
          {
            'id': 'full',
            'name': 'Song',
            'artists': 'Artist',
            'duration_ms': 180000,
            'stream_url': 'https://example.test/full',
            'audio_quality': 'FLAC',
          },
          {
            'id': 'preview',
            'name': 'Song',
            'artists': 'Artist',
            'duration_ms': 180000,
            'stream_url': 'https://example.test/preview',
            'is_preview': true,
          },
        ];
      });
      final streams = await InstantStreamService.candidates(
        const Track(
          id: 'wanted',
          name: 'Song',
          artistName: 'Artist',
          albumName: '',
          duration: 180,
        ),
        ExtensionState(
          extensions: [provider('metadata').copyWith(capabilities: {})],
        ),
      );
      expect(streams.map((s) => s.url), ['https://example.test/full']);
    },
  );

  const track = Track(
    id: 'recording',
    name: 'Quiet Lake',
    artistName: 'First Artist, Second Artist',
    albumName: 'Album',
    duration: 180,
    source: 'spotify-web',
  );
  final installed = ExtensionState(
    extensions: [
      provider(RecordingLookup.youtube).copyWith(
        capabilities: {},
        searchBehavior: const SearchBehavior(enabled: true),
      ),
    ],
  );
  test(
    'enabled YouTube Music result goes straight to its official ID',
    () async {
      final original = track.copyWith(
        id: 'Abc_1234-56',
        source: RecordingLookup.youtube,
      );
      expect(await RecordingLookup.video(original, installed), original.id);
      expect(
        await RecordingLookup.video(original, const ExtensionState()),
        isNull,
      );
      expect(
        await RecordingLookup.video(
          original,
          ExtensionState(
            extensions: [
              provider(RecordingLookup.youtube).copyWith(enabled: false),
            ],
          ),
        ),
        isNull,
      );
    },
  );

  test(
    'artist and duration select the exact recording across catalogs',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        final args = Map<String, dynamic>.from(
          call.arguments as Map<Object?, Object?>,
        );
        expect(args['extension_id'], RecordingLookup.youtube);
        expect(args['query'], 'Quiet Lake First Artist');
        expect(jsonDecode(args['options'] as String), {'filter': 'tracks'});
        return [
          for (final (id, name, artist, duration) in [
            ('wrongTitle1', 'Quiet Lake (Remix)', 'First Artist', 180),
            ('wrongArtist', 'Quiet Lake', 'Other Artist', 180),
            ('shortTrack1', 'Quiet Lake', 'First Artist', 30),
            (
              'trackGood01',
              'Quiet Lake (feat. Second Artist)',
              'First Artist',
              181,
            ),
          ])
            {
              'id': id,
              'name': name,
              'artists': artist,
              'duration_ms': duration * 1000,
            },
        ];
      });
      expect(await RecordingLookup.video(track, installed), 'trackGood01');
      expect(calls, ['customSearchWithExtension']);
    },
  );

  test(
    'recording-specific platform links use only validated YouTube IDs',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getTrackPlatformLinks') {
          return jsonEncode({
            'platforms': {
              'youtubeMusic': 'https://music.youtube.com/watch?v=official_01',
            },
          });
        }
        return <Map<String, dynamic>>[];
      });
      expect(
        await RecordingLookup.video(
          track.copyWith(isrc: 'ZZAAA2600001'),
          installed,
        ),
        'official_01',
      );
      for (final link in [
        'https://youtube.com.example.org/watch?v=official_01',
        'https://www.youtube.com/watch?v=bad',
        'https://user@www.youtube.com/watch?v=official_01',
        'http://www.youtube.com/watch?v=official_01',
      ]) {
        expect(RecordingLookup.videoIdFromLink(link), isNull);
      }
    },
  );

  test('matches multi-artist Search credits without playing a remix', () async {
    const onMyWay = Track(
      id: 'metadata',
      name: 'On My Way',
      artistName: 'Alan Walker, Sabrina Carpenter, Farruko',
      albumName: 'On My Way',
      duration: 193,
      source: 'spotify-web',
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'customSearchWithExtension');
      return [
        for (final (id, title, credits, seconds) in [
          ('remixID0001', 'On My Way (Remix)', 'Alan Walker', 193),
          ('coverID0001', 'On My Way', 'Different Artist', 193),
          ('wrongID0001', 'On My Way', 'Alan Walker, Guest & Farruko', 193),
          ('shortID0001', 'On My Way', 'Alan Walker', 30),
          (
            'trackID0001',
            'On My Way',
            'Alan Walker, Sabrina Carpenter & Farruko',
            193,
          ),
        ])
          {
            'id': id,
            'name': title,
            'artists': credits,
            'duration_ms': seconds * 1000,
          },
      ];
    });
    expect(await RecordingLookup.video(onMyWay, installed), 'trackID0001');
  });

  test('only sends playback requests to enabled music apps', () async {
    const apps = MethodChannel('froggy/music-apps');
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(apps, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(apps, null));
    expect(
      await RecordingLookup.requestInMusicApp(
        track,
        ExtensionState(
          extensions: [
            provider('amazon').copyWith(enabled: false),
            provider('other'),
          ],
        ),
      ),
      isFalse,
    );
    expect(calls, isEmpty);
    final appsEnabled = ExtensionState(
      extensions: [provider(RecordingLookup.youtube), provider('amazon')],
    );
    expect(await RecordingLookup.requestInMusicApp(track, appsEnabled), isTrue);
    expect(calls.single.method, 'requestPlayback');
    expect(calls.single.arguments, {
      'providers': ['amazon', RecordingLookup.youtube],
      'title': track.name,
      'artist': track.artistName,
    });
    messenger.setMockMethodCallHandler(apps, (call) async => false);
    expect(
      await RecordingLookup.requestInMusicApp(track, appsEnabled),
      isFalse,
    );
  });

  test('asks for best Amazon audio only when playback is supported', () async {
    final inputs = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'invokeExtensionAction');
      final args = call.arguments as Map;
      expect(args['action'], 'resolveStream');
      inputs.add(jsonDecode(args['arguments_json'] as String));
      return jsonEncode({
        'stream_url': 'https://example.test/full',
        'audio_quality': 'ULTRA_HD',
      });
    });
    final song = track.copyWith(source: 'amazon');
    final metadataOnly = provider('amazon').copyWith(capabilities: {});
    expect(
      await InstantStreamService.candidates(
        song,
        ExtensionState(extensions: [metadataOnly]),
      ),
      isEmpty,
    );
    expect(inputs, isEmpty);
    final sources = await InstantStreamService.candidates(
      song,
      ExtensionState(extensions: [provider('amazon')]),
    );
    expect(sources.single.url, 'https://example.test/full');
    expect(inputs.single, [
      {'id': track.id, 'quality': 'best'},
    ]);
  });

  test('a disabled provider and a preview never become full streams', () async {
    final song = Track.fromBackendMap({
      'id': 'item',
      'name': 'Quiet Lake',
      'artists': 'First Artist',
      'streamUrl': 'https://example.test/preview',
      'isPreview': true,
    });
    expect(song.streamUrl, isNull);
    expect(
      await InstantStreamService.candidates(
        song,
        ExtensionState(
          extensions: [provider('disabled').copyWith(enabled: false)],
        ),
      ),
      isEmpty,
    );
    expect(
      Track.fromBackendMap({
        'stream_url': 'https://example.test/clip',
        'preview_url': 'https://example.test/clip',
      }).streamUrl,
      isNull,
    );
  });

  test(
    'custom search can provide an authorized stream without actions',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return [
          {
            'id': 'stream',
            'name': 'Quiet Lake',
            'artists': 'First Artist',
            'duration_ms': 180000,
            'streamUrl': 'https://example.test/song',
          },
        ];
      });
      final results = await InstantStreamService.candidates(
        track,
        ExtensionState(
          extensions: [
            provider('custom').copyWith(
              hasMetadataProvider: false,
              capabilities: {},
              searchBehavior: const SearchBehavior(enabled: true),
            ),
          ],
        ),
      );
      expect(results.single.url, 'https://example.test/song');
      expect(calls, ['customSearchWithExtension']);
    },
  );
}
