import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../media.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';

/// What the indexers have for a movie, a season or an episode, to pick by hand.
class ReleasesScreen extends StatefulWidget {
  const ReleasesScreen({
    super.key,
    required this.media,
    required this.services,
    this.season,
    this.episode,
    this.what,
  });

  final Media media;
  final Services services;
  final int? season;
  final int? episode;

  /// The season or episode, for the heading.
  final String? what;

  @override
  State<ReleasesScreen> createState() => _ReleasesScreenState();
}

class _ReleasesScreenState extends State<ReleasesScreen> {
  final _changes = Changes();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _changes.messenger = ScaffoldMessenger.of(context);
  }

  @override
  void dispose() {
    _changes.dispose();
    super.dispose();
  }

  Future<void> _grab(Offer offer) async {
    final sure = await confirm(
      context,
      title: 'Download this release?',
      body: [offer.title, offer.detail, ...offer.rejections].join('\n\n'),
      action: 'Download',
    );
    if (!sure || !mounted) return;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    final grabbed = await _changes.run(
      () => widget.services.grab(offer, movies: widget.media.isMovie),
      done: 'Sent to the download client',
      item: offer,
    );
    if (grabbed && (route?.isCurrent ?? false)) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Choose a release'),
            Text(
              [widget.media.title, ?widget.what].join(' • '),
              style: const TextStyle(fontSize: 12, color: muted),
            ),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: ListenableBuilder(
            listenable: _changes,
            builder: (context, _) => _changes.busy
                ? const LinearProgressIndicator(minHeight: 2)
                : const SizedBox(height: 2),
          ),
        ),
      ),
      body: Loader<List<Offer>>(
        waiting: 'Asking your indexers. This can take a minute.',
        load: () => widget.services.offers(
          widget.media,
          season: widget.season,
          episode: widget.episode,
        ),
        builder: (context, offers) {
          if (offers.isEmpty) return const Message('Nothing found.');
          final rejected = offers.indexWhere((o) => o.rejections.isNotEmpty);
          return ListenableBuilder(
            listenable: _changes,
            builder: (context, _) => ListView.builder(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom + 16,
              ),
              itemCount: offers.length,
              itemBuilder: (context, i) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (i == rejected)
                    const SectionHeader(
                      'Not recommended',
                      subtitle: 'You can still download these',
                    ),
                  _offer(offers[i]),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _offer(Offer offer) => ListTile(
    enabled: !_changes.busy,
    title: Text(
      offer.title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    ),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_changes.item == offer)
          const Text('Sending…', style: TextStyle(fontSize: 12)),
        Text(offer.detail, style: const TextStyle(color: muted, fontSize: 12)),
        if (offer.rejections.firstOrNull case final why?)
          Text(
            why,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: wanted, fontSize: 12),
          ),
      ],
    ),
    trailing: const Icon(Icons.download_rounded),
    onTap: () => _grab(offer),
  );
}
