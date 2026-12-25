import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../media.dart';
import '../widgets.dart';

/// Searches Radarr and Sonarr together as you type.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.services,
    required this.query,
    required this.focus,
    required this.onOpen,
  });

  final Services services;
  final TextEditingController query;
  final FocusNode focus;
  final void Function(Media) onOpen;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  Kind _kind = Kind.all;
  late String _term = widget.query.text.trim();
  Timer? _pause;
  int _attempt = 0;

  @override
  void initState() {
    super.initState();
    // Needed to mark results that are already in the library.
    for (final library in widget.services.libraries) {
      library.load();
    }
    widget.query.addListener(_typed);
  }

  @override
  void dispose() {
    widget.query.removeListener(_typed);
    _pause?.cancel();
    super.dispose();
  }

  void _typed() {
    _pause?.cancel();
    _pause = Timer(const Duration(milliseconds: 500), _search);
    setState(() {}); // Shows or hides the clear button.
  }

  void _search() {
    _pause?.cancel();
    final term = widget.query.text.trim();
    if (mounted && term != _term) setState(() => _term = term);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: TextField(
            controller: widget.query,
            focusNode: widget.focus,
            autofocus: widget.query.text.isEmpty,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              hintText: 'Search shows and movies',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: widget.query.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close),
                      onPressed: () {
                        widget.query.clear();
                        _search();
                      },
                    ),
            ),
          ),
        ),
        KindBar(value: _kind, onChanged: (k) => setState(() => _kind = k)),
        Expanded(
          child: _term.length < 2
              ? const Message('Type a title to find something to add.')
              : Loader<Batch<Media>>(
                  key: ValueKey((_term, _attempt)),
                  load: () => widget.services.search(_term),
                  builder: (context, found) {
                    final items = found.items.where(_kind.includes).toList();
                    return Column(
                      children: [
                        Errors(found.errors),
                        Expanded(
                          child: items.isEmpty
                              ? ListView(
                                  children: [
                                    // A server that failed may have had it.
                                    found.errors.isEmpty
                                        ? const Message('No matches.')
                                        : Center(
                                            child: TextButton(
                                              onPressed: () =>
                                                  setState(() => _attempt++),
                                              child: const Text('Try again'),
                                            ),
                                          ),
                                  ],
                                )
                              : ListenableBuilder(
                                  listenable: Listenable.merge(
                                    widget.services.libraries,
                                  ),
                                  builder: (context, _) {
                                    final owned = widget.services.owned;
                                    return PosterGrid(
                                      items: items,
                                      onOpen: widget.onOpen,
                                      badge: (m) =>
                                          m.inLibrary || owned.any(m.isSameAs)
                                          ? 'In library'
                                          : null,
                                    );
                                  },
                                ),
                        ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }
}
