import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../jellyfin.dart';
import '../media.dart';
import '../theme.dart';
import '../widgets.dart';
import 'collections.dart';
import 'free_space.dart';

enum _Show { everything, downloaded, missing, unwatched }

enum _Sort { added, name, size }

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.services,
    required this.onOpen,
  });

  final Services services;
  final void Function(Media) onOpen;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  Kind _kind = Kind.all;
  _Show _show = _Show.everything;
  _Sort _sort = _Sort.added;
  String _filter = '';

  List<Media> _visible(List<Media> all, WatchIndex watched) {
    final shown = [
      for (final m in all)
        if (_kind.includes(m) &&
            m.sortName.contains(_filter) &&
            switch (_show) {
              _Show.everything => true,
              _Show.downloaded => m.downloaded,
              _Show.missing => m.missing,
              _Show.unwatched => !(watched.find(m)?.played ?? true),
            })
          m,
    ];
    shown.sort(switch (_sort) {
      _Sort.added => (a, b) => b.added.compareTo(a.added),
      _Sort.name => (a, b) => a.sortName.compareTo(b.sortName),
      _Sort.size => (a, b) => b.sizeOnDisk.compareTo(a.sizeOnDisk),
    });
    return shown;
  }

  @override
  Widget build(BuildContext context) {
    final jellyfin = widget.services.jellyfin.configured;
    final labels = {
      _Show.everything: 'All',
      _Show.downloaded: 'Downloaded',
      _Show.missing: 'Missing',
      if (jellyfin) _Show.unwatched: 'Unwatched',
    };
    return Column(
      children: [
        KindBar(
          value: _kind,
          onChanged: (k) => setState(() => _kind = k),
          trailing: PopupMenuButton<_Sort>(
            tooltip: 'Sort',
            color: surface,
            icon: const Icon(Icons.sort),
            initialValue: _sort,
            onSelected: (v) => setState(() => _sort = v),
            itemBuilder: (_) => const [
              PopupMenuItem(value: _Sort.added, child: Text('Newest first')),
              PopupMenuItem(value: _Sort.name, child: Text('By name')),
              PopupMenuItem(value: _Sort.size, child: Text('Biggest first')),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: TextField(
            decoration: const InputDecoration(
              hintText: 'Filter your library',
              prefixIcon: Icon(Icons.filter_list),
            ),
            onChanged: (v) => setState(() => _filter = v.trim().toLowerCase()),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final MapEntry(:key, :value) in labels.entries)
                  Pill(
                    label: value,
                    selected: _show == key,
                    onTap: () => setState(() => _show = key),
                  ),
              ],
            ),
          ),
        ),
        Expanded(
          child: Synced(
            resources: [
              ...widget.services.libraries,
              if (jellyfin) widget.services.watched,
            ],
            builder: (context, errors) => Column(
              children: [
                Errors(errors),
                Expanded(
                  child: PosterGrid(
                    items: _visible(
                      widget.services.owned,
                      widget.services.watchIndex,
                    ),
                    onOpen: widget.onOpen,
                    header: _tools(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _tools(BuildContext context) => ToolRow([
    if (widget.services.radarr.configured)
      ToolTile(
        icon: Icons.collections_bookmark_outlined,
        title: 'Collections',
        subtitle: 'Films missing from a set',
        onTap: () => push(
          context,
          (_) => CollectionsScreen(
            services: widget.services,
            onOpen: widget.onOpen,
          ),
        ),
      ),
    ToolTile(
      icon: Icons.cleaning_services_outlined,
      title: 'Free up space',
      subtitle: widget.services.jellyfin.configured
          ? 'Delete what you have watched'
          : 'Delete the biggest files',
      onTap: () => push(
        context,
        (_) =>
            FreeSpaceScreen(services: widget.services, onOpen: widget.onOpen),
      ),
    ),
  ]);
}
