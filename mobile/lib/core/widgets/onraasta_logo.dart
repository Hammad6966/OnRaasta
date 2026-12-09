import 'package:flutter/material.dart';

class OnRaastaLogo extends StatelessWidget {
  const OnRaastaLogo({super.key, this.size = 40});

  static const _asset = 'assets/branding/onraasta_logo.png';

  final double size;

  @override
  Widget build(BuildContext context) {
    final pixels = (size * MediaQuery.devicePixelRatioOf(context))
        .ceil()
        .clamp(1, 1024)
        .toInt();
    return Image.asset(
      _asset,
      width: size,
      height: size,
      fit: BoxFit.contain,
      cacheWidth: pixels,
      cacheHeight: pixels,
      excludeFromSemantics: true,
    );
  }
}
