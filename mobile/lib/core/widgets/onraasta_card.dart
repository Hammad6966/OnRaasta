import 'package:flutter/material.dart';
import '../theme/onraasta_theme.dart';

class OnRaastaCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;
  final Color? borderColor;
  final Color? color;
  final bool showShadow;

  const OnRaastaCard({
    super.key,
    required this.child,
    this.padding,
    this.onTap,
    this.borderColor,
    this.color,
    this.showShadow = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final content = Padding(
        padding: padding ?? const EdgeInsets.all(UiMetrics.gutter),
        child: child);
    return Card(
      color: color,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      elevation: showShadow ? 2 : 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(UiMetrics.radius),
          side: BorderSide(color: borderColor ?? colors.outlineVariant)),
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
  }
}
