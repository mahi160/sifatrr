import 'package:material_ui/material_ui.dart';

import 'images.dart';
import 'jellyfin.dart';
import 'media.dart';
import 'theme.dart';

/// What has been watched, for every poster below it.
class Watched extends InheritedNotifier<ValueNotifier<WatchIndex>> {
  const Watched({super.key, required super.notifier, required super.child});

  static WatchIndex of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Watched>()?.notifier?.value ??
      WatchIndex.empty;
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

/// Room under a poster for its text line, which grows with the system font.
double _metaHeight(BuildContext context) =>
    14 + MediaQuery.textScalerOf(context).scale(12) * 1.8;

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
      height: width * 1.5 + _metaHeight(context),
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
            mainAxisExtent: width * 1.5 + _metaHeight(context),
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
