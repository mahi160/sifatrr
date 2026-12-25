import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../jellyfin.dart';
import '../media.dart';
import '../widgets.dart';

enum _Show { everything, downloaded, missing, unwatched }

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
  bool _byName = false;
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
    shown.sort(
      _byName
          ? (a, b) => a.sortName.compareTo(b.sortName)
          : (a, b) => b.added.compareTo(a.added),
    );
    return shown;
  }

  @override
  Widget build(BuildContext context) {
    final jellyfin = widget.services.jellyfin.configured;
    final labels = {
      _Show.everything: 'All',
      _Show.downloaded: 'Downloaded',
      _Show.missing: 'Missing',
      if (jellyfin) _Show.unwatched: 'Unseen',
    };
    return Column(
      children: [
        KindBar(
          value: _kind,
          onChanged: (k) => setState(() => _kind = k),
          trailing: IconButton(
            tooltip: _byName ? 'Sort by date added' : 'Sort by name',
            icon: Icon(_byName ? Icons.sort_by_alpha : Icons.schedule),
            onPressed: () => setState(() => _byName = !_byName),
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
                      widget.services.watched.data ?? WatchIndex.empty,
                    ),
                    onOpen: widget.onOpen,
                    badge: (m) => m.downloaded ? 'Downloaded' : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
