import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:onraasta/core/theme/dark_theme.dart';
import 'package:onraasta/core/theme/light_theme.dart';
import 'package:onraasta/features/auth/login_screen.dart';
import 'package:onraasta/features/user/obd_panel_screen.dart';

void main() {
  Future<void> open(WidgetTester tester, Widget screen, ThemeData theme) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.6)),
          child: child!,
        ),
        home: screen,
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets('login remains scrollable with large text and keyboard',
      (tester) async {
    await open(tester, const LoginScreen(), darkTheme);
    final fields = find.byType(TextFormField);
    await tester.ensureVisible(fields.last);
    await tester.tap(fields.last);
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Show password'));
    await tester.tap(find.byTooltip('Show password'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Hide password'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disconnected OBD reads as unavailable in narrow light layout',
      (tester) async {
    await open(tester, const ObdPanelScreen(), lightTheme);
    expect(find.text('Disconnected'), findsOneWidget);
    expect(find.text('SIMULATED — no vehicle connected'), findsNothing);
    await tester.scrollUntilVisible(find.text('Read stored codes'), 120);
    await tester.pumpAndSettle();
    final read = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, 'Read stored codes'));
    expect(read.onPressed, isNull);
    expect(tester.takeException(), isNull);
  });
}
