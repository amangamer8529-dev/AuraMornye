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
    final quickCount = songs.length > 6 ? 6 : songs.length;
    final columns = MediaQuery.sizeOf(context).width >= 720 ? 3 : 2;
    Widget heading(String label) => SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
        child: Text(
          label,
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
        ),
      ),
    );
    return SliverMainAxisGroup(
      slivers: [
        if (shelf) ...[
          heading(context.l10n.streamTrending),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisExtent: 72,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
              ),
              delegate: SliverChildBuilderDelegate(
                (_, i) => _StreamTile(
                  key: ValueKey(songs[i].id),
                  songs: songs,
                  index: i,
                  compact: true,
                ),
                childCount: quickCount,
              ),
            ),
          ),
          if (songs.length > quickCount) ...[
            heading(context.l10n.streamSongs),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 180,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  scrollDirection: Axis.horizontal,
                  itemCount: songs.length - quickCount,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (_, i) => _StreamTile(
                    key: ValueKey(songs[i + quickCount].id),
                    songs: songs,
                    index: i + quickCount,
                    shelf: true,
                  ),
                ),
              ),
            ),
          ],
        ] else ...[
          heading(
            query.isEmpty
                ? context.l10n.streamTrending
                : context.l10n.streamSongs,
          ),
          SliverList.builder(
            itemCount: songs.length,
            itemBuilder: (_, i) =>
                _StreamTile(key: ValueKey(songs[i].id), songs: songs, index: i),
          ),
        ],
      ],
    );
  }
}

class _StreamTile extends ConsumerStatefulWidget {
  const _StreamTile({
    super.key,
    required this.songs,
    required this.index,
    this.shelf = false,
    this.compact = false,
  });

  final List<Track> songs;
  final int index;
  final bool shelf;
  final bool compact;

  @override
  ConsumerState<_StreamTile> createState() => _StreamTileState();
}

class _StreamTileState extends ConsumerState<_StreamTile> {
  bool _resolving = false;
  List<Track> get songs => widget.songs;
  int get index => widget.index;
  bool get shelf => widget.shelf;
  bool get compact => widget.compact;

  @override
  Widget build(BuildContext context) {
    final song = songs[index];
    final source = song.streamUrl!;
    final playback = ref.watch(
      mediaItemPlaybackUiProvider((id: source, path: source)),
    );
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final active = playback.isCurrent;

    Future<void> play() async {
      if (_resolving) return;
      final selectedSongs = songs;
      final selectedIndex = index;
      final selection = InstantStreamService.beginSelection();
      FocusManager.instance.primaryFocus?.unfocus();
      final player = ref.read(musicPlayerControllerProvider);
      setState(() => _resolving = true);
      try {
        if (active) {
          await player.togglePlayPause(playback.isPlaying);
          return;
        }
        if (player.remote == null && await player.ensureInitialized() == null) {
          throw StateError('Player unavailable');
        }
        if (!context.mounted ||
            !InstantStreamService.isCurrentSelection(selection)) {
          return;
        }
        final candidates = await InstantStreamService.candidates(
          song,
          ref.read(extensionProvider),
        );
        if (!context.mounted ||
            !InstantStreamService.isCurrentSelection(selection)) {
          return;
        }
        for (final candidate in candidates) {
          try {
            await player.playAll([
              for (var i = 0; i < selectedSongs.length; i++)
                if (i == selectedIndex)
                  playableFromTrack(
                    candidate.track,
                    candidate.url,
                    mediaId: source,
                  )
                else
                  playableFromTrack(
                    selectedSongs[i],
                    selectedSongs[i].streamUrl!,
                  ),
            ], initialIndex: selectedIndex);
            return;
          } catch (_) {
            if (!context.mounted ||
                !InstantStreamService.isCurrentSelection(selection)) {
              return;
            }
          }
        }
        throw StateError('No matching stream could start');
      } catch (_) {
        if (!context.mounted) return;
        showAppSnackBar(context, content: Text(context.l10n.streamCannotPlay));
      } finally {
        if (mounted) setState(() => _resolving = false);
      }
    }

    final art = ClipRRect(
      borderRadius: BorderRadius.circular(shelf ? 14 : 9),
      child: SizedBox.square(
        dimension: shelf
            ? 128
            : compact
            ? 48
            : 50,
        child: PlayerArtwork(
          artUri: song.coverUrl,
          colorScheme: colors,
          cacheWidth: shelf ? 320 : 144,
          iconSize: shelf ? 38 : 24,
        ),
      ),
    );
    final transport = (_resolving || playback.isLoading)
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
    if (compact) {
      return Material(
        color: active ? colors.primaryContainer : colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(13),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: play,
          child: Padding(
            padding: const EdgeInsets.all(7),
            child: Row(
              children: [
                art,
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Flexible(child: title),
                      Flexible(child: artist),
                    ],
                  ),
                ),
                const SizedBox(width: 2),
                SizedBox(width: 24, child: transport),
              ],
            ),
          ),
        ),
      );
    }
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
      width: 128,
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
