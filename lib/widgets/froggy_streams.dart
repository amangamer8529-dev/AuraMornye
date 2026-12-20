import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:mornye/l10n/l10n.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/providers/music_player_provider.dart';
import 'package:mornye/providers/extension_provider.dart';
import 'package:mornye/services/froggy_catalog.dart';
import 'package:mornye/services/instant_stream_service.dart';
import 'package:mornye/services/playable_media.dart';
import 'package:mornye/widgets/app_snack_bar.dart';
import 'package:mornye/widgets/player_artwork.dart';

/// Shared by the Home shelf and Search. Dispose the previous HTTP request
/// when the query changes. Only catalog metadata is read here.
final froggySongsProvider = FutureProvider.autoDispose
    .family<List<Track>, String>((ref, query) async {
      final client = http.Client();
      ref.onDispose(client.close);
      return FroggyCatalog(client).songs(query);
    });

/// A sliver of full tracks. The queue holds stream URLs, never audio files.
class FroggyStreams extends ConsumerWidget {
  const FroggyStreams({super.key, this.query = '', this.shelf = false});

  final String query;
  final bool shelf;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = froggySongsProvider(query);
    final state = ref.watch(provider);
    final songs = state.value ?? const <Track>[];
    if (songs.isEmpty) {
      if (shelf) return const SliverToBoxAdapter();
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Center(
            child: state.isLoading
                ? const CircularProgressIndicator.adaptive()
                : state.hasError
                ? Column(
                    children: [
                      Text(context.l10n.streamCatalogOffline),
                      TextButton(
                        onPressed: () => ref.invalidate(provider),
                        child: Text(context.l10n.dialogRetry),
                      ),
                    ],
                  )
                : Text(context.l10n.searchNoResults),
          ),
        ),
      );
    }
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
            child: Text(
              query.isEmpty
                  ? context.l10n.streamTrending
                  : context.l10n.streamSongs,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            ),
          ),
        ),
        if (shelf)
          SliverToBoxAdapter(
            child: SizedBox(
              height: 158,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                scrollDirection: Axis.horizontal,
                itemCount: songs.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (_, i) =>
                    _StreamTile(songs: songs, index: i, shelf: true),
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: songs.length,
            itemBuilder: (_, i) => _StreamTile(songs: songs, index: i),
          ),
      ],
    );
  }
}

class _StreamTile extends ConsumerWidget {
  const _StreamTile({
    required this.songs,
    required this.index,
    this.shelf = false,
  });

  final List<Track> songs;
  final int index;
  final bool shelf;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song = songs[index];
    final source = song.streamUrl!;
    final playback = ref.watch(
      mediaItemPlaybackUiProvider((id: source, path: source)),
    );
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = playback.isCurrent;

    Future<void> play() async {
      final selection = InstantStreamService.beginSelection();
      FocusManager.instance.primaryFocus?.unfocus();
      final player = ref.read(musicPlayerControllerProvider);
      try {
        if (active) {
          await player.togglePlayPause(playback.isPlaying);
          return;
        }
        if (player.remote == null && await player.ensureInitialized() == null) {
          throw StateError('Player unavailable');
        }
        if (!context.mounted ||
            !InstantStreamService.isCurrentSelection(selection))
          return;
        final candidates = await InstantStreamService.candidates(
          song,
          ref.read(extensionProvider),
        );
        if (!context.mounted ||
            !InstantStreamService.isCurrentSelection(selection))
          return;
        for (final candidate in candidates) {
          try {
            await player.playAll([
              for (var i = 0; i < songs.length; i++)
                if (i == index)
                  playableFromTrack(
                    candidate.track,
                    candidate.url,
                    mediaId: source,
                  )
                else
                  playableFromTrack(songs[i], songs[i].streamUrl!),
            ], initialIndex: index);
            return;
          } catch (_) {
            if (!context.mounted ||
                !InstantStreamService.isCurrentSelection(selection))
              return;
          }
        }
        throw StateError('No matching stream could start');
      } catch (_) {
        if (!context.mounted) return;
        showAppSnackBar(context, content: Text(context.l10n.streamCannotPlay));
      }
    }

    final art = ClipRRect(
      borderRadius: BorderRadius.circular(shelf ? 14 : 9),
      child: SizedBox.square(
        dimension: shelf ? 108 : 50,
        child: PlayerArtwork(
          artUri: song.coverUrl,
          colorScheme: colors,
          cacheWidth: shelf ? 320 : 144,
          iconSize: shelf ? 38 : 24,
        ),
      ),
    );
    final transport = playback.isLoading
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(
            playback.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
          );
    final title = Text(
      song.name,
      style: theme.textTheme.titleSmall?.copyWith(
        color: active ? colors.primary : colors.onSurface,
        fontWeight: FontWeight.w600,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    final artist = Text(
      song.artistName,
      style: theme.textTheme.bodySmall?.copyWith(
        color: colors.onSurfaceVariant,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    if (!shelf) {
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
        onTap: play,
        leading: art,
        title: title,
        subtitle: artist,
        trailing: transport,
      );
    }
    return SizedBox(
      width: 108,
      child: InkWell(
        onTap: play,
        borderRadius: BorderRadius.circular(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                art,
                PositionedDirectional(
                  bottom: 7,
                  end: 7,
                  child: CircleAvatar(
                    radius: 15,
                    backgroundColor: Colors.black54,
                    foregroundColor: Colors.white,
                    child: transport,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            Flexible(child: title),
            Flexible(child: artist),
          ],
        ),
      ),
    );
  }
}
