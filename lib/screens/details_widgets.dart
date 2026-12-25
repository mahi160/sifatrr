import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../extras.dart';
import '../theme.dart';
import '../widgets.dart';

/// The poster, blurred and faded into the page.
class Backdrop extends StatelessWidget {
  const Backdrop({super.key, required this.url});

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

class InLibraryBadge extends StatelessWidget {
  const InLibraryBadge({super.key});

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
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'IN LIBRARY',
                style: TextStyle(
                  color: background,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class RatingBadge extends StatelessWidget {
  const RatingBadge(this.rating, {super.key});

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

class FactTag extends StatelessWidget {
  const FactTag(this.text, {super.key});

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

class CastRail extends StatelessWidget {
  const CastRail(this.cast, {super.key});

  final List<Person> cast;

  @override
  Widget build(BuildContext context) {
    final text = MediaQuery.textScalerOf(context);
    return SizedBox(
      height: 82 + (text.scale(12) + text.scale(11)) * 1.7,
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
                    title: person.name.characters.take(1).string,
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

class ProviderRail extends StatelessWidget {
  const ProviderRail(this.providers, {super.key});

  final List<Provider> providers;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 62 + MediaQuery.textScalerOf(context).scale(11) * 2,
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

class AboutTable extends StatelessWidget {
  const AboutTable(this.rows, {super.key});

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
