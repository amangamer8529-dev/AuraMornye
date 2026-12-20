import 'package:flutter_test/flutter_test.dart';
import 'package:mornye/models/extension.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/services/provider_quality.dart';

Extension provider(
  String id,
  List<QualityOption> quality, {
  bool enabled = true,
}) => Extension(
  id: id,
  name: id,
  displayName: id,
  version: '1',
  description: '',
  enabled: enabled,
  status: 'loaded',
  hasDownloadProvider: true,
  qualityOptions: quality,
);

const mp3 = QualityOption(id: 'MP3_320', label: '320 kbps MP3');
const lossless = QualityOption(id: 'LOSSLESS', label: 'FLAC');
const hiRes = QualityOption(id: 'HI_RES_LOSSLESS', label: 'Hi-Res FLAC');

void main() {
  test('hi-res outranks lossless and lossy, unknown is last', () {
    expect(
      audioQualityRank('HI_RES_LOSSLESS'),
      greaterThan(audioQualityRank('LOSSLESS')),
    );
    expect(audioQualityRank('FLAC'), greaterThan(audioQualityRank('MP3_320')));
    expect(
      audioQualityRank('MP3_320'),
      greaterThan(audioQualityRank('MP3_128')),
    );
    expect(audioQualityRank(null), 0);
  });

  test(
    'downloads choose the highest advertised enabled provider and option',
    () {
      final result = bestDownloadChoice(
        ExtensionState(
          extensions: [
            provider('mp3', [mp3]),
            provider('flac', [lossless, hiRes]),
            provider('disabled', [hiRes], enabled: false),
          ],
        ),
        preferred: 'mp3',
      );
      expect(result.service, 'flac');
      expect(result.quality, 'HI_RES_LOSSLESS');
    },
  );

  test('download picker orders qualities from highest to lowest', () {
    expect(rankedDownloadQualities(provider('all', [mp3, hiRes, lossless])), [
      hiRes,
      lossless,
      mp3,
    ]);
  });

  test('same title and artist must have compatible durations or ISRC', () {
    const wanted = Track(
      id: '1',
      name: 'Song',
      artistName: 'Artist',
      albumName: 'Album',
      duration: 180,
    );
    expect(
      sameRecording(wanted, wanted.copyWith(id: '2', duration: 182)),
      isTrue,
    );
    expect(
      sameRecording(wanted, wanted.copyWith(artistName: 'Other')),
      isFalse,
    );
    expect(sameRecording(wanted, wanted.copyWith(duration: 80)), isFalse);
    expect(
      sameRecording(wanted.copyWith(isrc: 'ABC'), wanted.copyWith(isrc: 'XYZ')),
      isFalse,
    );
    expect(
      sameRecording(wanted.copyWith(isrc: 'ABC'), wanted.copyWith(isrc: 'abc')),
      isTrue,
    );
  });
}
