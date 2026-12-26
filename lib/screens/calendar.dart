import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../media.dart';
import '../theme.dart';
import '../widgets.dart';

/// Every release, grouped by day.
class CalendarScreen extends StatelessWidget {
  const CalendarScreen({
    super.key,
    required this.services,
    required this.kind,
    required this.now,
    required this.onOpen,
  });

  final Services services;
  final Kind kind;
  final DateTime Function() now;
  final void Function(Media) onOpen;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(services.calendars),
      builder: _page,
    );
  }

  Widget _page(BuildContext context, Widget? _) {
    final releases = [
      for (final r in services.releases)
        if (kind.includes(r.media)) r,
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Releases')),
      body: releases.isEmpty
          ? const Message('Nothing in the next 30 days.')
          : ListView.builder(
              padding: EdgeInsets.fromLTRB(
                16,
                0,
                16,
                MediaQuery.paddingOf(context).bottom + 16,
              ),
              itemCount: releases.length,
              itemBuilder: (context, i) {
                final item = releases[i];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (i == 0 || releases[i - 1].day != item.day)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, 18, 0, 10),
                        child: Text(
                          dayLabel(item.day, now()),
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    Card(
                      color: surface,
                      margin: const EdgeInsets.only(bottom: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(18),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        contentPadding: const EdgeInsets.all(10),
                        leading: SizedBox(
                          width: 44,
                          height: 64,
                          child: Artwork(
                            url: item.media.poster,
                            title: item.media.title,
                            decorative: true,
                            width: 44,
                            radius: 8,
                          ),
                        ),
                        title: Text(item.media.title),
                        subtitle: Text(
                          item.detail,
                          style: const TextStyle(color: muted),
                        ),
                        trailing: item.downloaded
                            ? const SizedBox(
                                width: 92,
                                child: StatusLabel((
                                  label: 'Downloaded',
                                  tone: Tone.good,
                                )),
                              )
                            : null,
                        onTap: () => onOpen(item.media),
                      ),
                    ),
                  ],
                );
              },
            ),
    );
  }
}
