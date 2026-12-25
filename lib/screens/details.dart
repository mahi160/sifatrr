import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data.dart';
import '../extras.dart';
import '../jellyfin.dart';
import '../media.dart';
import '../theme.dart';
import '../widgets.dart';
import 'add_sheet.dart';
import 'downloads.dart';
import 'seasons.dart';
import 'watching.dart';

/// Everything about one title, and what can be done with it.
class DetailsScreen extends StatefulWidget {
  const DetailsScreen({
    super.key,
    required this.media,
    required this.services,
    required this.onOpen,
  });

  final Media media;
  final Services services;
  final Future<void> Function(Media) onOpen;

  @override
  State<DetailsScreen> createState() => _DetailsScreenState();
}

class _DetailsScreenState extends State<DetailsScreen> {
  Extras? _extras;
  String? _extrasError;
  List<Person> _radarrCast = const [];
  bool _expanded = false;
  bool _busy = false;
  bool _opening = false;

  Services get services => widget.services;
  late final _library = services.library(movies: widget.media.isMovie);

  /// The library's copy once there is one, so changes show up here.
  Media get media =>
      _library.data?.where(widget.media.isSameAs).firstOrNull ?? widget.media;

  String get _server => services.arr(movies: media.isMovie).name;

  @override
  void initState() {
    super.initState();
    _library.load();
    if (services.jellyfin.configured) services.watched.load();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadExtras());
  }

  Future<void> _loadExtras() async {
    if (!mounted) return;
    final region = View.of(context).platformDispatcher.locale.countryCode;
    final title = media;
    try {
      final extras = await services.extras(title, region ?? 'US');
      if (mounted) setState(() => _extras = extras);
    } catch (e) {
      if (mounted) setState(() => _extrasError = '$e');
    }
    if (title.isMovie && title.inLibrary && (_extras?.cast.isEmpty ?? true)) {
      try {
        final cast = await services.radarrCast(title.id);
        if (mounted) setState(() => _radarrCast = cast);
      } catch (_) {
        // The page works without a cast list.
      }
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  /// Runs one change on the server and reports how it went.
  Future<bool> _run(Future<void> Function() action, String done) async {
    if (_busy) return false;
    setState(() => _busy = true);
    var ok = false;
    try {
      await action();
      ok = true;
    } catch (e) {
      if (mounted) _say('$e');
    }
    if (mounted) {
      setState(() => _busy = false);
      if (ok) _say(done);
    }
    return ok;
  }

  Future<void> _add() async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => AddSheet(media: media, services: services),
    );
    if (added == true && mounted) _say('Added ${media.title}');
  }

  Future<void> _delete() async {
    final title = media;
    var files = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          backgroundColor: surface,
          title: Text('Delete ${title.title}?'),
          content: CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Also delete the files on disk'),
            subtitle: Text(
              files ? 'This cannot be undone.' : 'The files are kept.',
              style: const TextStyle(color: muted),
            ),
            value: files,
            onChanged: (v) => setDialog(() => files = v ?? false),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    final navigator = Navigator.of(context);
    if (await _run(
      () => services.delete(title, files: files),
      'Removed ${title.title}',
    )) {
      navigator.pop();
    }
  }

  Future<void> _quality() async {
    final title = media;
    final List<Map<String, dynamic>> profiles;
    try {
      profiles = await services.profiles(movies: title.isMovie);
    } catch (e) {
      if (mounted) _say('$e');
      return;
    }
    if (!mounted) return;
    final chosen = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final p in profiles)
              ListTile(
                title: Text(p['name'] as String),
                trailing: p['id'] == title.qualityProfileId
                    ? const Icon(Icons.check, color: accent)
                    : null,
                onTap: () => Navigator.pop(context, p['id'] as int),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || chosen == title.qualityProfileId || !mounted) return;
    await _run(() => services.setProfile(title, chosen), 'Quality changed');
  }

  JellyItem? get _onJellyfin => services.watched.data?.find(media);

  Future<void> _mark(JellyItem item, bool played) async {
    // Unmarking a whole show throws away its watch history.
    if (!item.isMovie) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: surface,
          title: Text(
            'Mark every episode ${played ? 'watched' : 'unwatched'}?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Mark'),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    await _run(
      () => services.setPlayed(item.id, played),
      played ? 'Marked watched' : 'Marked unwatched',
    );
  }

  Widget _jellyfin(JellyItem item) {
    final state = item.played
        ? 'Watched'
        : !item.isMovie && item.unplayed > 0
        ? '${item.unplayed} unwatched'
        : item.progress > 0
        ? '${(item.progress * 100).round()}% watched'
        : 'Not watched';
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(36),
      ),
      child: Row(
        children: [
          Icon(
            item.played ? Icons.visibility : Icons.visibility_outlined,
            color: item.played ? accent : muted,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  state,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const Text(
                  'On Jellyfin',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: item.played ? 'Mark as unwatched' : 'Mark as watched',
            icon: Icon(item.played ? Icons.remove_done : Icons.done_all),
            onPressed: _busy ? null : () => _mark(item, !item.played),
          ),
          FilledButton.tonalIcon(
            onPressed: () => openInJellyfin(services, item.id),
            icon: const Icon(Icons.play_arrow_rounded),
            label: const Text('Play'),
          ),
        ],
      ),
    );
  }

  Future<void> _open(Media other) async {
    setState(() => _opening = true);
    await widget.onOpen(other);
    if (mounted) setState(() => _opening = false);
  }

  void _launch(Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListenableBuilder(
        listenable: Listenable.merge([
          _library,
          if (services.jellyfin.configured) services.watched,
        ]),
        builder: (context, _) => Stack(
          children: [
            if (media.poster != null) _Backdrop(url: media.poster!),
            _page(context),
            // Keeps the status bar readable over scrolled content.
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: MediaQuery.paddingOf(context).top + 12,
              child: const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0.6, 1],
                      colors: [Color(0xE6151518), Color(0x00151518)],
                    ),
                  ),
                ),
              ),
            ),
            const SafeArea(
              child: Padding(
                padding: EdgeInsets.all(8),
                child: BackButton(
                  style: ButtonStyle(
                    backgroundColor: WidgetStatePropertyAll(Colors.black54),
                  ),
                ),
              ),
            ),
            if (_busy || _opening)
              const SafeArea(child: LinearProgressIndicator()),
          ],
        ),
      ),
    );
  }

  Widget _page(BuildContext context) {
    final media = this.media;
    final extras = _extras;
    final posterWidth = (MediaQuery.sizeOf(context).width * 0.52).clamp(
      150.0,
      240.0,
    );
    final cast = extras != null && extras.cast.isNotEmpty
        ? extras.cast
        : _radarrCast;
    const side = EdgeInsets.symmetric(horizontal: 16);
    return ListView(
      padding: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top + 16,
        bottom: MediaQuery.paddingOf(context).bottom + 24,
      ),
      children: [
        Center(
          child: SizedBox(
            width: posterWidth,
            height: posterWidth * 1.5 + 14,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                Positioned.fill(
                  bottom: 14,
                  child: Artwork(
                    url: media.poster,
                    title: media.title,
                    width: posterWidth,
                    size: 'w780',
                    radius: 24,
                  ),
                ),
                if (media.inLibrary) const _InLibrary(),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: side,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _summary(media),
          ),
        ),
        const SizedBox(height: 18),
        Padding(padding: side, child: _actions(media)),
        if (_onJellyfin case final item?) _jellyfin(item),
        if (media.inLibrary)
          Downloads(
            media: media,
            services: services,
            onFinished: () => _library.load(force: true),
          ),
        if (media.overview.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
            child: InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Text(
                media.overview,
                maxLines: _expanded ? null : 4,
                overflow: _expanded ? null : TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Color(0xFFCFCBD3),
                  fontSize: 14,
                  height: 1.45,
                ),
              ),
            ),
          ),
        if (media.fileFacts.isNotEmpty) ...[
          const SectionHeader('File'),
          Padding(
            padding: side,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final fact in media.fileFacts) _Tag(fact)],
            ),
          ),
        ],
        if (!media.isMovie && media.inLibrary)
          Seasons(
            media: media,
            services: services,
            jellyfinId: _onJellyfin?.id,
          ),
        if (cast.isNotEmpty) ...[const SectionHeader('Cast'), _CastRail(cast)],
        if (extras != null) ...[
          SectionHeader(
            'Where to watch',
            subtitle: 'In ${extras.region}, from JustWatch',
          ),
          if (extras.providers.isEmpty)
            const Padding(
              padding: side,
              child: Text(
                'No streaming listings.',
                style: TextStyle(color: muted),
              ),
            )
          else
            _ProviderRail(extras.providers),
          if (extras.similar.isNotEmpty) ...[
            const SectionHeader('More like this'),
            PosterRail(items: extras.similar, onOpen: _open),
          ],
        ],
        if (_extrasError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Text(_extrasError!, style: const TextStyle(color: muted)),
          ),
        if (media.about.isNotEmpty) ...[
          const SectionHeader('About'),
          Padding(padding: side, child: _About(media.about)),
        ],
      ],
    );
  }

  List<Widget> _summary(Media media) {
    final state = [
      ?media.releaseStatus,
      if (media.inLibrary && media.status.isNotEmpty) media.status,
    ].join(' • ');
    return [
      Text(
        media.title,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
      ),
      if (media.byline != null)
        Text(
          media.byline!,
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      const SizedBox(height: 6),
      Text(
        media.facts,
        textAlign: TextAlign.center,
        style: const TextStyle(color: muted, fontSize: 13),
      ),
      if (state.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(
          state.toUpperCase(),
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: accent,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
      const SizedBox(height: 16),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: 16,
        runSpacing: 8,
        children: [for (final r in media.ratings) _Rating(r)],
      ),
    ];
  }

  /// The main action plus secondary ones, in one rounded bar.
  Widget _actions(Media media) {
    final trailer = media.trailerId ?? _extras?.trailerId;
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(36),
      ),
      child: Row(
        children: [
          Expanded(
            child: media.inLibrary
                ? FilledButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _run(
                            () => services.searchReleases(media),
                            '$_server is searching',
                          ),
                    icon: const Icon(Icons.search),
                    label: const Text('Search'),
                  )
                : FilledButton.icon(
                    onPressed: _add,
                    icon: const Icon(Icons.add),
                    label: const Text('Add'),
                  ),
          ),
          if (media.inLibrary)
            IconButton(
              tooltip: media.monitored ? 'Stop monitoring' : 'Monitor',
              icon: Icon(
                media.monitored ? Icons.bookmark : Icons.bookmark_border,
                color: media.monitored ? accent : null,
              ),
              onPressed: _busy
                  ? null
                  : () => _run(
                      () => services.setMonitored(media, !media.monitored),
                      media.monitored ? 'Not monitored' : 'Monitored',
                    ),
            ),
          if (trailer != null)
            IconButton(
              tooltip: 'Trailer',
              icon: const Icon(Icons.smart_display_outlined),
              onPressed: () => _launch(
                Uri.https('www.youtube.com', '/watch', {'v': trailer}),
              ),
            ),
          if (media.imdbId != null)
            IconButton(
              tooltip: 'Open in IMDb',
              icon: const Icon(Icons.open_in_new),
              onPressed: () =>
                  _launch(Uri.https('www.imdb.com', '/title/${media.imdbId}/')),
            ),
          if (media.inLibrary)
            PopupMenuButton<VoidCallback>(
              tooltip: 'More actions',
              color: surface,
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: _quality,
                  child: const Text('Change quality'),
                ),
                PopupMenuItem(
                  value: () => _run(
                    () => services.rescan(media),
                    '$_server is rescanning',
                  ),
                  child: const Text('Refresh and scan'),
                ),
                PopupMenuItem(value: _delete, child: const Text('Delete')),
              ],
            ),
        ],
      ),
    );
  }
}

/// The poster, blurred and faded into the page.
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    // Its own layer, so scrolling does not blur it again.
    return RepaintBoundary(
      child: SizedBox(
        height: 440,
        width: double.infinity,
        child: ExcludeSemantics(
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRect(
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
                  child: Artwork(url: url, title: '', width: 60, radius: 0),
                ),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x66151518), background],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InLibrary extends StatelessWidget {
  const _InLibrary();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 8)],
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.done_all, size: 16, color: accent),
          SizedBox(width: 8),
          Text(
            'IN LIBRARY',
            style: TextStyle(
              color: background,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _Rating extends StatelessWidget {
  const _Rating(this.rating);

  final ({String source, String value}) rating;

  @override
  Widget build(BuildContext context) {
    final (color, ink) = switch (rating.source) {
      'IMDb' => (const Color(0xFFF5C518), Colors.black),
      'TMDB' => (const Color(0xFF01B4E4), Colors.black),
      'Rotten' => (const Color(0xFFFA320A), Colors.white),
      _ => (accent, Colors.white),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            rating.source,
            style: TextStyle(
              color: ink,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Text(rating.value, style: const TextStyle(fontWeight: FontWeight.w700)),
      ],
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(text, style: const TextStyle(fontSize: 12)),
    );
  }
}

class _CastRail extends StatelessWidget {
  const _CastRail(this.cast);

  final List<Person> cast;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 132,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: cast.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, i) {
          final person = cast[i];
          return SizedBox(
            width: 82,
            child: Column(
              children: [
                SizedBox(
                  width: 74,
                  height: 74,
                  child: Artwork(
                    url: person.photo,
                    title: person.name.substring(0, 1),
                    width: 74,
                    size: 'w185',
                    radius: 37,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  person.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (person.role != null)
                  Text(
                    person.role!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: muted),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ProviderRail extends StatelessWidget {
  const _ProviderRail(this.providers);

  final List<Provider> providers;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 92,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: providers.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, i) {
          final provider = providers[i];
          return SizedBox(
            width: 72,
            child: Column(
              children: [
                SizedBox(
                  width: 52,
                  height: 52,
                  child: Artwork(
                    url: provider.logo,
                    title: provider.name,
                    width: 52,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  provider.how,
                  maxLines: 1,
                  style: const TextStyle(fontSize: 11, color: muted),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _About extends StatelessWidget {
  const _About(this.rows);

  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 110,
                  child: Text(
                    label,
                    style: const TextStyle(color: muted, fontSize: 13),
                  ),
                ),
                Expanded(
                  child: Text(value, style: const TextStyle(fontSize: 13)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
