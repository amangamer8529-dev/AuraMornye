import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:mornye/models/track.dart';

/// Public song metadata. Never turn a catalog preview into a full song.
class FroggyCatalog {
  const FroggyCatalog(this.client);
  final http.Client client;

  static String normalized(String s) =>
      s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  static String? isrc(String? code) {
    final value = (code ?? '').replaceAll('-', '').trim().toUpperCase();
    return RegExp(r'^[A-Z]{2}[A-Z0-9]{3}[0-9]{7}$').hasMatch(value)
        ? value
        : null;
  }

  static bool sameRecording(Track wanted, Track found) {
    if (wanted.isCollection || found.isCollection) return false;
    final a = isrc(wanted.isrc), b = isrc(found.isrc);
    if (a != null && b != null) return a == b;
    if (wanted.name.trim().isEmpty ||
        wanted.artistName.trim().isEmpty ||
        normalized(wanted.name) != normalized(found.name) ||
        normalized(wanted.artistName) != normalized(found.artistName)) {
      return false;
    }
    return wanted.duration <= 0 ||
        found.duration <= 0 ||
        (wanted.duration - found.duration).abs() <= 4;
  }

  Future<Map<String, dynamic>> _get(
    String path, [
    Map<String, String>? query,
  ]) async {
    final response = await client
        .get(Uri.https('api.deezer.com', path, query))
        .timeout(const Duration(seconds: 5));
    if (response.statusCode != 200) {
      throw http.ClientException('Catalog unavailable');
    }
    final json = jsonDecode(utf8.decode(response.bodyBytes));
    if (json is! Map<String, dynamic> || json['error'] != null) {
      throw const FormatException('Unexpected catalog result');
    }
    return json;
  }

  static Track? _track(Map<String, dynamic> data) {
    final artist = data['artist'], album = data['album'];
    final id = data['id']?.toString() ?? '';
    final title = data['title'];
    final duration = data['duration'];
    if (!RegExp(r'^\d+$').hasMatch(id) ||
        artist is! Map ||
        album is! Map ||
        title is! String ||
        title.trim().isEmpty ||
        duration is! num ||
        duration <= 0) {
      return null;
    }
    final name = artist['name']?.toString().trim() ?? '';
    if (name.isEmpty) return null;
    final image = Uri.tryParse(
      (album['cover_big'] ?? album['cover_medium'] ?? '').toString(),
    );
    return Track(
      id: 'deezer:$id',
      deezerId: id,
      source: 'deezer',
      name: title.trim(),
      artistName: name,
      albumName: album['title']?.toString() ?? '',
      coverUrl:
          image != null &&
              image.scheme == 'https' &&
              image.host.isNotEmpty &&
              image.userInfo.isEmpty
          ? image.toString()
          : null,
      duration: duration.round(),
      isrc: isrc(data['isrc']?.toString()),
      explicit: data['explicit_lyrics'] == true,
    );
  }

  Future<List<Track>> songs(String query) async {
    if (query.trim().length < 2) return const [];
    final json = await _get('/search', {'q': query.trim(), 'limit': '25'});
    final data = json['data'];
    if (data is! List) return const [];
    final seen = <String>{};
    return [
      for (final row in data.whereType<Map<String, dynamic>>())
        if (_track(row) case final song?)
          if (seen.add(song.id)) song,
    ];
  }

  /// No title-only matches. Keep the artist and edition intact.
  Future<String?> lookupIsrc(Track track) async {
    final known = isrc(track.isrc);
    if (known != null) return known;
    String? id =
        track.deezerId ??
        (track.id.startsWith('deezer:') ? track.id.substring(7) : null);
    if (id == null && track.source?.toLowerCase() == 'deezer') id = track.id;
    if (id == null || !RegExp(r'^\d+$').hasMatch(id)) {
      final artist = track.artistName, title = track.name;
      final matches = await songs('artist:"$artist" track:"$title"');
      id = matches
          .where((found) => sameRecording(track, found))
          .firstOrNull
          ?.deezerId;
    }
    if (id == null) return null;
    final found = _track(await _get('/track/$id'));
    if (found == null || found.deezerId != id || !sameRecording(track, found)) {
      return null;
    }
    return found.isrc;
  }

  /// Public metadata links, never a media download. Some artists have
  /// multiple videos for a title, so check the edition before accepting one.
  Future<Iterable<String>> videoLinks(Track track) async {
    if (track.isCollection || track.artistName.trim().isEmpty ||
        track.name.trim().isEmpty) return const [];
    final uri=Uri.https('www.theaudiodb.com','/api/v1/json/123/searchtrack.php',{
      's': track.artistName.trim(),
      't': track.name.trim(),
    });
    final response=await client.get(uri).timeout(const Duration(seconds:4));
    if(response.statusCode!=200) return const [];
    final json=jsonDecode(utf8.decode(response.bodyBytes));
    if(json is! Map || json['track'] is! List) return const [];
    final links=<String>[];
    for(final row in (json['track'] as List).whereType<Map<String,dynamic>>()){
      final link=row['strMusicVid'];
      if(link is! String || link.isEmpty) continue;
      final ms=int.tryParse(row['intDuration']?.toString() ?? '') ?? 0;
      final candidate=Track(
        id:row['idTrack']?.toString()??'',
        name:row['strTrack']?.toString()??'',
        artistName:row['strArtist']?.toString()??'',
        albumName:row['strAlbum']?.toString()??'',
        duration:(ms/1000).round(),
        isrc:isrc(row['strISRC']?.toString()),
      );
      if(sameRecording(track,candidate)) links.add(link);
    }
    return links;
  }

  static Future<List<Track>> search(String query) async {
    final client = http.Client();
    try {
      return await FroggyCatalog(client).songs(query);
    } finally {
      client.close();
    }
  }
}
