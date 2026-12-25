import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'images.dart';
import 'jellyfin.dart';
import 'media.dart';
import 'resource.dart';
import 'theme.dart';
import 'updater.dart';

/// What has been watched, for every poster below it.
class Watched extends InheritedNotifier<ValueNotifier<WatchIndex>> {
  const Watched({super.key, required super.notifier, required super.child});

  static WatchIndex of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Watched>()?.notifier?.value ??
      WatchIndex.empty;
}

/// A wide still with a label on it and two lines below.
class WideCard extends StatelessWidget {
  const WideCard({
    super.key,
    required this.image,
    required this.title,
    required this.detail,
    required this.onTap,
    this.chip,
    this.chipIcon,
    this.progress,
  });

  final String? image;
  final String title;
  final String detail;
  final VoidCallback onTap;
  final String? chip;
  final IconData? chipIcon;
  final double? progress;

  /// Spoken in place of [chipIcon] when the icon itself carries meaning.
  static const width = 230.0;

  @override
  Widget build(BuildContext context) {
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
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Artwork(
                      url: image,
                      title: title,
                      width: width,
                      size: 'w780',
                      radius: 0,
                    ),
                    if (chip != null)
                      Positioned(
                        left: 8,
                        right: 8,
                        bottom: 10,
                        child: Align(
                          alignment: Alignment.bottomLeft,
                          child: _Chip(chip!, chipIcon),
                        ),
                      ),
                    if (progress != null)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 4,
                          backgroundColor: Colors.black54,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            Text(
              detail,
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

class _Chip extends StatelessWidget {
  const _Chip(this.text, this.icon);

  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(
              icon,
              size: 14,
              semanticLabel: icon == Icons.done_all ? 'Downloaded' : null,
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shows the saved copy of [resources] at once, refreshes what is stale and
/// reloads all on pull. [builder] must return something scrollable.
class Synced extends StatefulWidget {
  const Synced({super.key, required this.resources, required this.builder});

  final List<Resource<Object?>> resources;
  final Widget Function(BuildContext context, List<String> errors) builder;

  @override
  State<Synced> createState() => _SyncedState();
}

class _SyncedState extends State<Synced> {
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(Synced old) {
    super.didUpdateWidget(old);
    if (old.resources.length != widget.resources.length) _load();
  }

  void _load() {
    for (final resource in widget.resources) {
      resource.load();
    }
  }

  Future<void> _reload() =>
      Future.wait([for (final r in widget.resources) r.load(force: true)]);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge(widget.resources),
      builder: (context, _) {
        final resources = widget.resources;
        final errors = {for (final r in resources) ?r.error}.toList();
        if (resources.isNotEmpty && resources.every((r) => r.data == null)) {
          if (!resources.every((r) => r.error != null)) {
            return const Center(child: CircularProgressIndicator());
          }
          return Message(
            errors.join('\n'),
            action: FilledButton(
              onPressed: _reload,
              child: const Text('Try again'),
            ),
          );
        }
        final first = resources.any((r) => r.data == null && r.loading);
        return Stack(
          children: [
            RefreshIndicator(
              onRefresh: _reload,
              child: widget.builder(context, errors),
            ),
            if (first) const LinearProgressIndicator(minHeight: 2),
          ],
        );
      },
    );
  }
}

/// Loading and error states around one request that is not saved.
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder});

  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data) builder;

  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  late Future<T> _future = widget.load();

  void _retry() {
    final next = widget.load();
    setState(() {
      _future = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<T>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Message(
            '${snapshot.error}',
            action: FilledButton(
              onPressed: _retry,
              child: const Text('Try again'),
            ),
          );
        }
        final data = snapshot.data;
        if (data == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return widget.builder(context, data);
      },
    );
  }
}

/// Offers a newer version when GitHub has one.
class UpdateCard extends StatelessWidget {
  const UpdateCard(
    this.updater, {
    super.key,
    this.margin = const EdgeInsets.only(top: 8),
  });

  final Updater updater;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final version = updater.available;
        if (version == null) return const SizedBox.shrink();
        final progress = updater.progress;
        return Container(
          margin: margin,
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              const Icon(Icons.system_update, color: accent),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Version $version is available',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (progress != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: LinearProgressIndicator(value: progress),
                      ),
                    if (updater.error case final error?)
                      Text(error, style: const TextStyle(color: muted)),
                  ],
                ),
              ),
              if (progress == null)
                FilledButton(
                  onPressed: updater.install,
                  child: const Text('Update'),
                ),
            ],
          ),
        );
      },
    );
  }
}

class Message extends StatelessWidget {
  const Message(this.text, {super.key, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: muted, fontSize: 15),
            ),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

class Errors extends StatelessWidget {
  const Errors(this.errors, {super.key});

  final Iterable<String> errors;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final error in errors)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: surface,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }
}

/// A rounded toggle. With an [icon], the label shows only while selected.
class Pill extends StatelessWidget {
  const Pill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final showLabel = icon == null || selected;
    final radius = BorderRadius.circular(22);
    return Semantics(
      button: true,
      selected: selected,
      label: showLabel ? null : label,
      child: Material(
        color: selected ? accent : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: selected ? accent : outline, width: 1.5),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Container(
            constraints: const BoxConstraints(minWidth: 56),
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null) Icon(icon, size: 20),
                if (icon != null && showLabel) const SizedBox(width: 8),
                if (showLabel)
                  Text(
                    label,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class KindBar extends StatelessWidget {
  const KindBar({
    super.key,
    required this.value,
    required this.onChanged,
    this.trailing,
  });

  final Kind value;
  final ValueChanged<Kind> onChanged;
  final Widget? trailing;

  static const _kinds = [
    (Kind.all, 'Media', Icons.video_library_outlined),
    (Kind.shows, 'Shows', Icons.tv),
    (Kind.movies, 'Movies', Icons.movie_outlined),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        children: [
          for (final (kind, label, icon) in _kinds)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Pill(
                label: label,
                icon: icon,
                selected: kind == value,
                onTap: () => onChanged(kind),
              ),
            ),
          const Spacer(),
          ?trailing,
        ],
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.subtitle, this.onTap});

  final String title;
  final String? subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
        child: Row(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: const TextStyle(fontSize: 12, color: muted),
                  ),
              ],
            ),
            if (onTap != null) ...[
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right),
            ],
          ],
        ),
      ),
    );
  }
}

/// A rounded remote image that falls back to the title. TMDB originals are
/// huge, so ask for a size close to what is drawn and decode no larger.
class Artwork extends StatelessWidget {
  const Artwork({
    super.key,
    required this.url,
    required this.title,
    required this.width,
    this.size = 'w342',
    this.radius = 12,
  });

  final String? url;
  final String title;
  final double width;
  final String size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final fallback = ColoredBox(
      color: surface,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: muted, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
    final url = this.url;
    final Widget child;
    if (url == null) {
      child = fallback;
    } else {
      final images = Images.of(context);
      child = Image(
        image: ResizeImage(
          CachedImage(
            url.replaceFirst('/t/p/original/', '/t/p/$size/'),
            images.store,
            images.client,
          ),
          width: (width * MediaQuery.devicePixelRatioOf(context)).round(),
        ),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        semanticLabel: title,
        errorBuilder: (_, _, _) => fallback,
        frameBuilder: (_, image, frame, cached) => cached
            ? image
            : ColoredBox(
                color: surface,
                child: AnimatedOpacity(
                  opacity: frame == null ? 0 : 1,
                  duration: const Duration(milliseconds: 200),
                  child: image,
                ),
              ),
      );
    }
    return ClipRRect(borderRadius: BorderRadius.circular(radius), child: child);
  }
}

/// Marks a poster as watched.
class _SeenMark extends StatelessWidget {
  const _SeenMark();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 24,
      height: 24,
      decoration: const BoxDecoration(
        color: accent,
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Colors.black45, blurRadius: 6)],
      ),
      child: const Icon(Icons.visibility, size: 14, semanticLabel: 'Watched'),
    );
  }
}

/// The white double-check that marks a poster.
class CheckBadge extends StatelessWidget {
  const CheckBadge(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      height: 22,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 6)],
      ),
      child: Icon(
        Icons.done_all,
        size: 16,
        color: accent,
        semanticLabel: label,
      ),
    );
  }
}

const _metaHeight = 36.0;

/// Poster with the kind icon and year below it, as tall as its width allows.
class PosterCard extends StatelessWidget {
  const PosterCard({
    super.key,
    required this.media,
    required this.width,
    required this.onTap,
    this.badge,
  });

  final Media media;
  final double width;
  final VoidCallback onTap;

  /// Label of the check badge; no badge when null.
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final seen = Watched.of(context).find(media);
    return SizedBox(
      width: width,
      child: Semantics(
        button: true,
        label: media.title,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: width,
                height: width * 1.5,
                child: Stack(
                  clipBehavior: Clip.none,
                  fit: StackFit.expand,
                  children: [
                    Artwork(
                      url: media.poster,
                      title: media.title,
                      width: width,
                    ),
                    if (seen?.played ?? false)
                      const Positioned(top: 6, right: 6, child: _SeenMark())
                    else if ((seen?.progress ?? 0) > 0 && media.isMovie)
                      Positioned(
                        left: 8,
                        right: 8,
                        bottom: 12,
                        child: LinearProgressIndicator(
                          value: seen!.progress,
                          minHeight: 4,
                          backgroundColor: Colors.black54,
                        ),
                      ),
                    if (badge != null)
                      Positioned(
                        bottom: -9,
                        left: (width - 36) / 2,
                        child: CheckBadge(badge!),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Icon(
                    media.isMovie ? Icons.movie_outlined : Icons.tv,
                    size: 15,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      media.meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PosterRail extends StatelessWidget {
  const PosterRail({
    super.key,
    required this.items,
    required this.onOpen,
    this.badge,
  });

  final List<Media> items;
  final void Function(Media) onOpen;
  final String? Function(Media)? badge;

  @override
  Widget build(BuildContext context) {
    const width = 122.0;
    return SizedBox(
      height: width * 1.5 + _metaHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, i) => PosterCard(
          media: items[i],
          width: width,
          badge: badge?.call(items[i]),
          onTap: () => onOpen(items[i]),
        ),
      ),
    );
  }
}

/// Three-across poster grid, scrolling behind the floating bar.
class PosterGrid extends StatelessWidget {
  const PosterGrid({
    super.key,
    required this.items,
    required this.onOpen,
    this.badge,
  });

  final List<Media> items;
  final void Function(Media) onOpen;
  final String? Function(Media)? badge;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - 32 - 20) / 3;
        return GridView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(
            16,
            12,
            16,
            MediaQuery.paddingOf(context).bottom + 16,
          ),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisExtent: width * 1.5 + _metaHeight,
            crossAxisSpacing: 10,
            mainAxisSpacing: 14,
          ),
          itemCount: items.length,
          itemBuilder: (context, i) => PosterCard(
            media: items[i],
            width: width,
            badge: badge?.call(items[i]),
            onTap: () => onOpen(items[i]),
          ),
        );
      },
    );
  }
}

/// The floating tab bar with its separate search button.
class FloatingNav extends StatelessWidget {
  const FloatingNav({super.key, required this.index, required this.onSelect});

  /// 0 to 3 are the bar's tabs, 4 is search.
  final int index;
  final ValueChanged<int> onSelect;

  static const tabs = [
    ('Home', Icons.home_outlined),
    ('Discover', Icons.auto_awesome_outlined),
    ('Library', Icons.checklist_rounded),
    ('Settings', Icons.settings_outlined),
  ];

  Widget _button(int i, String label, IconData icon) => IconButton(
    tooltip: label,
    isSelected: index == i,
    iconSize: 27,
    icon: Icon(icon, color: index == i ? accent : Colors.white),
    onPressed: () => onSelect(i),
  );

  @override
  Widget build(BuildContext context) {
    const decoration = BoxDecoration(
      color: surface,
      borderRadius: BorderRadius.all(Radius.circular(34)),
      boxShadow: [BoxShadow(color: Colors.black54, blurRadius: 18)],
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
        child: Row(
          children: [
            Expanded(
              child: Container(
                height: 62,
                decoration: decoration,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (final (i, (label, icon)) in tabs.indexed)
                      _button(i, label, icon),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 62,
              height: 62,
              decoration: decoration,
              child: _button(4, 'Search', Icons.search),
            ),
          ],
        ),
      ),
    );
  }
}
