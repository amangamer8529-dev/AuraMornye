import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:mornye/models/track.dart';
import 'package:mornye/services/instant_stream_service.dart';
import 'package:mornye/widgets/app_snack_bar.dart';
import 'package:mornye/l10n/l10n.dart';
import 'package:mornye/providers/local_library_provider.dart';
import 'package:mornye/providers/music_player_provider.dart';
import 'package:mornye/providers/settings_provider.dart';
import 'package:mornye/controllers/clickable_metadata.dart';
import 'package:mornye/controllers/local_playback.dart';
import 'package:mornye/widgets/audio_quality_badges.dart';
import 'package:mornye/widgets/track_card.dart';
import 'package:mornye/widgets/in_library_badge.dart';
import 'package:mornye/widgets/preview_button.dart';
import 'package:mornye/widgets/track_collection_quick_actions.dart';

/// A song in an album or playlist. A tap plays it and a long press opens
/// options. Only an explicit download action may save a new file.
class TrackListTile extends ConsumerWidget {
  final Track track;
  final ProviderListenable<bool> history;
  final void Function({bool forceQualityPicker}) onDownload;
  final Widget leading;
  final bool clickableArtist;
  final bool showQualityBadges;
  final bool isSelectionMode;
  final bool isSelected;
  final VoidCallback? onToggleSelection;

  /// A long press, which selects the row; called in selection mode too.
  final VoidCallback? onEnterSelectionMode;

  /// [leading] is cover art. See [TrackCard.leadingArtwork].
  final bool leadingArtwork;

  /// See [TrackCard.leadingWidth].
  final double? leadingWidth;

  /// The album or playlist holding [track] at [queueIndex]; a local tap plays
  /// on through it. See [playLocalIfAvailable].
  final List<Track>? queue;
  final int queueIndex;

  /// The artist of the album listing [track]. See [albumRowOmitsArtist].
  final String? albumArtist;

  const TrackListTile({
    super.key,
    required this.track,
    required this.history,
    required this.onDownload,
    required this.leading,
    this.clickableArtist = false,
    this.showQualityBadges = true,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.onToggleSelection,
    this.onEnterSelectionMode,
    this.leadingArtwork = false,
    this.leadingWidth,
    this.queue,
    this.queueIndex = 0,
    this.albumArtist,
  }) : assert(!isSelectionMode || onToggleSelection != null);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final isInHistory = ref.watch(history);
    final playback = ref.watch(
      catalogTrackPlaybackUiProvider(catalogTrackKey(track)),
    );

    final showLocalLibraryIndicator = ref.watch(
      settingsProvider.select(
        (s) => s.localLibraryEnabled && s.localLibraryShowDuplicates,
      ),
    );
    final isInLocalLibrary = showLocalLibraryIndicator
        ? ref.watch(
            localLibraryProvider.select(
              (state) => state.existsInLibrary(
                isrc: track.isrc,
                trackName: track.name,
                artistName: track.artistName,
              ),
            ),
          )
        : false;
    final hasLocalPlaybackCandidate = isInHistory || isInLocalLibrary;
    final badges = [
      ...buildQualityBadges(
        audioQuality: showQualityBadges ? track.audioQuality : null,
        audioModes: showQualityBadges ? track.audioModes : null,
        colorScheme: colorScheme,
        explicit: track.isExplicit,
      ),
      if (hasLocalPlaybackCandidate) const InLibraryBadge(),
    ];
    final omitArtist = albumRowOmitsArtist(
      context,
      track.artistName,
      albumArtist,
    );

    return TrackCard(
      style: collectionTrackCardStyle(context),
      isSelectionMode: isSelectionMode,
      isSelected: isSelected,
      isCurrent: playback.isCurrent,
      isPlaying: playback.isPlaying,
      leadingArtwork: leadingArtwork,
      leadingWidth: leadingWidth,
      leading: leading,
      title: track.name,
      titleBadges: omitArtist ? badges : const [],
      subtitle: omitArtist
          ? null
          : TrackMetadataBadgesLine(
              primary: clickableArtist && !isSelectionMode
                  ? ClickableArtistName(
                      artistName: track.artistName,
                      artistId: track.artistId,
                      coverUrl: track.coverUrl,
                      extensionId: track.source,
                    )
                  : Text(
                      track.artistName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
              badges: badges,
            ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PreviewButton(track: track),
          TrackCollectionQuickActions(
            track: track,
            hasLocalPlaybackCandidate: hasLocalPlaybackCandidate,
          ),
        ],
      ),
      onTap: isSelectionMode
          ? onToggleSelection
          : () => activate(
              context,
              ref,
              track,
              isInHistory: isInHistory,
              onDownload: onDownload,
              queue: queue,
              queueIndex: queueIndex,
            ),
      onLongPress:
          onEnterSelectionMode ??
          (isSelectionMode
              ? null
              : () => TrackCollectionQuickActions.showTrackOptionsSheet(
                  context,
                  ref,
                  track,
                  held: true,
                  hasLocalPlaybackCandidate: hasLocalPlaybackCandidate,
                )),
    );
  }

  /// One activation path for song rows and the desktop table.
  static Future<void> activate(
    BuildContext context,
    WidgetRef ref,
    Track track, {
    required bool isInHistory,
    required void Function({bool forceQualityPicker}) onDownload,
    List<Track>? queue,
    int queueIndex = 0,
  }) async {
    if (await playLocalIfAvailable(
      context,
      ref,
      track,
      queue: queue,
      queueIndex: queueIndex,
    )) {
      return;
    }
    if (!context.mounted) return;
    if (await InstantStreamService.streamTrack(context, ref, track)) return;
    if (!context.mounted) return;
    showAppSnackBar(context, content: Text(context.l10n.streamUnavailable));
  }
}

/// Explicit, Dolby Atmos and In Library badges of a [TrackListTile], for the
/// title cell of the desktop song table. Quality has its own column there.
class TrackListTileBadges extends ConsumerWidget {
  const TrackListTileBadges({
    super.key,
    required this.track,
    required this.isInHistory,
  });

  final Track track;
  final bool isInHistory;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final showLocalLibraryIndicator = ref.watch(
      settingsProvider.select(
        (s) => s.localLibraryEnabled && s.localLibraryShowDuplicates,
      ),
    );
    final isInLocalLibrary =
        showLocalLibraryIndicator &&
        ref.watch(
          localLibraryProvider.select(
            (state) => state.existsInLibrary(
              isrc: track.isrc,
              trackName: track.name,
              artistName: track.artistName,
            ),
          ),
        );
    final badges = [
      ...buildQualityBadges(
        audioQuality: null,
        audioModes: track.audioModes,
        colorScheme: colorScheme,
        explicit: track.isExplicit,
      ),
      if (isInLocalLibrary || isInHistory) const InLibraryBadge(),
    ];
    if (badges.isEmpty) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (index, badge) in badges.indexed) ...[
          if (index > 0) const SizedBox(width: 4),
          badge,
        ],
      ],
    );
  }
}
