import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../jellyfin.dart';
import '../media.dart';
import '../theme.dart';
import '../updater.dart';
import '../widgets.dart';
import 'calendar.dart';
import 'watching.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.services,
    required this.now,
    required this.onOpen,
    required this.updater,
    required this.active,
  });

  final Services services;
  final DateTime Function() now;
  final void Function(Media) onOpen;
  final Updater updater;

  /// Whether this tab is the one showing.
  final bool active;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Kind _kind = Kind.all;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        KindBar(value: _kind, onChanged: (k) => setState(() => _kind = k)),
        Expanded(
          child: Synced(
            resources: [
              ...widget.services.calendars,
              ...widget.services.libraries,
              ...widget.services.watching,
            ],
            builder: _content,
          ),
        ),
      ],
    );
  }

  Widget _content(BuildContext context, List<String> errors) {
    final releases = [
      for (final r in widget.services.releases)
        if (_kind.includes(r.media)) r,
    ];
    final owned = widget.services.owned.where(_kind.includes).toList();
    final recent = owned.toList()..sort((a, b) => b.added.compareTo(a.added));
    final missing = recent.where((m) => m.missing).take(20).toList();
    String? badge(Media m) => m.downloaded ? 'Downloaded' : null;
    final services = widget.services;
    bool ofKind(JellyItem i) =>
        _kind == Kind.all || (_kind == Kind.movies) == i.isMovie;
    final jellyfin = services.jellyfin.configured;
    final resume = [if (jellyfin) ...?services.resume.data?.where(ofKind)];
    final nextUp = [if (jellyfin) ...?services.nextUp.data?.where(ofKind)];

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 16,
      ),
      children: [
        UpdateCard(
          widget.updater,
          margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        ),
        Errors(errors),
        if (jellyfin) ...[
          NowPlaying(
            services: services,
            kind: _kind,
            active: widget.active,
            onOpen: widget.onOpen,
          ),
          WatchRail(
            title: 'Continue watching',
            count: resume.length,
            card: (i) => WatchCard(
              services: services,
              item: resume[i],
              onOpen: widget.onOpen,
              progress: resume[i].progress,
            ),
          ),
          WatchRail(
            title: 'Next up',
            count: nextUp.length,
            card: (i) => WatchCard(
              services: services,
              item: nextUp[i],
              onOpen: widget.onOpen,
            ),
          ),
        ],
        SectionHeader(
          'Releases',
          subtitle: 'Next $releaseDays days',
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => CalendarScreen(
                releases: releases,
                now: widget.now(),
                onOpen: widget.onOpen,
              ),
            ),
          ),
        ),
        if (releases.isEmpty && services.calendars.every((c) => c.data != null))
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Nothing in the next 30 days.',
              style: TextStyle(color: muted),
            ),
          )
        else if (releases.isNotEmpty)
          SizedBox(
            height: WideCard.heightFor(context),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: releases.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, i) => WideCard(
                image: releases[i].media.fanart,
                title: releases[i].media.title,
                detail: releases[i].detail,
                chip: dayLabel(releases[i].day, widget.now()),
                chipIcon: releases[i].downloaded
                    ? Icons.done_all
                    : Icons.event_outlined,
                onTap: () => widget.onOpen(releases[i].media),
              ),
            ),
          ),
        if (recent.isNotEmpty) ...[
          const SectionHeader('Recently added', subtitle: 'In your library'),
          PosterRail(
            items: recent.take(20).toList(),
            onOpen: widget.onOpen,
            badge: badge,
          ),
        ],
        if (missing.isNotEmpty) ...[
          const SectionHeader('Missing', subtitle: 'Monitored, not downloaded'),
          PosterRail(items: missing, onOpen: widget.onOpen),
        ],
      ],
    );
  }
}
