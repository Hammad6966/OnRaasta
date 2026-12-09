import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

class SkillChip extends StatelessWidget {
  final String label;
  final bool isVerified;

  const SkillChip({super.key, required this.label, this.isVerified = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final color = isVerified
        ? (dark ? AppColors.darkSuccess : AppColors.lightSuccess)
        : (dark ? AppColors.darkWarning : AppColors.lightWarning);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isVerified ? Icons.verified_rounded : Icons.schedule_rounded,
            size: 14,
            color: color,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}
