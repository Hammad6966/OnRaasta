import 'package:flutter/material.dart';
import '../theme/onraasta_theme.dart';

class OnRaastaButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;
  final bool isDisabled;
  final bool isPrimary;
  final bool isFullWidth;
  final IconData? icon;

  const OnRaastaButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.isDisabled = false,
    this.isPrimary = true,
    this.isFullWidth = true,
    this.icon,
  });

  VoidCallback? get _effectiveOnPressed =>
      (isLoading || isDisabled) ? null : onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final child = isLoading
        ? SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(
              semanticsLabel: '$label in progress',
              strokeWidth: 2,
              color: colors.primary,
            ),
          )
        : Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              if (icon case final value?) Icon(value, size: 20),
              Text(label, textAlign: TextAlign.center),
            ],
          );
    final button = isPrimary
        ? ElevatedButton(onPressed: _effectiveOnPressed, child: child)
        : OutlinedButton(onPressed: _effectiveOnPressed, child: child);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: UiMetrics.controlHeight),
      child:
          SizedBox(width: isFullWidth ? double.infinity : null, child: button),
    );
  }
}
