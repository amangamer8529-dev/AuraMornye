import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mornye/l10n/app_localizations.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/models/settings.dart';
import 'package:mornye/providers/track_provider.dart';

import 'support/search_results_fixture.dart';
import 'package:mornye/providers/music_player_provider.dart';
import 'package:mornye/providers/extension_provider.dart';
import 'package:mornye/services/music_player_service.dart'
    show MusicPlayerHandler;
import 'package:mornye/widgets/froggy_streams.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mornye/services/froggy_catalog.dart';
import 'package:mornye/services/playable_media.dart';
import 'package:mornye/utils/album_track_metadata.dart';

class _PlayableSearch extends SearchFixtureResults {
  @override
  Future<void> customSearch(
    String extensionId,
    String query, {
    Map<String, dynamic>? options,
    String? selectedFilter,
    bool allowVerificationRetry = false,
  }) async {
    state = TrackState(
      hasSearchText: true,
      searchExtensionId: extensionId,
      selectedSearchFilter: selectedFilter,
      tracks: [
        Track.fromBackendMap({
          'id': 'song',
          'name': 'Quiet Lake',
          'artists': 'First Artist',
          'duration_ms': 180000,
          'stream_url': 'https://example.test/recording',
          'preview_url': 'https://example.test/clip',
        }, source: extensionId),
      ],
    );
  }
}

class _NoExtensions extends ExtensionNotifier {
  @override
  ExtensionState build() => const ExtensionState(isInitialized: true);
}

class _Handler extends Fake implements MusicPlayerHandler {}

class _Player extends Fake implements MusicPlayerController {
  List<PlayableMedia> queue = [];
  int? index;

  @override
  Null get remote => null;

  @override
  bool get streamStartFailed => false;

  @override
  Future<MusicPlayerHandler?> ensureInitialized() async => _Handler();

  @override
  Future<void> playSingle(PlayableMedia item) => playAll([item]);

  @override
  Future<void> playAll(
    List<PlayableMedia> items, {
    int initialIndex = 0,
    Duration? initialPosition,
  }) async {
    queue = items;
    index = initialIndex;
  }
}

void main() {
  const track = <String, dynamic>{
    'id': 'abc42',
    'title': 'Summer Night',
    'user': {'name': 'Test artist'},
    'duration': 173,
    'access': {'stream': true, 'download': false},
    'is_streamable': true,
    'artwork': {'480x480': 'https://example.org/cover.jpg'},
  };

  test(
    'selects full public streams and never requests audio on search',
    () async {
      final requests = <Uri>[];
      final client = MockClient((request) async {
        requests.add(request.url);
        return http.Response(
          jsonEncode({
            'data': [
              track,
              track,
              {...track, 'id': 'pay', 'is_stream_gated': true},
              {
                ...track,
                'id': 'deny',
                'access': {'stream': false},
              },
              {
                ...track,
                'id': 'keys',
                'allowed_api_keys': ['client'],
              },
              {...track, 'id': 'private', 'is_unlisted': true},
              {...track, 'id': 'deleted', 'is_delete': true},
              {...track, 'id': 'off', 'is_streamable': false},
              {
                ...track,
                'id': 'preview',
                'stream_conditions': {'tip': 1},
              },
              {...track, 'id': '../wrong'},
              {...track, 'id': 'noDuration', 'duration': 0},
              null,
            ],
          }),
          200,
        );
      });
      addTearDown(client.close);
      final songs = await FroggyCatalog(client).songs('  Song & artist  ');
      expect(requests.single.host, 'api.audius.co');
      expect(requests.single.path, '/v1/tracks/search');
      expect(requests.single.queryParameters['query'], 'Song & artist');
      final song = songs.single;
      expect(song.artistName, 'Test artist');
      expect(song.duration, 173);
      expect(song.previewUrl, isNull);
      expect(song.streamUrl, 'https://api.audius.co/v1/tracks/abc42/stream');
      final media = playableFromTrack(song, song.streamUrl!);
      expect(media.isNetwork, isTrue);
      expect(media.kind.isSong, isTrue);
      expect(media.duration, const Duration(seconds: 173));
      expect(media.source, song.streamUrl);
    },
  );

  test('the empty search loads a public feed and reports outages', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/v1/tracks/trending');
      expect(request.url.queryParameters.containsKey('query'), isFalse);
      return http.Response('', 503);
    });
    addTearDown(client.close);
    await expectLater(
      FroggyCatalog(client).songs(''),
      throwsA(isA<http.ClientException>()),
    );
  });

  test('album songs keep their stream separate from the preview', () {
    final song = albumTrackFromMetadata({
      'provider_id': 'sample',
      'stream_url': 'https://example.org/full.mp3',
      'preview_url': 'https://example.org/preview.mp3',
    }, albumId: 'record');
    expect(song.streamUrl, 'https://example.org/full.mp3');
    expect(song.previewUrl, 'https://example.org/preview.mp3');
    expect(song.source, 'sample');
  });

  for (final mornye in [true, false]) {
    testWidgets(
      'phone search plays an extension result directly, style=$mornye',
      (tester) async {
        final player = _Player();
        await pumpSearchFixture(
          tester,
          size: const Size(390, 844),
          mornye: mornye,
          results: _PlayableSearch(),
          settings: const AppSettings(
            searchProvider: 'example',
            hasSearchedBefore: true,
            localLibraryEnabled: false,
          ),
          overrides: [musicPlayerControllerProvider.overrideWithValue(player)],
        );
        expect(find.text('Stream'), findsNothing);
        expect(find.text('Extensions'), findsNothing);
        expect(find.byIcon(Icons.play_circle_fill_rounded), findsOneWidget);
        expect(player.queue, isEmpty);
        await tester.tap(find.text('Quiet Lake'));
        await tester.pumpAndSettle();
        expect(player.queue.single.source, 'https://example.test/recording');
        expect(player.queue.single.isNetwork, isTrue);
        expect(find.text('Download'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final shelf in [false, true]) {
    testWidgets('tap plays the selected stream in the queue, shelf=$shelf', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final player = _Player();
      final songs = [
        for (final i in [1, 2])
          Track(
            id: 'audius:$i',
            name: 'Song $i',
            albumName: 'Audius',
            artistName: 'Artist',
            duration: 180,
            streamUrl: 'https://api.audius.co/v1/tracks/$i/stream',
          ),
      ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            musicPlayerControllerProvider.overrideWithValue(player),
            extensionProvider.overrideWith(_NoExtensions.new),
            currentMediaItemProvider.overrideWithBuild(
              (ref, notifier) => Stream.value(null),
            ),
            froggySongsProvider('').overrideWith((ref) async => songs),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: CustomScrollView(slivers: [FroggyStreams(shelf: shelf)]),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(player.queue, isEmpty);
      expect(find.byIcon(Icons.download_rounded), findsNothing);
      await tester.tap(find.text('Song 2'));
      await tester.pumpAndSettle();
      expect(player.index, 1);
      expect(player.queue.map((s) => s.source), songs.map((s) => s.streamUrl));
      expect(player.queue.every((s) => s.isNetwork), isTrue);
    });
  }

  test('all translated interface messages use the Froggy name', () {
    final dictionaries = Directory('lib/l10n/arb').listSync().whereType<File>();
    for (final file in dictionaries.where((f) => f.path.endsWith('.arb'))) {
      final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(data['appName'], 'Froggy', reason: file.path);
      for (final entry in data.entries) {
        if (entry.value is! String || entry.key.startsWith('@')) continue;
        expect(
          entry.value,
          isNot(matches(RegExp('mornye|moryne', caseSensitive: false))),
          reason: '${file.path} ${entry.key}',
        );
      }
    }
  });
}
