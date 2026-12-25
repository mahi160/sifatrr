import 'package:material_ui/material_ui.dart';

import 'data.dart';
import 'posters.dart';
import 'theme.dart';
import 'updater.dart';

export 'posters.dart';
export 'states.dart';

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

  static const width = 230.0;

  /// The still plus two lines, which grow with the system font.
  static double heightFor(BuildContext context) {
    final text = MediaQuery.textScalerOf(context);
    return 138 + (text.scale(13) + text.scale(12)) * 1.85;
  }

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
          Expanded(
            // Large fonts can make the pills wider than the screen.
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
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
                ],
              ),
            ),
          ),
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
            Flexible(
              child: Column(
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
