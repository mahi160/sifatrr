import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../jellyfin.dart';
import '../media.dart';
import '../theme.dart';
import '../updater.dart';
import '../widgets.dart';
import 'activity.dart';
import 'calendar.dart';
import 'history.dart';
import 'waiting.dart';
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
              ...widget.services.queues,
              ...widget.services.healths,
            ],
            builder: _content,
            // Kept on the phone, so shown though no server answers.
            local: [
              _update(),
              WaitingSection(
                services: widget.services,
                kind: _kind,
                onOpen: widget.onOpen,
              ),
            ],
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
    final recent = widget.services.newest.where(_kind.includes).toList();
    final missing = recent.where((m) => m.missing).take(20).toList();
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
        _update(),
        Errors(errors),
        ToolRow([
          _activity(),
          if (jellyfin)
            ToolTile(
              icon: Icons.history,
              title: 'History',
              subtitle: 'What you watched',
              onTap: () => push(
                context,
                (_) => HistoryScreen(services: services, onOpen: widget.onOpen),
              ),
            ),
        ]),
        WaitingSection(services: services, kind: _kind, onOpen: widget.onOpen),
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
                services: widget.services,
                kind: _kind,
                now: widget.now,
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
                chipIcon: Icons.event_outlined,
                status: releases[i].downloaded
                    ? (label: 'Downloaded', tone: Tone.good)
                    : null,
                onTap: () => widget.onOpen(releases[i].media),
              ),
            ),
          ),
        if (recent.isNotEmpty) ...[
          const SectionHeader('Recently added', subtitle: 'In your library'),
          PosterRail(items: recent.take(20).toList(), onOpen: widget.onOpen),
        ],
        if (missing.isNotEmpty) ...[
          const SectionHeader('Missing', subtitle: 'Monitored, not downloaded'),
          PosterRail(items: missing, onOpen: widget.onOpen),
        ],
      ],
    );
  }

  Widget _update() => UpdateCard(
    widget.updater,
    margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
  );

  Widget _activity() {
    final services = widget.services;
    final downloading = services.downloads.where((d) => d.active).length;
    final stuck = services.downloads.where((d) => d.stuck).length;
    final queued = services.downloads.length - downloading - stuck;
    final problems = services.problems.length + stuck;
    return ToolTile(
      icon: Icons.downloading,
      title: 'Activity',
      subtitle: [
        if (downloading > 0) '$downloading downloading',
        if (queued > 0) '$queued in queue',
        if (problems > 0) '$problems ${problems == 1 ? 'problem' : 'problems'}',
        if (downloading == 0 && queued == 0 && problems == 0)
          'Downloads and storage',
      ].join(' • '),
      alert: problems > 0,
      onTap: () => push(
        context,
        (_) => ActivityScreen(services: services, onOpen: widget.onOpen),
      ),
    );
  }
}
