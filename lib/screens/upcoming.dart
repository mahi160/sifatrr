import 'package:material_ui/material_ui.dart';

import '../media.dart';
import '../settings.dart';
import '../widgets.dart';

typedef Upcoming = ({
  Media media,
  DateTime day,
  String detail,
  bool downloaded,
});

typedef _Result = ({List<Upcoming> items, List<String> errors});

const _daysAhead = 30;

DateTime _dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

Future<List<Upcoming>> _episodes(Services s, Map<String, String> range) async {
  final data = await s.sonarr.get('calendar', {
    ...range,
    'includeSeries': 'true',
  }) as List;
  return [
    for (final e in data)
      if (e['airDateUtc'] != null && e['series'] != null)
        (
          media: Media(e['series'] as Map<String, dynamic>, isMovie: false),
          day: _dayOf(DateTime.parse(e['airDateUtc'] as String).toLocal()),
          detail:
              'S${'${e['seasonNumber']}'.padLeft(2, '0')}'
              'E${'${e['episodeNumber']}'.padLeft(2, '0')}  '
              '${e['title'] ?? ''}',
          downloaded: e['hasFile'] == true,
        ),
  ];
}

Future<List<Upcoming>> _movies(
  Services s,
  Map<String, String> range,
  DateTime from,
  DateTime to,
) async {
  final data = await s.radarr.get('calendar', range) as List;
  const releases = {
    'inCinemas': 'In cinemas',
    'digitalRelease': 'Digital release',
    'physicalRelease': 'Disc release',
  };
  final items = <Upcoming>[];
  for (final movie in data.cast<Map<String, dynamic>>()) {
    for (final MapEntry(:key, value: label) in releases.entries) {
      final value = movie[key] as String?;
      if (value == null) continue;
      // Release dates are calendar days; converting time zones would shift them.
      final day = DateTime.parse(value.substring(0, 10));
      if (day.isBefore(from) || day.isAfter(to)) continue;
      items.add((
        media: Media(movie, isMovie: true),
        day: day,
        detail: label,
        downloaded: movie['hasFile'] == true,
      ));
    }
  }
  return items;
}

class UpcomingScreen extends StatelessWidget {
  const UpcomingScreen({
    super.key,
    required this.services,
    required this.now,
    required this.onOpen,
  });

  final Services services;
  final DateTime Function() now;
  final void Function(Media media) onOpen;

  Future<_Result> _load() async {
    final from = _dayOf(now());
    final to = DateTime(from.year, from.month, from.day + _daysAhead);
    final range = {
      'start': from.toUtc().toIso8601String(),
      'end': to.toUtc().toIso8601String(),
    };
    final errors = <String>[];
    // One server being down must not hide the other one's calendar.
    Future<List<Upcoming>> guard(Future<List<Upcoming>> request) =>
        request.catchError((Object e) {
          errors.add('$e');
          return <Upcoming>[];
        });
    final results = await Future.wait([
      if (services.sonarr.configured) guard(_episodes(services, range)),
      if (services.radarr.configured) guard(_movies(services, range, from, to)),
    ]);
    final items = results.expand((r) => r).toList()
      ..sort((a, b) => a.day.compareTo(b.day));
    return (items: items, errors: errors);
  }

  String _label(DateTime day) {
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final today = _dayOf(now());
    if (day == today) return 'Today';
    if (day == DateTime(today.year, today.month, today.day + 1)) {
      return 'Tomorrow';
    }
    return '${weekdays[day.weekday - 1]} ${day.day} ${months[day.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Loader<_Result>(
      load: _load,
      builder: (context, result) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(12),
        children: [
          for (final error in result.errors)
            Text(error, style: TextStyle(color: theme.colorScheme.error)),
          if (result.items.isEmpty && result.errors.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'Nothing in the next 30 days.',
                textAlign: TextAlign.center,
              ),
            ),
          for (final (i, item) in result.items.indexed) ...[
            if (i == 0 || result.items[i - 1].day != item.day)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
                child: Text(
                  _label(item.day),
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: SizedBox(
                width: 40,
                height: 56,
                child: Poster(url: item.media.poster, title: item.media.title),
              ),
              title: Text(item.media.title),
              subtitle: Text(item.detail),
              trailing: item.downloaded
                  ? const Icon(Icons.check_circle, semanticLabel: 'Downloaded')
                  : null,
              onTap: () => onOpen(item.media),
            ),
          ],
        ],
      ),
    );
  }
}
