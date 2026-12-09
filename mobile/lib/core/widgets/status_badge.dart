import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

class StatusBadge extends StatelessWidget {
  final String status;

  const StatusBadge({super.key, required this.status});

  String get _label => status
      .replaceAll('_', ' ')
      .split(' ')
      .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final color = switch (status.toLowerCase()) {
      'pending' ||
      'disputed' =>
        dark ? AppColors.darkWarning : AppColors.lightWarning,
      'bidding' || 'en_route' || 'in_progress' => theme.colorScheme.primary,
      'accepted' ||
      'arrived' ||
      'completed' =>
        dark ? AppColors.darkSuccess : AppColors.lightSuccess,
      'cancelled' || 'rejected' => theme.colorScheme.error,
      'expired' || 'declined' || _ => theme.colorScheme.onSurfaceVariant,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        _label,
        style: theme.textTheme.labelMedium
            ?.copyWith(fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}
