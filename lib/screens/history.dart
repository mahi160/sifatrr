import 'package:material_ui/material_ui.dart';

import '../data.dart';
import '../jellyfin.dart';
import '../media.dart';
import '../theme.dart';
import '../widgets.dart';
import 'watching.dart';

enum _Period { month, year, ever }

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// What you have watched on Jellyfin, and how much of it.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({
    super.key,
    required this.services,
    required this.onOpen,
  });

  final Services services;
  final void Function(Media) onOpen;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  _Period _period = _Period.month;

  Services get services => widget.services;

  bool _within(DateTime? at, DateTime now) => switch (_period) {
    _Period.ever => true,
    _Period.year => at != null && at.year == now.year,
    _Period.month => at != null && at.year == now.year && at.month == now.month,
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('History')),
      body: Synced(
        resources: [services.history, services.watched, ...services.libraries],
        builder: _content,
      ),
    );
  }

  Widget _content(BuildContext context, List<String> errors) {
    final all = services.history.data ?? const <JellyItem>[];
    final now = services.now();
    final counted = [
      for (final item in all)
        if (_within(item.lastPlayed, now)) item,
    ];
    final films = counted.where((i) => i.isMovie).length;
    final hours = counted.fold(Duration.zero, (t, i) => t + i.runtime).inHours;
    // The list itself is only the latest; the numbers count everything.
    final recent = all.where((i) => i.lastPlayed != null).take(200).toList();
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + 16,
      ),
      itemCount: recent.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Errors(errors),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (label, value) in const [
                      ('This month', _Period.month),
                      ('This year', _Period.year),
                      ('All time', _Period.ever),
                    ])
                      Pill(
                        label: label,
                        selected: _period == value,
                        onTap: () => setState(() => _period = value),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    _number(films, 'Movies'),
                    _number(counted.length - films, 'Episodes'),
                    _number(hours, 'Hours'),
                  ],
                ),
              ),
              _note(
                'Estimates from what Jellyfin marks played in this period, at '
                'full runtime. A replay is not counted again, and undated '
                'items count only in All time.',
              ),
              _chart(all, now),
              _note('The chart is always the last six months.'),
              if (recent.isEmpty && services.history.data != null)
                const Message('Nothing watched yet.'),
              if (recent.isNotEmpty)
                _note(
                  'Below: the latest ${recent.length} dated items, whichever '
                  'period is chosen.',
                ),
            ],
          );
        }
        final item = recent[i - 1];
        final day = dayOf(item.lastPlayed!);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (i == 1 || dayOf(recent[i - 2].lastPlayed!) != day)
              SectionHeader(_label(day, now)),
            _row(item),
          ],
        );
      },
    );
  }

  static String _label(DateTime day, DateTime now) {
    final today = dayOf(now);
    if (day == DateTime(today.year, today.month, today.day - 1)) {
      return 'Yesterday';
    }
    return dayLabel(day, now);
  }

  Widget _number(int value, String label) => Expanded(
    child: Semantics(
      container: true,
      label: '$label: $value',
      excludeSemantics: true,
      child: Column(
        children: [
          Text(
            '$value',
            style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
          ),
          Text(label, style: const TextStyle(color: muted, fontSize: 12)),
        ],
      ),
    ),
  );

  static Widget _note(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: Text(text, style: const TextStyle(color: muted, fontSize: 12)),
  );

  /// Hours watched in each of the last six months.
  Widget _chart(List<JellyItem> all, DateTime now) {
    final months = [
      for (var back = 5; back >= 0; back--)
        DateTime(now.year, now.month - back),
    ];
    final watched = <(int, int), Duration>{};
    for (final item in all) {
      if (item.lastPlayed case final at?) {
        final month = (at.year, at.month);
        watched[month] = (watched[month] ?? Duration.zero) + item.runtime;
      }
    }
    final hours = [
      for (final month in months)
        (watched[(month.year, month.month)] ?? Duration.zero).inMinutes / 60,
    ];
    final most = hours.fold(0.0, (a, b) => a > b ? a : b);
    if (most == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
      child: Semantics(
        label: 'Estimated hours per month',
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final (i, month) in months.indexed)
              Expanded(
                child: Column(
                  children: [
                    Text(
                      '${hours[i].round()}h',
                      style: const TextStyle(color: muted, fontSize: 11),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      width: 28,
                      height: 3 + 70 * hours[i] / most,
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _months[month.month - 1],
                      style: const TextStyle(fontSize: 11),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _row(JellyItem item) {
    final media = services.mediaFor(item);
    return ListTile(
      leading: SizedBox(
        width: 40,
        height: 58,
        child: Artwork(
          url: media?.poster,
          title: item.title,
          decorative: true,
          width: 40,
          radius: 8,
        ),
      ),
      title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        item.detail,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: muted, fontSize: 12),
      ),
      onTap: () => media != null
          ? widget.onOpen(media)
          : openInJellyfin(context, services, item.id),
    );
  }
}
