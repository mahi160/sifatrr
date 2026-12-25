import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data.dart';
import '../jellyfin.dart';
import '../media.dart';
import '../widgets.dart';

void openInJellyfin(Services services, String itemId) => launchUrl(
  Uri.parse('${services.jellyfin.base}/web/#/details?id=$itemId'),
  mode: LaunchMode.externalApplication,
);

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
      onTap: () =>
          media != null ? onOpen(media) : openInJellyfin(services, item.id),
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
          height: 184,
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

class _NowPlayingState extends State<NowPlaying> {
  static const _every = Duration(seconds: 10);

  List<Playing> _playing = const [];
  Timer? _timer;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(_every, (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      final visible =
          widget.active &&
          (state == null || state == AppLifecycleState.resumed) &&
          (ModalRoute.of(context)?.isCurrent ?? true);
      if (visible) _load();
    });
  }

  @override
  void didUpdateWidget(NowPlaying old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      final playing = await widget.services.nowPlaying();
      if (!mounted) return;
      final ids = {for (final p in playing) p.item.id};
      final stopped = _playing.any((p) => !ids.contains(p.item.id));
      setState(() => _playing = playing);
      // Progress has changed once something stops.
      if (stopped) {
        for (final resource in widget.services.watching) {
          resource.load(force: true);
        }
      }
    } catch (_) {
      // The other Jellyfin lists report that it is unreachable.
      if (mounted) setState(() => _playing = const []);
    } finally {
      _loading = false;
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
