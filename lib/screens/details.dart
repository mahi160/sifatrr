import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../extras.dart';
import '../jellyfin.dart';
import '../media.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'add_sheet.dart';
import 'details_widgets.dart';
import 'downloads.dart';
import 'releases.dart';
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
  final _changes = Changes();

  bool get _busy => _changes.busy;

  Services get services => widget.services;
  late final _library = services.library(movies: widget.media.isMovie);

  /// Fetches of the library before this page asked.
  late final int _since;

  List<Media>? _searched;
  Media? _copy;

  /// The library's copy once there is one, so changes show up here.
  Media get media {
    // Searched once per list: this is read many times in every build.
    if (!identical(_library.data, _searched)) {
      _searched = _library.data;
      _copy = _searched?.where(widget.media.isSameAs).firstOrNull;
    }
    final copy = _copy;
    if (copy != null) return copy;
    // A list fetched since no longer has it, so its library id is dead.
    if (widget.media.inLibrary && _library.fetches > _since) return _gone;
    return widget.media;
  }

  /// The title without what only a library copy has.
  late final _gone = Media(
    {...widget.media.raw}..removeWhere((key, _) => _ofLibrary.contains(key)),
    isMovie: _isMovie,
  );

  static const _ofLibrary = {
    'id', 'path', 'rootFolderPath', 'folderName', 'added', 'monitored', //
    'qualityProfileId', 'hasFile', 'movieFile', 'movieFileId', 'sizeOnDisk',
    'statistics',
  };

  bool get _isMovie => widget.media.isMovie;

  String get _server => services.arr(movies: media.isMovie).name;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _changes.messenger = ScaffoldMessenger.of(context);
  }

  @override
  void dispose() {
    _library.removeListener(_loadCollection);
    _changes.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _since = _library.fetches;
    // Asked again at once if a saved list lacks a title that claims to be in it.
    _library.load(
      force:
          widget.media.inLibrary &&
          !(_library.data?.any(widget.media.isSameAs) ?? true),
    );
    _library.addListener(_loadCollection);
    if (services.jellyfin.configured) services.watched.load();
    if (_collectionId != null) services.collections.load();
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

  /// The library's copy may know the series when what was tapped did not.
  void _loadCollection() {
    if (_collectionId == null || !mounted) return;
    services.collections.load();
    setState(() {});
  }

  /// The film series a movie belongs to.
  int? get _collectionId {
    if (!widget.media.isMovie || !services.radarr.configured) return null;
    final collection = media.raw['collection'] as Map?;
    return collection?['tmdbId'] as int?;
  }

  FilmSet? get _collection => _collectionId == null
      ? null
      : services.collections.data
            ?.where((s) => s.tmdbId == _collectionId)
            .firstOrNull;

  void _releases() =>
      push(context, (_) => ReleasesScreen(media: media, services: services));

  void _openImdb() =>
      openLink(context, Uri.https('www.imdb.com', '/title/${media.imdbId}/'));

  void _add() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) =>
        AddSheet(media: media, services: services, changes: _changes),
  );

  Future<void> _delete() async {
    final title = media;
    var files = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          backgroundColor: surface,
          // A long title and large text leave the choice no room otherwise.
          scrollable: true,
          title: Text('Delete ${title.title}?'),
          content: CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('Also delete the files on disk'),
            subtitle: Text(
              files
                  ? 'This cannot be undone. Import lists will not add it again.'
                  : 'The files are kept.',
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
    final route = ModalRoute.of(context)!;
    final deleted = await _changes.run(
      () => services.delete(title, files: files),
      done: 'Removed ${title.title}',
    );
    // Back may have been pressed meanwhile, or another title opened on top.
    if (!deleted || !route.isActive) return;
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  Future<void> _quality() async {
    final title = media;
    var profiles = <Map<String, dynamic>>[];
    final loaded = await _changes.run(
      () async => profiles = await services.profiles(movies: title.isMovie),
    );
    if (!loaded || !mounted) return;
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
    await _changes.run(
      () => services.setProfile(title, chosen),
      done: 'Quality changed',
    );
  }

  JellyItem? get _onJellyfin => services.watchIndex.find(media);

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
    await _changes.run(
      () => services.setPlayed(item.id, played),
      done: played ? 'Marked watched' : 'Marked unwatched',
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
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (item.played)
                const WatchedMark(size: 22)
              else
                const Icon(Icons.radio_button_unchecked, color: muted),
              const SizedBox(width: 12),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    text: state,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                    children: const [
                      TextSpan(
                        text: '  on Jellyfin',
                        style: TextStyle(
                          color: muted,
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              TextButton(
                onPressed: _busy ? null : () => _mark(item, !item.played),
                child: Text(item.played ? 'Mark unwatched' : 'Mark watched'),
              ),
              FilledButton.tonalIcon(
                onPressed: () => openInJellyfin(context, services, item.id),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Play'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ListenableBuilder(
        listenable: Listenable.merge([
          _changes,
          _library,
          if (services.jellyfin.configured) services.watched,
          if (_collectionId != null) services.collections,
          services.queue,
        ]),
        builder: (context, _) => Stack(
          children: [
            if (media.poster != null) Backdrop(url: media.poster!),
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
            if (_busy) const SafeArea(child: LinearProgressIndicator()),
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
    final padding = MediaQuery.paddingOf(context);
    // Each part stays alive while scrolled away, keeping open seasons and the
    // watch on downloads. Only the episodes are built as they come into view.
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.only(top: padding.top + 16),
          sliver: _section([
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
                        decorative: true,
                        width: posterWidth,
                        size: 'w780',
                        radius: 24,
                      ),
                    ),
                    if (Marked.of(context).statusOf(media) case final status?)
                      PosterStatus(status),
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
                key: const ValueKey('downloads'),
                media: media,
                services: services,
                changes: _changes,
                onFinished: () {
                  _library.load(force: true);
                  for (final queue in services.queues) {
                    queue.load(force: true);
                  }
                },
              ),
            if (media.overview.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                child: _overview(media.overview),
              ),
            if (media.fileFacts.isNotEmpty) ...[
              const SectionHeader('File'),
              Padding(
                padding: side,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [for (final fact in media.fileFacts) FactTag(fact)],
                ),
              ),
            ],
          ]),
        ),
        if (!media.isMovie && media.inLibrary)
          Seasons(
            key: const ValueKey('seasons'),
            media: media,
            services: services,
            changes: _changes,
            jellyfin: _onJellyfin,
          ),
        SliverPadding(
          key: const ValueKey('rest'),
          padding: EdgeInsets.only(bottom: padding.bottom + 24),
          sliver: _section([
            if (_collection case final set?) ...[
              SectionHeader(set.title, subtitle: 'The whole collection'),
              PosterRail(items: set.films, onOpen: widget.onOpen),
            ],
            if (cast.isNotEmpty) ...[
              const SectionHeader('Cast'),
              CastRail(cast),
            ],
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
                ProviderRail(extras.providers),
              if (extras.similar.isNotEmpty) ...[
                const SectionHeader('More like this'),
                PosterRail(items: extras.similar, onOpen: widget.onOpen),
              ],
            ],
            if (_extrasError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Text(
                  _extrasError!,
                  style: const TextStyle(color: muted),
                ),
              ),
            if (media.about.isNotEmpty) ...[
              const SectionHeader('About'),
              Padding(padding: side, child: AboutTable(media.about)),
            ],
          ]),
        ),
      ],
    );
  }

  /// Full-width widgets as one part of the page.
  Widget _section(List<Widget> children) => SliverToBoxAdapter(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );

  List<Widget> _summary(Media media) {
    final state = media.releaseStatus ?? '';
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
            color: accentText,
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
        children: [for (final r in media.ratings) RatingBadge(r)],
      ),
    ];
  }

  /// Four lines, with a way to read the rest when there is more.
  Widget _overview(String text) {
    const style = TextStyle(
      color: Color(0xFFCFCBD3),
      fontSize: 14,
      height: 1.45,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          maxLines: 4,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final long = painter.didExceedMaxLines;
        painter.dispose();
        void toggle() => setState(() => _expanded = !_expanded);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GestureDetector(
              // The button below says what a tap does.
              excludeFromSemantics: true,
              onTap: long ? toggle : null,
              child: Text(
                text,
                maxLines: _expanded ? null : 4,
                overflow: _expanded ? null : TextOverflow.ellipsis,
                style: style,
              ),
            ),
            if (long)
              Align(
                alignment: Alignment.centerLeft,
                child: Semantics(
                  expanded: _expanded,
                  child: TextButton(
                    onPressed: toggle,
                    child: Text(_expanded ? 'Less' : 'More'),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  /// The main action plus secondary ones, in one rounded bar.
  Widget _actions(Media media) {
    final trailer = media.trailerId ?? _extras?.trailerId;
    final waiting = media.inLibrary ? null : services.queue.of(media);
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
                        : () => _changes.run(
                            () => services.searchReleases(media),
                            done: '$_server is searching',
                          ),
                    icon: const Icon(Icons.search),
                    // Shrinks rather than wraps when the icons take the room.
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Search'),
                    ),
                  )
                : waiting != null && waiting.error == null
                ? FilledButton.tonalIcon(
                    onPressed: () =>
                        report(context, () => services.queue.remove(waiting)),
                    icon: const Icon(Icons.close),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Cancel add'),
                    ),
                  )
                : FilledButton.icon(
                    onPressed: _busy ? null : _add,
                    icon: const Icon(Icons.add),
                    label: const Text('Add'),
                  ),
          ),
          if (media.inLibrary && media.isMovie)
            LabelledAction(
              icon: Icons.format_list_bulleted,
              label: 'Releases',
              tooltip: 'Choose a release',
              onPressed: _releases,
            ),
          if (media.inLibrary)
            LabelledAction(
              icon: media.monitored ? Icons.bookmark : Icons.bookmark_border,
              label: media.monitored ? 'Monitored' : 'Monitor',
              tooltip: media.monitored ? 'Stop monitoring' : 'Monitor',
              color: media.monitored ? accentText : null,
              onPressed: _busy
                  ? null
                  : () => _changes.run(
                      () => services.setMonitored(media, !media.monitored),
                      done: media.monitored ? 'Not monitored' : 'Monitored',
                    ),
            ),
          if (trailer != null)
            LabelledAction(
              icon: Icons.smart_display_outlined,
              label: 'Trailer',
              onPressed: () => openLink(
                context,
                Uri.https('www.youtube.com', '/watch', {'v': trailer}),
              ),
            ),
          if (!media.inLibrary && media.imdbId != null)
            LabelledAction(
              icon: Icons.open_in_new,
              label: 'IMDb',
              onPressed: _openImdb,
            ),
          if (media.inLibrary)
            PopupMenuButton<VoidCallback>(
              tooltip: 'More actions',
              color: surface,
              enabled: !_busy,
              onSelected: (action) => action(),
              itemBuilder: (_) => [
                if (media.imdbId != null)
                  PopupMenuItem(
                    value: _openImdb,
                    child: const Text('Open in IMDb'),
                  ),
                PopupMenuItem(
                  value: _quality,
                  child: const Text('Change quality'),
                ),
                PopupMenuItem(
                  value: () => _changes.run(
                    () => services.rescan(media),
                    done: '$_server is rescanning',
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
