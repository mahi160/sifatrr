import 'package:material_ui/material_ui.dart';

import 'images.dart';
import 'marks.dart';
import 'media.dart';
import 'theme.dart';

/// [Marks] for every poster below it.
class Marked extends InheritedNotifier<ValueNotifier<Marks>> {
  const Marked({super.key, required super.notifier, required super.child});

  static Marks of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Marked>()?.notifier?.value ??
      Marks.empty;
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
    this.decorative = false,
  });

  final String? url;
  final String title;
  final double width;
  final String size;
  final double radius;

  /// The title is written beside it, so it is not read out twice.
  final bool decorative;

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
    return ExcludeSemantics(
      excluding: decorative,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: child,
      ),
    );
  }
}

Color toneColor(Tone tone) => switch (tone) {
  Tone.good => good,
  Tone.busy => busy,
  Tone.wanted => wanted,
  Tone.quiet => muted,
};

/// A coloured dot and the word for it, so nothing rests on an icon or colour.
class StatusLabel extends StatelessWidget {
  const StatusLabel(this.status, {super.key, this.size = 11});

  final Status status;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = toneColor(status.tone);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            status.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: size,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

/// The one meaning of a tick: watched.
class WatchedMark extends StatelessWidget {
  const WatchedMark({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: accent,
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Colors.black45, blurRadius: 6)],
      ),
      child: Icon(
        Icons.check_rounded,
        size: size * 0.7,
        color: Colors.white,
        semanticLabel: 'Watched',
      ),
    );
  }
}

/// Room under a poster for its two text lines, which grow with the system font.
double _metaHeight(BuildContext context) {
  final text = MediaQuery.textScalerOf(context);
  return 12 + (text.scale(12) + text.scale(11)) * 1.7;
}

/// Poster with the year and status below it, as tall as its width allows.
class PosterCard extends StatelessWidget {
  const PosterCard({
    super.key,
    required this.media,
    required this.width,
    required this.onTap,
  });

  final Media media;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final marks = Marked.of(context);
    final seen = marks.watched.find(media);
    final status = marks.statusOf(media);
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
                  fit: StackFit.expand,
                  children: [
                    Artwork(
                      url: media.poster,
                      title: media.title,
                      width: width,
                      decorative: true,
                    ),
                    if (seen?.played ?? false)
                      const Positioned(top: 6, right: 6, child: WatchedMark())
                    else if ((seen?.progress ?? 0) > 0 && media.isMovie)
                      Positioned(
                        left: 8,
                        right: 8,
                        bottom: 8,
                        child: LinearProgressIndicator(
                          value: seen!.progress,
                          minHeight: 4,
                          backgroundColor: Colors.black54,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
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
              if (status != null) StatusLabel(status),
            ],
          ),
        ),
      ),
    );
  }
}

class PosterRail extends StatelessWidget {
  const PosterRail({super.key, required this.items, required this.onOpen});

  final List<Media> items;
  final void Function(Media) onOpen;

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
    this.header,
  });

  final List<Media> items;
  final void Function(Media) onOpen;

  /// Scrolls away with the grid.
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - 32 - 20) / 3;
        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            if (header != null) SliverToBoxAdapter(child: header),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                MediaQuery.paddingOf(context).bottom + 16,
              ),
              sliver: SliverGrid.builder(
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
                  onTap: () => onOpen(items[i]),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
