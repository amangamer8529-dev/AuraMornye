import 'package:mornye/models/extension.dart';
import 'package:mornye/models/track.dart';

/// Rank declared quality, never infer lossless from the provider's name.
int audioQualityRank(String? quality) {
  final value = (quality ?? '').toUpperCase().replaceAll(
    RegExp(r'[^A-Z0-9]+'),
    '_',
  );
  if (value.isEmpty) return 0;
  if (RegExp(
    r'(^|_)(HI_RES_LOSSLESS|HI_RES_FLAC_MAX|HI_RES_MAX|ULTRA_HD)(_|$)',
  ).hasMatch(value)) {
    return 4000;
  }
  if (RegExp(r'(^|_)(HI_RES|HIRES|24_BIT)(_|$)').hasMatch(value)) return 3000;
  if (RegExp(r'(^|_)(LOSSLESS|FLAC|ALAC|WAV|PCM)(_|$)').hasMatch(value)) {
    return 2000;
  }
  final rate = RegExp(
    r'(?:^|_)(64|96|128|160|192|224|256|320)(?:_?KBPS|_|$)',
  ).firstMatch(value);
  if (rate != null) return 1000 + int.parse(rate.group(1)!);
  if (value.contains('HIGH')) return 1200;
  if (value.contains('MEDIUM') || value.contains('NORMAL')) return 1100;
  if (value.contains('LOW') ||
      value.contains('MP3') ||
      value.contains('AAC') ||
      value.contains('OPUS')) {
    return 1000;
  }
  return 0;
}

int downloadQualityRank(QualityOption option) {
  final byId = audioQualityRank(option.id);
  final byLabel = audioQualityRank(option.label);
  return byId > byLabel ? byId : byLabel;
}

List<QualityOption> rankedDownloadQualities(Extension provider) {
  final options = provider.qualityOptions.toList();
  // Preserve the declared order for equally ranked (or unknown) qualities.
  return options.asMap().entries.toList().sortedByRank();
}

extension on List<MapEntry<int, QualityOption>> {
  List<QualityOption> sortedByRank() {
    sort((a, b) {
      final rank = downloadQualityRank(
        b.value,
      ).compareTo(downloadQualityRank(a.value));
      return rank != 0 ? rank : a.key.compareTo(b.key);
    });
    return map((entry) => entry.value).toList();
  }
}

/// Select the highest advertised download quality among enabled providers.
/// An explicitly offline provider is considered only if all are offline.
({String service, String? quality}) bestDownloadChoice(
  ExtensionState state, {
  required String preferred,
  String? recommended,
}) {
  final providers = state.downloadProviders();
  if (providers.isEmpty) return (service: '', quality: null);
  final reachable = providers
      .where((p) => state.healthStatuses[p.id]?.status != 'offline')
      .toList();
  final choices = reachable.isEmpty ? providers : reachable;
  final preferredId = resolveEffectiveDownloadService(
    preferred,
    state,
    recommendedService: recommended,
  );
  Extension? best;
  QualityOption? bestQuality;
  var bestRank = -1;
  for (final provider in choices) {
    final option = rankedDownloadQualities(provider).firstOrNull;
    final rank = option == null ? 0 : downloadQualityRank(option);
    if (rank > bestRank || (rank == bestRank && provider.id == preferredId)) {
      best = provider;
      bestQuality = option;
      bestRank = rank;
    }
  }
  return (service: best!.id, quality: bestQuality?.id);
}

String _normalized(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

final _artistSeparator = RegExp(
  r'\s*(?:,|;|·|\s&\s|\sfeat\.?\s|\sft\.?\s|\sfeaturing\s)\s*',
  caseSensitive: false,
);

String primaryPerformer(String value) =>
    value.split(_artistSeparator).first.trim();

bool _sameCredits(String a, String b) {
  if (a == b) return a.isNotEmpty;
  final left = a.split(_artistSeparator).where((s) => s.isNotEmpty).toList();
  final right = b.split(_artistSeparator).where((s) => s.isNotEmpty).toList();
  if (left.isEmpty || right.isEmpty || left.first != right.first) return false;
  if (left.length == 1 || right.length == 1) return true;
  return left.length == right.length &&
      left.toSet().containsAll(right) &&
      right.toSet().containsAll(left);
}

String _recordingTitle(String value) => _normalized(value)
    .replaceFirst(
      RegExp(r'\s+[\[(](?:ft|feat|featuring)\.?\s+[^\])]+[\])]$'),
      '',
    )
    .trim();

/// Keep the version (such as remix, acoustic or live) in the comparison.
/// Additional artist credits often appear in a separate field on another service.
bool sameRecording(Track wanted, Track candidate) {
  if (candidate.id.isEmpty || candidate.isCollection) return false;
  final a = wanted.isrc?.trim().toUpperCase() ?? '';
  final b = candidate.isrc?.trim().toUpperCase() ?? '';
  if (a.isNotEmpty && b.isNotEmpty) return a == b;
  final artist = _normalized(wanted.artistName);
  final other = _normalized(candidate.artistName);
  return _recordingTitle(wanted.name).isNotEmpty &&
      artist.isNotEmpty &&
      _recordingTitle(wanted.name) == _recordingTitle(candidate.name) &&
      _sameCredits(artist, other) &&
      wanted.duration > 0 &&
      candidate.duration > 0 &&
      (wanted.duration - candidate.duration).abs() <= (artist == other ? 4 : 2);
}
