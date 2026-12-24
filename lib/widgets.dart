import 'package:material_ui/material_ui.dart';

/// Loading, error and pull-to-refresh around one request.
/// [builder] must return a scrollable.
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder});

  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data) builder;

  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  late Future<T> _future = widget.load();

  Future<void> _reload() async {
    final next = widget.load();
    setState(() {
      _future = next;
    });
    try {
      await next;
    } catch (_) {
      // Shown by the FutureBuilder.
    }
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
              onPressed: _reload,
              child: const Text('Try again'),
            ),
          );
        }
        final data = snapshot.data;
        if (data == null) {
          return const Center(child: CircularProgressIndicator());
        }
        return RefreshIndicator(
          onRefresh: _reload,
          child: widget.builder(context, data),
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
            Text(text, textAlign: TextAlign.center),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

class Poster extends StatelessWidget {
  const Poster({super.key, required this.url, required this.title});

  final String? url;
  final String title;

  @override
  Widget build(BuildContext context) {
    final fallback = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.movie_outlined)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: url == null
          ? fallback
          : Image.network(
              url!,
              fit: BoxFit.cover,
              semanticLabel: title,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

class PosterGrid extends StatelessWidget {
  const PosterGrid({super.key, required this.itemCount, required this.item});

  final int itemCount;
  final ({String title, String? poster, String? subtitle, VoidCallback onTap})
  Function(int index)
  item;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 140,
        childAspectRatio: 0.52,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemCount: itemCount,
      itemBuilder: (context, index) {
        final entry = item(index);
        final small = Theme.of(context).textTheme.bodySmall!;
        return InkWell(
          onTap: entry.onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Poster(url: entry.poster, title: entry.title),
              ),
              const SizedBox(height: 4),
              Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                entry.subtitle ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: small.copyWith(color: small.color?.withAlpha(160)),
              ),
            ],
          ),
        );
      },
    );
  }
}

class KindToggle extends StatelessWidget {
  const KindToggle({super.key, required this.movies, required this.onChanged});

  final bool movies;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SegmentedButton<bool>(
      segments: const [
        ButtonSegment(value: false, label: Text('Shows')),
        ButtonSegment(value: true, label: Text('Movies')),
      ],
      selected: {movies},
      onSelectionChanged: (value) => onChanged(value.first),
    );
  }
}
