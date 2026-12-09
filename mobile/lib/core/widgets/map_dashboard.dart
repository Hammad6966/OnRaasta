import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/onraasta_theme.dart';

class MapHero extends StatelessWidget {
  const MapHero({
    super.key,
    required this.map,
    required this.height,
    required this.controls,
  });

  static const sheetOverlap = 16.0;
  static const attributionPadding = 28.0;

  final Widget map;
  final double height;
  final Widget controls;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            map,
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                minimum: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: controls,
              ),
            ),
          ],
        ),
      );
}

class MapSurface extends StatelessWidget {
  const MapSurface({super.key, required this.child, this.rounded = true});

  final Widget child;
  final bool rounded;

  @override
  Widget build(BuildContext context) => Material(
        color: Theme.of(context).colorScheme.surface,
        elevation: 2,
        shadowColor: Colors.black.withValues(alpha: .22),
        borderRadius: BorderRadius.circular(rounded ? 24 : 16),
        clipBehavior: Clip.antiAlias,
        child: child,
      );
}

class MapActionSheet extends StatelessWidget {
  const MapActionSheet({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Transform.translate(
        offset: const Offset(0, -MapHero.sheetOverlap),
        child: Material(
          color: Theme.of(context).colorScheme.surface,
          elevation: 3,
          shadowColor: Colors.black.withValues(alpha: .20),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: UiMetrics.pageWidth),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
          ),
        ),
      );
}

enum DashboardActionTone { primary, blue, orange }

class DashboardAction extends StatelessWidget {
  const DashboardAction({
    super.key,
    required this.title,
    required this.icon,
    required this.onTap,
    this.description,
    this.tone = DashboardActionTone.blue,
  });

  final String title;
  final IconData icon;
  final VoidCallback onTap;
  final String? description;
  final DashboardActionTone tone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (background, foreground) = switch (tone) {
      DashboardActionTone.primary => (AppColors.deepBlue, Colors.white),
      DashboardActionTone.blue => (colors.primaryContainer, colors.primary),
      DashboardActionTone.orange => (
          colors.secondaryContainer,
          colors.secondary
        ),
    };
    final primary = tone == DashboardActionTone.primary;
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(UiMetrics.radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.all(primary ? 20 : 16),
          child: Row(
            children: [
              Icon(icon, size: primary ? 36 : 26, color: foreground),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: theme.textTheme.titleLarge?.copyWith(
                            color: primary ? foreground : colors.onSurface)),
                    if (description case final text?) ...[
                      const SizedBox(height: 4),
                      Text(text,
                          style: theme.textTheme.bodyMedium?.copyWith(
                              color: primary
                                  ? Colors.white
                                  : colors.onSurfaceVariant)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.arrow_forward_rounded, color: foreground),
            ],
          ),
        ),
      ),
    );
  }
}
