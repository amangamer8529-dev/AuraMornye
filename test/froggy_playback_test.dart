import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mornye/l10n/app_localizations.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/services/froggy_catalog.dart';
import 'package:mornye/services/recording_links.dart';
import 'package:mornye/widgets/froggy_spotlight.dart';

void main() {
  final faded = RecordingLinks.picks.first.song;
  const withoutId = Track(
    id: 'extension:1',
    name: 'Faded',
    artistName: 'Alan Walker',
    albumName: 'Different World',
    duration: 212,
  );
  test(
    'same title, different artist or alternate recording must not select the first hit',
    () {
      expect(RecordingLinks.embeddedId(withoutId), 'pIWaVJPl0-c');
      for (final alternate in [
        withoutId.copyWith(artistName: 'Chess'),
        withoutId.copyWith(name: 'Faded (Restrung)'),
        withoutId.copyWith(name: 'Faded - Slowed Remix'),
        withoutId.copyWith(duration: 100),
        withoutId.copyWith(isrc: 'USXYZ1234567'),
        withoutId.copyWith(itemType: 'album'),
      ]) {
        expect(RecordingLinks.embeddedId(alternate), isNull);
        expect(FroggyCatalog.sameRecording(alternate, faded), isFalse);
      }
    },
  );

  test(
    'only supported YouTube addresses and complete player IDs can be embedded',
    () {
      for (final ref in [
        'https://youtu.be/60ItHLz5WEA',
        'https://music.youtube.com/watch?v=60ItHLz5WEA',
        'https://www.youtube.com/embed/60ItHLz5WEA',
      ]) {
        expect(RecordingLinks.youtubeId(ref), '60ItHLz5WEA');
      }
      for (final ref in [
        'https://youtube.com.example/watch?v=60ItHLz5WEA',
        'https://user@youtube.com/watch?v=60ItHLz5WEA',
        'file:///etc',
        'https://youtube.com/watch?v=short',
        'https://youtu.be/60ItHLz5WEA/x',
      ]) {
        expect(RecordingLinks.youtubeId(ref), isNull);
      }
    },
  );

  test(
    'uses recording links for catalog songs outside the starting picks',
    () async {
      const other = Track(
        id: 'spotify:track:0123456789abcdefghijXY',
        name: 'Another',
        artistName: 'The Band',
        albumName: 'Album',
        duration: 200,
      );
      final calls = <String>[];
      final result = await RecordingLinks.resolve(
        other,
        lookup: ({String isrc = '', String spotifyId = ''}) async {
          calls.add(spotifyId);
          return {
            'youtubeMusic': 'https://music.youtube.com/watch?v=ABCDEFGHIJK',
            'youtube': 'https://youtube.com/watch?v=12345678901',
          };
        },
      );
      expect(calls, ['0123456789abcdefghijXY']);
      expect(result, 'ABCDEFGHIJK');
    },
  );

  test(
    'metadata search deduplicates tracks and never plays a preview or saves a file',
    () async {
      final row = {
        'id': 97,
        'artist': {'name': 'The Band'},
        'album': {
          'title': 'Record',
          'cover_big': 'https://example.org/cover.jpg',
        },
        'title': 'Example',
        'duration': 233,
        'preview': 'https://example.org/sample.mp3',
      };
      final client = MockClient((request) async {
        expect(request.method, 'GET');
        expect(request.url.host, 'api.deezer.com');
        if (request.url.path == '/search') {
          expect(request.url.queryParameters['q'], 'Example & Band');
          return http.Response(
            jsonEncode({
              'data': [
                row,
                row,
                {'id': null},
              ],
            }),
            200,
          );
        }
        expect(request.url.path, '/track/97');
        return http.Response(
          jsonEncode({...row, 'isrc': 'GB-XYZ-12-34567'}),
          200,
        );
      });
      final catalog = FroggyCatalog(client);
      final songs = await catalog.songs(' Example & Band ');
      expect(songs.single.streamUrl, isNull);
      expect(songs.single.previewUrl, isNull);
      expect(await catalog.lookupIsrc(songs.single), 'GBXYZ1234567');
      expect(
        await catalog.lookupIsrc(
          songs.single.copyWith(artistName: 'Another artist'),
        ),
        isNull,
      );
      client.close();
    },
  );

  test(
    'search result taps never present the old separate catalog or queue a song',
    () {
      final home = File('lib/screens/home_tab.dart').readAsStringSync();
      expect(home, isNot(contains('FroggyStreams')));
      expect(home, isNot(contains('_streamSearch')));
      final worker = File(
        'android/app/src/main/kotlin/com/zarz/mornye/DownloadService.kt',
      ).readAsStringSync();
      expect(worker, isNot(contains('showNativeVerificationRequired')));
      expect(worker, isNot(contains('nativeWorkerVerificationPaused')));
      final player = File(
        'lib/services/instant_stream_service.dart',
      ).readAsStringSync();
      expect(player, isNot(contains('addToQueue')));
      expect(player, isNot(contains('downloadSingleTrack')));
    },
  );

  for (final width in [320.0, 392.0, 600.0]) {
    testWidgets(
      'Home at $width separates playback, swipes and explicit downloads',
      (tester) async {
        tester.view.physicalSize = Size(width, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final played = <String>[], saved = <String>[];
        final songs = RecordingLinks.picks.map((e) => e.song).toList();
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark(),
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              backgroundColor: Colors.black,
              body: SingleChildScrollView(
                child: MediaQuery(
                  data: MediaQueryData(
                    size: Size(width, 850),
                    textScaler: TextScaler.linear(width == 320 ? 1.4 : 1),
                  ),
                  child: FroggyFeatureCard(
                      songs: songs,
                      heading: 'Froggy picks',
                      onPlay: (item) => played.add(item.name),
                      onDownload: (item, picker) => saved.add(item.name),
                      artwork: (_) => const ColoredBox(color: Colors.blue),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Play'));
        expect(played, ['Faded']);
        expect(saved, isEmpty);
        await tester.tap(find.byTooltip('Download'));
        expect(saved, ['Faded']);
        expect(played, ['Faded']);
        await tester.fling(find.text('Faded'), const Offset(-200, 0), 1400);
        await tester.pumpAndSettle();
        expect(find.text('Kesariya'), findsOneWidget);
        expect(played, ['Faded']);
        expect(saved, ['Faded']);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
