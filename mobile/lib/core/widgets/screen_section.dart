import 'package:flutter/material.dart';

import '../theme/onraasta_theme.dart';

class SectionHeading extends StatelessWidget {
  const SectionHeading(this.title, {super.key, this.description, this.action});

  final String title;
  final String? description;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final typography = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(
              header: true, child: Text(title, style: typography.titleLarge)),
          if (description case final value?) ...[
            const SizedBox(height: 4),
            Text(value, style: typography.bodySmall),
          ],
        ])),
        if (action case final widget?) widget,
      ],
    );
  }
}

class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.tint});

  final IconData icon;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final color = tint ?? Theme.of(context).colorScheme.primary;
    return DecoratedBox(
      decoration: BoxDecoration(
          color: color.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(10)),
      child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(icon, size: 20, color: color)),
    );
  }
}

class ScreenNotice extends StatelessWidget {
  const ScreenNotice(
      {super.key,
      required this.icon,
      required this.message,
      this.error = false});

  final IconData icon;
  final String message;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = error ? theme.colorScheme.error : theme.colorScheme.primary;
    return Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.all(UiMetrics.gutter),
          decoration: BoxDecoration(
              color: color.withValues(alpha: .09),
              borderRadius: BorderRadius.circular(UiMetrics.radius)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 10),
            Expanded(child: Text(message, style: theme.textTheme.bodyMedium)),
          ]),
        ));
  }
}
