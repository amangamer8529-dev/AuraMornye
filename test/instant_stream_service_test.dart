import 'package:flutter_test/flutter_test.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/providers/explore_provider.dart';
import 'package:mornye/services/instant_stream_service.dart';

void main() {
  const full = 'https://audio.example.test/song.flac';
  const preview = 'https://audio.example.test/sample.mp3';

  test('direct streams use HTTP without embedded credentials', () {
    expect(InstantStreamService.playableUrl(full), full);
    for (final invalid in [
      null,
      'https://',
      'file:///data/private',
      'javascript:alert(1)',
      'https://person:password@audio.example.test/song',
    ]) {
      expect(InstantStreamService.playableUrl(invalid), isNull);
    }
  });

  test('provider metadata distinguishes a stream and a preview', () {
    final track = Track.fromBackendMap({
      'id': 'song',
      'name': 'Song',
      'artists': 'Artist',
      'duration_ms': 180000,
      'stream_url': full,
      'preview_url': preview,
    }, source: 'test-provider');
    expect(track.streamUrl, full);
    expect(track.previewUrl, preview);
    expect(Track.fromJson(track.toJson()).streamUrl, full);
    expect(track.copyWith(name: 'Renamed').streamUrl, full);
  });

  test('Home-feed cache preserves provider audio links', () {
    final item = ExploreItem.fromJson({
      'id': 'song',
      'stream_url': full,
      'preview_url': preview,
    });
    expect(ExploreItem.fromJson(item.toJson()).streamUrl, full);
    expect(ExploreItem.fromJson(item.toJson()).previewUrl, preview);
  });
}
