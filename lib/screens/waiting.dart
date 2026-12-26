import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../media.dart';
import '../queue.dart';
import '../theme.dart';
import '../widgets.dart';

/// Titles queued while a server was out of reach.
class WaitingSection extends StatelessWidget {
  const WaitingSection({
    super.key,
    required this.services,
    required this.kind,
    required this.onOpen,
  });

  final Services services;
  final Kind kind;
  final void Function(Media) onOpen;

  @override
  Widget build(BuildContext context) {
    final queue = services.queue;
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        final items = [
          for (final w in queue.items)
            if (kind.includes(w.media)) w,
        ];
        final bad = queue.unreadable.length;
        final failure = queue.failure;
        if (items.isEmpty && bad == 0 && failure == null) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SectionHeader(
              'Waiting to be added',
              subtitle: 'Sent once the server is reachable',
            ),
            if (failure != null)
              ListTile(
                contentPadding: const EdgeInsets.only(left: 16, right: 4),
                title: Text(failure),
                trailing: LabelledAction(
                  icon: Icons.refresh,
                  label: 'Retry',
                  onPressed: () => report(context, queue.load),
                ),
              ),
            for (final w in items) _row(context, queue, w),
            if (bad > 0)
              ListTile(
                contentPadding: const EdgeInsets.only(left: 16, right: 4),
                title: Text(
                  bad == 1
                      ? 'A saved addition could not be read'
                      : '$bad saved additions could not be read',
                ),
                trailing: LabelledAction(
                  icon: Icons.close,
                  label: 'Remove',
                  tooltip: 'Remove what cannot be read',
                  onPressed: () => report(context, queue.discardUnreadable),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _row(BuildContext context, AddQueue queue, Waiting w) {
    final server = services.arr(movies: w.isMovie);
    // Sent nowhere until the user says it belongs on this server.
    final elsewhere = server.configured && w.at != server.identity;
    final error =
        w.error ??
        (elsewhere
            ? 'Chosen with another ${server.name} address. Not sent.'
            : null);
    final blocked = queue.blocked[w.name];
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      leading: SizedBox(
        width: 40,
        height: 58,
        child: Artwork(
          url: w.media.poster,
          title: w.title,
          decorative: true,
          width: 40,
          radius: 8,
        ),
      ),
      title: Text(w.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        error ?? blocked ?? w.folder,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: error == null && blocked == null ? muted : wanted,
          fontSize: 12,
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (error != null || blocked != null)
            LabelledAction(
              icon: Icons.refresh,
              label: elsewhere ? 'Send here' : 'Retry',
              onPressed: () =>
                  report(context, () => queue.retry(w, at: server.identity)),
            ),
          LabelledAction(
            icon: Icons.close,
            label: 'Remove',
            tooltip: 'Remove ${w.title}',
            onPressed: () => report(context, () => queue.remove(w)),
          ),
        ],
      ),
      onTap: () => onOpen(w.media),
    );
  }
}
