import 'package:flutter/material.dart';

import 'app_colors.dart';

class UiMetrics {
  UiMetrics._();

  static const gutter = 20.0;
  static const section = 24.0;
  static const radius = 22.0;
  static const controlHeight = 54.0;
  static const pageWidth = 680.0;
}

ThemeData buildOnRaastaTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final ink = dark ? AppColors.darkTextPrimary : AppColors.lightTextPrimary;
  final muted =
      dark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary;
  final canvas = dark ? AppColors.darkBg : AppColors.lightBg;
  final surface = dark ? AppColors.darkSurface : AppColors.lightSurface;
  final outline = dark ? AppColors.darkBorder : AppColors.lightBorder;
  final link = dark ? AppColors.darkLink : AppColors.lightPrimary;
  final error = dark ? AppColors.darkError : AppColors.lightError;
  final colors = ColorScheme.fromSeed(
          seedColor: AppColors.darkPrimary, brightness: brightness)
      .copyWith(
    primary: link,
    onPrimary: dark ? AppColors.darkBg : Colors.white,
    secondary: dark ? AppColors.darkAccent : AppColors.orangeInk,
    secondaryContainer:
        dark ? AppColors.darkSurfaceVariant : AppColors.lightOrangeCard,
    primaryContainer:
        dark ? AppColors.darkSurfaceVariant : AppColors.lightBlueCard,
    surface: surface,
    onSurface: ink,
    onSurfaceVariant: muted,
    surfaceContainerLow: surface,
    surfaceContainerHighest:
        dark ? AppColors.darkSurfaceVariant : AppColors.lightSurfaceVariant,
    outline: outline,
    outlineVariant: outline,
    error: error,
  );
  final base = ThemeData(
      useMaterial3: true, colorScheme: colors, brightness: brightness);
  final text = base.textTheme.apply(bodyColor: ink, displayColor: ink).copyWith(
        headlineLarge: TextStyle(
            fontSize: 28,
            height: 1.15,
            fontWeight: FontWeight.w800,
            color: ink),
        headlineMedium: TextStyle(
            fontSize: 26, height: 1.2, fontWeight: FontWeight.w700, color: ink),
        headlineSmall: TextStyle(
            fontSize: 22, height: 1.2, fontWeight: FontWeight.w700, color: ink),
        titleLarge: TextStyle(
            fontSize: 19,
            height: 1.25,
            fontWeight: FontWeight.w700,
            color: ink),
        titleMedium: TextStyle(
            fontSize: 18, height: 1.3, fontWeight: FontWeight.w700, color: ink),
        bodyMedium: TextStyle(fontSize: 15, height: 1.45, color: ink),
        bodySmall: TextStyle(fontSize: 14, height: 1.4, color: muted),
      );
  final corners = BorderRadius.circular(UiMetrics.radius);
  final shape = RoundedRectangleBorder(borderRadius: corners);
  OutlineInputBorder fieldBorder(Color color, [double width = 1]) =>
      OutlineInputBorder(
          borderRadius: corners,
          borderSide: BorderSide(color: color, width: width));
  final actionText = text.labelLarge
      ?.copyWith(fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: 0);
  const hitArea = Size(48, UiMetrics.controlHeight);

  return base.copyWith(
    scaffoldBackgroundColor: canvas,
    textTheme: text,
    appBarTheme: AppBarTheme(
        backgroundColor: canvas,
        foregroundColor: ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: text.titleLarge),
    cardTheme: CardThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: const EdgeInsets.symmetric(vertical: 4),
        shape: RoundedRectangleBorder(
            borderRadius: corners, side: BorderSide(color: outline))),
    inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        border: fieldBorder(outline),
        enabledBorder: fieldBorder(outline),
        focusedBorder: fieldBorder(link, 2),
        errorBorder: fieldBorder(error),
        focusedErrorBorder: fieldBorder(error, 2),
        labelStyle: text.bodyMedium?.copyWith(color: muted),
        hintStyle: text.bodyMedium?.copyWith(color: muted),
        errorMaxLines: 3,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 15)),
    elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.darkPrimary,
            foregroundColor: Colors.white,
            disabledBackgroundColor: outline,
            disabledForegroundColor: muted,
            elevation: 0,
            minimumSize: hitArea,
            shape: shape,
            textStyle: actionText)),
    filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
            backgroundColor: AppColors.darkPrimary,
            foregroundColor: Colors.white,
            minimumSize: hitArea,
            shape: shape,
            textStyle: actionText)),
    outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
            foregroundColor: ink,
            side: BorderSide(color: outline),
            minimumSize: hitArea,
            shape: shape,
            textStyle: actionText)),
    textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
            foregroundColor: link,
            minimumSize: hitArea,
            textStyle: actionText)),
    navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        height: 68,
        elevation: 0,
        indicatorColor: link.withValues(alpha: .17),
        iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
            color: states.contains(WidgetState.selected) ? link : muted)),
        labelTextStyle: WidgetStateProperty.resolveWith((states) =>
            text.labelMedium?.copyWith(
                color: states.contains(WidgetState.selected) ? ink : muted,
                fontWeight: FontWeight.w600))),
    dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: text.titleLarge,
        shape: shape),
    bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(26)))),
    snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor:
            dark ? AppColors.darkSurfaceVariant : AppColors.lightTextPrimary,
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
        shape: shape),
    progressIndicatorTheme:
        ProgressIndicatorThemeData(color: link, linearTrackColor: outline),
    dividerColor: outline,
    iconTheme: IconThemeData(color: muted),
  );
}
