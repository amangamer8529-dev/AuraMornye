import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mornye/services/froggy_catalog.dart';
import 'package:mornye/services/playable_media.dart';
import 'package:mornye/utils/album_track_metadata.dart';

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

  test('selects full public streams and never requests audio on search', () async {
    final requests = <Uri>[];
    final client = MockClient((request) async {
      requests.add(request.url);
      return http.Response(jsonEncode({
        'data': [
          track,
          track,
          {...track, 'id': 'pay', 'is_stream_gated': true},
          {...track, 'id': 'deny', 'access': {'stream': false}},
          {...track, 'id': 'keys', 'allowed_api_keys': ['client']},
          {...track, 'id': 'private', 'is_unlisted': true},
          {...track, 'id': 'deleted', 'is_delete': true},
          {...track, 'id': 'off', 'is_streamable': false},
          {...track, 'id': 'preview', 'stream_conditions': {'tip': 1}},
          {...track, 'id': '../wrong'},
          {...track, 'id': 'noDuration', 'duration': 0},
          null,
        ],
      }), 200);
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
  });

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
