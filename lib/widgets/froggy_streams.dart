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
    final featured = shelf && MediaQuery.sizeOf(context).width < 720;
    final offset = featured ? 1 : 0;
    final quickCount = (songs.length - offset).clamp(0, 6);
    final carouselStart = offset + quickCount;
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
          if (featured)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 4),
                child: _StreamTile(
                  key: ValueKey(songs.first.id),
                  songs: songs,
                  index: 0,
                  featured: true,
                ),
              ),
            ),
          if (quickCount > 0) ...[
            heading(context.l10n.homeQuickPlay),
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
                    key: ValueKey(songs[i + offset].id),
                    songs: songs,
                    index: i + offset,
                    compact: true,
                  ),
                  childCount: quickCount,
                ),
              ),
            ),
          ],
          if (songs.length > carouselStart) ...[
            heading(context.l10n.streamTrending),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 180,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  scrollDirection: Axis.horizontal,
                  itemCount: songs.length - carouselStart,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (_, i) => _StreamTile(
                    key: ValueKey(songs[i + carouselStart].id),
                    songs: songs,
                    index: i + carouselStart,
                    shelf: true,
                  ),
                ),
              ),
            ),
          ],
        ] else ...[
          heading(
            query.isEmpty
                ? context.l10n.homeQuickPlay
                : context.l10n.searchSongs,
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
    this.featured = false,
  });

  final List<Track> songs;
  final int index;
  final bool shelf;
  final bool compact;
  final bool featured;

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
            if (!player.streamStartFailed) return;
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
    if (widget.featured) {
      final tint = Color.alphaBlend(
        colors.primary.withValues(alpha: 0.27),
        colors.surfaceContainerHigh,
      );
      return Material(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: play,
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: AlignmentDirectional.topStart,
                end: AlignmentDirectional.bottomEnd,
                colors: [tint, colors.surfaceContainerHigh],
              ),
            ),
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        song.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          height: 1.12,
                        ),
                      ),
                      const SizedBox(height: 6),
                      artist,
                      const SizedBox(height: 18),
                      Semantics(
                        button: true,
                        label: playback.isPlaying
                            ? context.l10n.actionPause
                            : context.l10n.tooltipPlay,
                        child: CircleAvatar(
                          radius: 22,
                          backgroundColor: colors.primary,
                          foregroundColor: colors.onPrimary,
                          child: transport,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 4,
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: PlayerArtwork(
                        artUri: song.coverUrl,
                        colorScheme: colors,
                        cacheWidth: 420,
                        iconSize: 44,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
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
                if (_resolving || active) SizedBox(width: 24, child: transport),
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
