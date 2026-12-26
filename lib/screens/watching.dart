import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../diagnostics.dart';
import '../jellyfin.dart';
import '../media.dart';
import '../widgets.dart';

Future<void> openInJellyfin(
  BuildContext context,
  Services services,
  String itemId,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final String base;
  try {
    // Home and Tailscale addresses differ; use the one that works right now.
    base = await services.jellyfin.address();
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('$e')));
    return;
  }
  if (!context.mounted) return;
  await openLink(context, Uri.parse('$base/web/#/details?id=$itemId'));
}

/// A wide card for something on Jellyfin. It opens the title's page when
/// Sonarr or Radarr know it, and Jellyfin itself when they do not.
class WatchCard extends StatelessWidget {
  const WatchCard({
    super.key,
    required this.services,
    required this.item,
    required this.onOpen,
    this.chip,
    this.chipIcon = Icons.play_arrow_rounded,
    this.progress,
  });

  final Services services;
  final JellyItem item;
  final void Function(Media) onOpen;
  final String? chip;
  final IconData chipIcon;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final media = services.mediaFor(item);
    return WideCard(
      // Sonarr's and Radarr's artwork also loads away from home.
      image:
          media?.fanart ??
          '${services.jellyfin.base}/Items/${item.id}/Images/Primary'
              '?fillWidth=480&quality=90',
      title: item.title,
      detail: item.detail,
      chip: chip,
      chipIcon: chipIcon,
      progress: progress,
      onTap: () => media != null
          ? onOpen(media)
          : openInJellyfin(context, services, item.id),
    );
  }
}

/// A titled row of [WatchCard]s.
class WatchRail extends StatelessWidget {
  const WatchRail({
    super.key,
    required this.title,
    required this.count,
    required this.card,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final int count;
  final Widget Function(int) card;

  @override
  Widget build(BuildContext context) {
    if (count == 0) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(title, subtitle: subtitle),
        SizedBox(
          height: WideCard.heightFor(context),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: count,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (_, i) => card(i),
          ),
        ),
      ],
    );
  }
}

/// What is playing on the server, checked while this is on screen.
class NowPlaying extends StatefulWidget {
  const NowPlaying({
    super.key,
    required this.services,
    required this.kind,
    required this.active,
    required this.onOpen,
  });

  final Services services;
  final Kind kind;
  final bool active;
  final void Function(Media) onOpen;

  @override
  State<NowPlaying> createState() => _NowPlayingState();
}

class _NowPlayingState extends State<NowPlaying> with Polling {
  List<Playing> _playing = const [];
  DateTime? _checked;
  bool _failed = false;

  @override
  Duration get every => const Duration(seconds: 10);

  @override
  bool get shown => widget.active;

  @override
  void didUpdateWidget(NowPlaying old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) pollNow();
  }

  @override
  Future<void> poll() async {
    try {
      final playing = await widget.services.nowPlaying();
      if (!mounted) return;
      final keys = {for (final p in playing) p.key};
      final stopped = _playing.any((p) => !keys.contains(p.key));
      setState(() {
        _playing = playing;
        _checked = widget.services.now();
        _failed = false;
      });
      // Progress has changed once something stops.
      if (stopped) {
        widget.services.history.expire();
        for (final resource in widget.services.watching) {
          resource.load(force: true);
        }
      }
    } catch (e) {
      diagnose('now playing', e);
      // What was there stays, marked as old: nothing is known to have stopped.
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final p in _playing)
        if (widget.kind == Kind.all ||
            (widget.kind == Kind.movies) == p.item.isMovie)
          p,
    ];
    return WatchRail(
      title: 'Now playing',
      subtitle: _failed && _checked != null
          ? 'Not updating. Last checked '
                '${TimeOfDay.fromDateTime(_checked!).format(context)}.'
          : null,
      count: shown.length,
      card: (i) => WatchCard(
        services: widget.services,
        item: shown[i].item,
        onOpen: widget.onOpen,
        chip: shown[i].who,
        chipIcon: shown[i].paused
            ? Icons.pause_rounded
            : Icons.play_arrow_rounded,
        progress: shown[i].progress,
      ),
    );
  }
}
