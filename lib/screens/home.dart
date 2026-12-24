import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../media.dart';
import '../theme.dart';
import '../updater.dart';
import '../widgets.dart';
import 'calendar.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.services,
    required this.now,
    required this.onOpen,
    required this.updater,
  });

  final Services services;
  final DateTime Function() now;
  final void Function(Media) onOpen;
  final Updater updater;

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
        if (releases.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'Nothing in the next 30 days.',
              style: TextStyle(color: muted),
            ),
          )
        else
          SizedBox(
            height: 184,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: releases.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, i) => _ReleaseCard(
                release: releases[i],
                when: dayLabel(releases[i].day, widget.now()),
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

/// A wide still with the air day on it and the episode below.
class _ReleaseCard extends StatelessWidget {
  const _ReleaseCard({
    required this.release,
    required this.when,
    required this.onTap,
  });

  final Release release;
  final String when;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const width = 230.0;
    return SizedBox(
      width: width,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 130,
              width: width,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Artwork(
                    url: release.media.fanart,
                    title: release.media.title,
                    width: width,
                    size: 'w780',
                    radius: 14,
                  ),
                  Positioned(
                    left: 8,
                    bottom: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            release.downloaded
                                ? Icons.done_all
                                : Icons.event_outlined,
                            size: 14,
                            semanticLabel: release.downloaded
                                ? 'Downloaded'
                                : null,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            when,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              release.media.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            Text(
              release.detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
