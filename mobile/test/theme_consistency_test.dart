import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:onraasta/core/theme/dark_theme.dart';
import 'package:onraasta/core/theme/light_theme.dart';
import 'package:onraasta/core/theme/onraasta_map_style.dart';
import 'package:onraasta/core/theme/onraasta_theme.dart';
import 'package:onraasta/core/widgets/profile_edit_dialog.dart';
import 'package:onraasta/features/auth/otp_screen.dart';
import 'package:onraasta/features/user/job_history_screen.dart';
import 'package:onraasta/models/registration_challenge.dart';
import 'package:onraasta/providers/theme_provider.dart';

import 'history_test.dart' show Histories;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      if (utf8.decode(message!.buffer.asUint8List()) == 'AssetManifest.bin') {
        return const StandardMessageCodec().encodeMessage({
          for (final name in [
            'DMSans-Regular.ttf',
            'DMSans-Medium.ttf',
            'DMSans-SemiBold.ttf',
            'DMSans-Bold.ttf',
            'Syne-Bold.ttf',
            'Syne-SemiBold.ttf',
          ])
            name: [
              {'asset': name}
            ]
        });
      }
      return ByteData(0);
    });
  });
  tearDown(() => messenger.setMockMessageHandler('flutter/assets', null));

  test('fresh installs use light and saved dark or system settings survive',
      () async {
    for (final (saved, mode) in [
      (null, ThemeMode.light),
      ('dark', ThemeMode.dark),
      ('system', ThemeMode.system),
    ]) {
      FlutterSecureStorage.setMockInitialValues(
          {if (saved != null) 'theme_mode': saved});
      final notifier = await ThemeNotifier.create(const FlutterSecureStorage());
      expect(notifier.state, mode);
      notifier.dispose();
    }
  });

  test('light surfaces and action colors match the OnRaasta palette', () {
    final colors = lightTheme.colorScheme;
    expect(lightTheme.scaffoldBackgroundColor, const Color(0xFFFFFFFF));
    expect(colors.surfaceContainer, const Color(0xFFF8FAFC));
    expect(colors.primary, const Color(0xFF2563EB));
    expect(colors.primaryContainer, const Color(0xFFEAF1FF));
    expect(colors.secondaryContainer, const Color(0xFFFFF0E2));
    expect(colors.onSurface, const Color(0xFF0F172A));
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    final theme = mode == ThemeMode.light ? lightTheme : darkTheme;
    Widget app(Widget screen) => MaterialApp(
          theme: lightTheme,
          darkTheme: darkTheme,
          themeMode: mode,
          home: screen,
        );

    testWidgets('history and profile dialogs use the $mode palette',
        (tester) async {
      await tester.pumpWidget(app(JobHistoryScreen(service: Histories())));
      await tester.pumpAndSettle();
      final page = tester.element(find.byType(JobHistoryScreen));
      expect(Theme.of(page).scaffoldBackgroundColor,
          theme.scaffoldBackgroundColor);
      expect(tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
          isNull);
      final card = find
          .ancestor(
              of: find.text('Actual saved repair'),
              matching: find.byType(Container))
          .evaluate()
          .where((e) => (e.widget as Container).decoration is BoxDecoration);
      expect(
          card.map((e) =>
              ((e.widget as Container).decoration as BoxDecoration).color),
          contains(theme.colorScheme.surfaceContainer));
      editProfileFields(page,
          title: 'Edit profile',
          values: {'Name': 'Driver'},
          save: (_) async => 'Example validation error');
      await tester.pumpAndSettle();
      final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
      expect(dialog.backgroundColor ?? theme.dialogTheme.backgroundColor,
          theme.colorScheme.surface);
      expect(
          Theme.of(tester.element(find.byType(TextField)))
              .inputDecorationTheme
              .fillColor,
          theme.colorScheme.surfaceContainer);
    });

    testWidgets('OTP input, system bars and map styling follow $mode',
        (tester) async {
      final now = DateTime.now();
      final demo = mode == ThemeMode.light;
      await tester.pumpWidget(app(OtpScreen(
        phone: '3000000000',
        challenge: RegistrationChallenge(
          token: 'fixture',
          expiresAt: now.add(const Duration(minutes: 5)),
          resendAt: now,
          localOnly: false,
          isDemo: demo,
        ),
      )));
      await tester.pump();
      expect(find.byType(TextField), findsNWidgets(demo ? 5 : 6));
      expect(
          find.text(demo
              ? 'Enter the 5-digit demo code. No SMS is sent.'
              : 'Enter the 6-digit code requested for'),
          findsOneWidget);
      final otp = tester.element(find.byType(OtpScreen));
      expect(
          tester.widget<TextField>(find.byType(TextField).first).style?.color,
          theme.colorScheme.onSurface);
      final overlays = onRaastaSystemUi(theme);
      expect(overlays.statusBarIconBrightness,
          mode == ThemeMode.light ? Brightness.dark : Brightness.light);
      expect(overlays.systemNavigationBarIconBrightness,
          overlays.statusBarIconBrightness);
      expect(overlays.systemNavigationBarColor, theme.colorScheme.surface);
      expect(
          onRaastaMapStyle(otp), mode == ThemeMode.light ? isNull : isNotEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
}
