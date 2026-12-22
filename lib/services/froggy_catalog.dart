import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mornye/constants/app_info.dart';
import 'package:mornye/models/track.dart';

/// Public, stream-enabled Audius tracks. Never use the download endpoint,
/// gated tracks, previews, or a URL supplied by a search result for audio.
class FroggyCatalog {
  const FroggyCatalog(this.client);

  final http.Client client;
  static const _host = 'api.audius.co';

  Future<List<Track>> songs(String input) async {
    final query = input.trim();
    final endpoint = Uri.https(
      _host,
      query.isEmpty ? '/v1/tracks/trending' : '/v1/tracks/search',
      {'limit': '24', if (query.isNotEmpty) 'query': query},
    );
    final response = await client
        .get(
          endpoint,
          headers: const {
            'Accept': 'application/json',
            'User-Agent': 'Froggy/${AppInfo.version} (${AppInfo.githubUrl})',
          },
        )
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw http.ClientException('Catalog error ${response.statusCode}');
    }
    final payload = jsonDecode(utf8.decode(response.bodyBytes));
    if (payload is! Map<String, dynamic> || payload['data'] is! List) {
      throw const FormatException('Missing song list');
    }
    final rows = payload['data'] as List<dynamic>;
    final seen = <String>{};
    final result = <Track>[];
    for (final row in rows.whereType<Map<String, dynamic>>()) {
      final song = _song(row);
      if (song != null && seen.add(song.id)) result.add(song);
    }
    return result;
  }

  static Track? _song(Map<String, dynamic> row) {
    final id = row['id'];
    final access = row['access'];
    final keys = row['allowed_api_keys'];
    if (id is! String ||
        !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id) ||
        row['is_streamable'] != true ||
        row['is_stream_gated'] == true ||
        row['stream_conditions'] != null ||
        row['is_unlisted'] == true ||
        row['is_delete'] == true ||
        row['is_scheduled_release'] == true ||
        row['is_explicit'] == true ||
        (keys != null && (keys is! List || keys.isNotEmpty)) ||
        access is! Map<String, dynamic> ||
        access['stream'] != true) {
      return null;
    }
    final title = row['title'];
    final duration = row['duration'];
    final user = row['user'];
    if (title is! String ||
        title.trim().isEmpty ||
        duration is! num ||
        duration <= 0 ||
        user is! Map<String, dynamic>) {
      return null;
    }
    final artist = user['name'] ?? user['handle'];
    if (artist is! String || artist.trim().isEmpty) return null;
    final artwork = row['artwork'];
    final image = artwork is Map<String, dynamic>
        ? artwork['480x480'] ?? artwork['150x150']
        : null;
    final cover = image is String ? Uri.tryParse(image) : null;
    return Track(
      id: 'audius:$id',
      name: title.trim(),
      artistName: artist.trim(),
      albumName: 'Audius',
      source: 'audius',
      duration: duration.round(),
      genre: row['genre']?.toString(),
      isrc: row['isrc']?.toString(),
      coverUrl:
          cover != null &&
              cover.scheme == 'https' &&
              cover.host.isNotEmpty &&
              cover.userInfo.isEmpty
          ? cover.toString()
          : null,
      streamUrl: Uri.https(_host, '/v1/tracks/$id/stream').toString(),
    );
  }
}
