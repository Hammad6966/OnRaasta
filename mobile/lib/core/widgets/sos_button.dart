import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

class SosButton extends StatelessWidget {
  const SosButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
            backgroundColor: AppColors.lightError,
            foregroundColor: Colors.white),
        icon: const Icon(Icons.emergency_outlined, size: 20),
        label: const Text('SOS'),
      );
}
