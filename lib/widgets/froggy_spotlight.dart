import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mornye/controllers/local_playback.dart';
import 'package:mornye/l10n/l10n.dart';
import 'package:mornye/models/home_layout.dart';
import 'package:mornye/models/settings.dart';
import 'package:mornye/models/track.dart';
import 'package:mornye/providers/download_queue_provider.dart';
import 'package:mornye/providers/explore_provider.dart';
import 'package:mornye/providers/home_recommendations_provider.dart';
import 'package:mornye/providers/settings_provider.dart';
import 'package:mornye/services/instant_stream_service.dart';
import 'package:mornye/services/recording_links.dart';
import 'package:mornye/widgets/app_snack_bar.dart';
import 'package:mornye/widgets/player_artwork.dart';
import 'package:mornye/widgets/track_detail_actions.dart';

/// Home filters music in place and opens the same downloads and podcast
/// pages as the Library.
class FroggyHomeMenu extends StatelessWidget {
  const FroggyHomeMenu({super.key,required this.songsOnly,required this.onModeChanged,
      required this.onDownloads, required this.onPodcasts});
  final bool songsOnly;
  final ValueChanged<bool> onModeChanged;
  final VoidCallback onDownloads;
  final VoidCallback onPodcasts;

  @override
  Widget build(BuildContext context){
    final l10n=context.l10n;
    final colors=Theme.of(context).colorScheme;
    Widget chip(String text, bool active, VoidCallback action,{IconData? icon}){
      final ink=active?colors.onPrimary:colors.onSurface;
      return Padding(
        padding:const EdgeInsetsDirectional.only(end:8),
        child:Semantics(
          selected:active,button:true,
          child:Material(
            color:active?colors.primary:colors.onSurface.withValues(alpha:.10),
            borderRadius:BorderRadius.circular(28),
            clipBehavior:Clip.antiAlias,
            child:InkWell(
              onTap:action,
              child:Container(
                constraints:const BoxConstraints(minHeight:48,minWidth:56),
                alignment:Alignment.center,
                padding:const EdgeInsets.symmetric(horizontal:16,vertical:8),
                child:Row(mainAxisSize:MainAxisSize.min,children:[
                  if(icon!=null)...[Icon(icon,size:17,color:ink),const SizedBox(width:6)],
                  Text(text,style:TextStyle(color:ink,fontWeight:FontWeight.w600,fontSize:14)),
                ]),
              ),
            ),
          ),
        ),
      );
    }
    return SingleChildScrollView(
      scrollDirection:Axis.horizontal,
      padding:const EdgeInsets.fromLTRB(16,4,8,14),
      child:Row(children:[
        chip(l10n.libraryFilterAll,!songsOnly,()=>onModeChanged(false)),
        chip(l10n.searchSongs,songsOnly,()=>onModeChanged(true)),
        chip(l10n.libraryDownloads,false,onDownloads,icon:Icons.arrow_circle_down_outlined),
        chip(l10n.libraryPodcasts,false,onPodcasts,icon:Icons.headphones_rounded),
      ]),
    );
  }
}

/// Home reuses the person's enabled song feed and recommendation order.
/// Empty libraries get a small set of immediately playable picks.
class FroggySpotlight extends ConsumerWidget {
  const FroggySpotlight({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(
      settingsProvider.select(
        (s) =>
            s.homeFeedProvider != AppSettings.homeFeedProviderOff &&
            s.homeLayout.shows(HomeSection.recommended),
      ),
    );
    if (!enabled) return const SizedBox.shrink();
    final feed = ref.watch(exploreProvider);
    final recommendations =
        ref.watch(homeRecommendationsProvider).value ?? const <Track>[];
    final songs = <Track>[];
    final seen = <String>{};
    void add(Track song) {
      if (song.isCollection ||
          song.source == 'local' ||
          song.explicit == true ||
          song.name.trim().isEmpty ||
          song.artistName.trim().isEmpty ||
          song.coverUrl == null ||
          songs.length >= 5) {
        return;
      }
      final key = [song.name, song.artistName].join('\n').toLowerCase();
      if (seen.add(key)) songs.add(song);
    }

    recommendations.take(3).forEach(add);
    for (final section in feed.sections) {
      for (final item in section.items) {
        if (item.type != 'track' || item.providerId == 'local') continue;
        add(
          Track(
            id: item.id,
            name: item.name,
            artistName: item.artists,
            albumName: item.albumName ?? '',
            duration: item.durationMs ~/ 1000,
            coverUrl: item.coverUrl,
            source: item.providerId ?? feed.providerId,
            explicit: item.explicit,
            streamUrl: item.streamUrl,
            previewUrl: item.previewUrl,
          ),
        );
        if (songs.length == 5) break;
      }
      if (songs.length == 5) break;
    }
    final personal = songs.isNotEmpty;
    for (final pick in RecordingLinks.picks) {
      if (songs.length >= 4) break;
      add(pick.song);
    }
    if (songs.isEmpty) return const SizedBox.shrink();
    return FroggyFeatureCard(
      songs: songs,
      heading: personal
          ? context.l10n.homeRecommendedForYou
          : context.l10n.froggyPicks,
      onPlay: (track) async {
        if (await playLocalIfAvailable(context, ref, track) || !context.mounted) {
          return;
        }
        if (!await InstantStreamService.streamTrack(context, ref, track) &&
            context.mounted) {
          showAppSnackBar(
            context,
            content: Text(context.l10n.streamUnavailable),
          );
        }
      },
      onDownload: (track, picker) {
        if (ref
            .read(downloadQueueLookupProvider)
            .byTrackId
            .containsKey(track.id)) {
          return;
        }
        downloadSingleTrack(
          context,
          ref,
          track,
          useSavedQuality: true,
          forceQualityPicker: picker,
        );
      },
    );
  }
}

class FroggyFeatureCard extends StatefulWidget {
  const FroggyFeatureCard({
    super.key,
    required this.songs,
    required this.heading,
    required this.onPlay,
    required this.onDownload,
    this.artwork,
  });
  final List<Track> songs;
  final String heading;
  final ValueChanged<Track> onPlay;
  final void Function(Track, bool) onDownload;
  final Widget Function(Track)? artwork;

  @override
  State<FroggyFeatureCard> createState() => _FroggyFeatureCardState();
}

class _FroggyFeatureCardState extends State<FroggyFeatureCard> {
  int _index = 0;
  @override
  void didUpdateWidget(covariant FroggyFeatureCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.songs.isEmpty || widget.songs.isEmpty) {
      _index = 0;
      return;
    }
    final previous = oldWidget.songs[_index].id;
    _index = math.max(0, widget.songs.indexWhere((s) => s.id == previous));
  }

  void _move(int delta) =>
      setState(() => _index = (_index + delta) % widget.songs.length);

  @override
  Widget build(BuildContext context) {
    if (widget.songs.isEmpty) return const SizedBox.shrink();
    final song = widget.songs[_index];
    final colors = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 250);
    final accent = const [
      Color(0xff782b41),
      Color(0xff76411d),
      Color(0xff2f416e),
      Color(0xff275556),
      Color(0xff533374),
    ][_index % 5];
    final tint = Color.lerp(accent, colors.primary, .12)!;
    Widget art(Track item, int size) =>
        widget.artwork?.call(item) ??
        PlayerArtwork(
          artUri: item.coverUrl,
          colorScheme: colors,
          cacheWidth: size,
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Column(
        crossAxisAlignment:CrossAxisAlignment.stretch,
        children:[
          LayoutBuilder(builder:(context,c){
            final single=c.maxWidth<274 || MediaQuery.textScalerOf(context).scale(14)>20;
            final columns=single ? 1 : c.maxWidth>=640 ? 4 : 2;
            final tileWidth=(c.maxWidth-8*(columns-1))/columns;
            return Wrap(spacing:8,runSpacing:8,children:[
              for(final (i,entry) in widget.songs.take(4).indexed)
                SizedBox(
                  key:ValueKey('quick-${entry.id}'),
                  width:tileWidth,
                  child:Material(
                    color:colors.onSurface.withValues(alpha:.11),
                    borderRadius:BorderRadius.circular(8),
                    clipBehavior:Clip.antiAlias,
                    child:InkWell(
                      onTap:(){
                        setState(()=>_index=i);
                        widget.onPlay(entry);
                      },
                      child:Semantics(
                        button:true,label:l10n.a11yOpenTrackByArtist(entry.name,entry.artistName),
                        excludeSemantics:true,
                        child:Row(children:[
                          SizedBox.square(dimension:56,child:art(entry,172)),
                          const SizedBox(width:10),
                          Expanded(child:Text(entry.name,maxLines:2,overflow:TextOverflow.ellipsis,
                            style:TextStyle(fontWeight:FontWeight.w700,fontSize:13.5,
                              height:1.16,color:colors.onSurface))),
                          const SizedBox(width:8),
                        ]),
                      ),
                    ),
                  ),
                ),
            ]);
          }),
          const SizedBox(height:20),
          GestureDetector(
        onHorizontalDragEnd: (details) {
          final v = details.primaryVelocity ?? 0;
          if (v.abs() > 65) {
            _move(
              (v < 0) == (Directionality.of(context) == TextDirection.ltr)
                  ? 1
                  : -1,
            );
          }
        },
        child: AnimatedContainer(
          duration: duration,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [
                tint,
                Color.lerp(tint, const Color(0xff141419), .68)!,
                const Color(0xff15151a),
              ],
            ),
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: Colors.white.withValues(alpha: .1)),
          ),
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
          child: LayoutBuilder(
            builder: (context, c) {
              final compact =
                  c.maxWidth < 286 ||
                  MediaQuery.textScalerOf(context).scale(16) > 21;
              final side = (c.maxWidth * (compact ? 0.30 : 0.395))
                  .clamp(68.0, 165.0)
                  .toDouble();
              final actions = Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: const Color(0xff17171b),
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        11,
                        0,
                        16,
                        0,
                      ),
                      minimumSize: const Size(78, 48),
                      shape: const StadiumBorder(),
                    ),
                    onPressed: () => widget.onPlay(song),
                    icon: const Icon(Icons.play_arrow_rounded, size: 25),
                    label: Text(
                      l10n.tooltipPlay,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    color: Colors.white,
                    tooltip: l10n.dialogDownload,
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: .13),
                      minimumSize: const Size.square(48),
                    ),
                    onPressed: () => widget.onDownload(song, false),
                    onLongPress: () => widget.onDownload(song, true),
                    icon: const Icon(Icons.download_rounded, size: 21),
                  ),
                ],
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.graphic_eq_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          widget.heading.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xfff1e9ed),
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.35,
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      for (int i = 0; i < widget.songs.length; i++)
                        AnimatedContainer(
                          margin: const EdgeInsetsDirectional.only(start: 4),
                          duration: duration,
                          width: i == _index ? 16 : 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: i == _index ? Colors.white : Colors.white38,
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => widget.onPlay(song),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    song.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 27,
                                      height: 1.09,
                                      letterSpacing: -.8,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 7),
                                  Text(
                                    song.artistName,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      height: 1.25,
                                      color: Color(0xffe3dfe4),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (!compact) ...[
                              const SizedBox(height: 15),
                              actions,
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      GestureDetector(
                        onTap: () => widget.onPlay(song),
                        child: Transform.rotate(
                          angle: .048,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(17),
                              boxShadow: const [
                                BoxShadow(
                                  color: Colors.black45,
                                  blurRadius: 24,
                                  offset: Offset(0, 12),
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(17),
                              child: SizedBox.square(
                                dimension: side,
                                child: AnimatedSwitcher(
                                  duration: duration,
                                  child: SizedBox.expand(
                                    key: ValueKey(song.id),
                                    child: art(song, 480),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (compact) ...[const SizedBox(height: 12), actions],
                ],
              );
            },
          ),
        ),
      ),
        ],
      ),
    );
  }
}
