import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:onraasta/features/user/safety_screen.dart';
import 'package:onraasta/providers/auth_provider.dart';
import 'package:onraasta/providers/safety_controller.dart';
import 'package:onraasta/services/auth_service.dart';
import 'package:onraasta/services/foreground_location.dart';
import 'package:onraasta/services/safety_service.dart';

import 'presence_fixtures.dart';

class _Session extends AuthService {
  _Session() : super.forTesting(Dio()) {
    role = 'user';
    status = SessionStatus.authenticated;
  }
  int generation = 0;
  @override
  int get epoch => generation;

  void end() {
    generation++;
    status = SessionStatus.signedOut;
    role = null;
    notifyListeners();
  }
}

class _SafetyApi extends SafetyService {
  final requests = <String>[];
  final uploaded = <GpsPoint>[];
  bool failFirstSos = true;
  SosAlert? active;

  @override
  Future<SosAlert> record(String requestId, GpsPoint? point,
      {String? jobId}) async {
    requests.add(requestId);
    expect(point, isNull);
    if (failFirstSos) {
      failFirstSos = false;
      throw StateError('Unacknowledged SOS');
    }
    return active = SosAlert.fromJson({
      '_id': 'fixture-alert',
      'status': 'active',
      'createdAt': DateTime.now().toIso8601String(),
      'locationUnavailable': true,
    });
  }

  @override
  Future<SosAlert?> activeAlert() async => active;
  @override
  Future<LocationShare?> activeShare() async => null;
  @override
  Future<List<Map<String, dynamic>>> contacts() async => [];
  @override
  Future<LocationShare> startShare(int minutes) async =>
      LocationShare.fromJson({
        '_id': 'fixture-share',
        'expiresAt':
            DateTime.now().add(Duration(minutes: minutes)).toIso8601String(),
      });
  @override
  Future<LocationShare> updateShare(String id, GpsPoint point) async {
    uploaded.add(point);
    return LocationShare.fromJson({
      '_id': id,
      'lastUpdateAt': point.observedAt.toIso8601String(),
      'expiresAt':
          DateTime.now().add(const Duration(minutes: 5)).toIso8601String(),
    });
  }
}

void main() {
  test(
      'emergency messages use only genuine fresh fixes and SMS stays a composer URI',
      () {
    expect(emergencyContactNumber('0300-555-0123'), '+923005550123');
    expect(emergencyMessage(GpsPoint(0, 0)), isNot(contains('maps')));
    expect(emergencyMessage(GpsPoint(31, 74, isMocked: true)),
        isNot(contains('maps')));
    expect(
        emergencyMessage(GpsPoint(31, 74,
            observedAt: DateTime.now().subtract(const Duration(minutes: 2)))),
        isNot(contains('maps')));
    final sms = emergencySmsUri('+923005550123', GpsPoint(31, 74));
    expect(sms.scheme, 'sms');
    expect(sms.path, '+923005550123');
    expect(sms.queryParameters['body'],
        contains('https://www.google.com/maps/search/'));
  });

  testWidgets(
      'SOS can be cancelled before submission and succeeds only after backend acknowledgment',
      (tester) async {
    final auth = _Session();
    final gps = FakeForegroundLocation()
      ..failure = const LocationFailure('GPS unavailable');
    final api = _SafetyApi();
    final state = SafetyController(auth, api, gps, FakePresenceSocket());
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(overrides: [
      authProvider.overrideWithValue(auth),
      safetyProvider.overrideWith((_) => state),
    ], child: const MaterialApp(home: SafetyScreen())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record SOS alert'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.requests, isEmpty);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('Record SOS alert'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Record SOS'));
      await tester.pumpAndSettle();
      expect(find.text('SOS alert recorded by OnRaasta.'),
          i == 0 ? findsNothing : findsOneWidget);
    }
    expect(api.requests.length, 2);
    expect(api.requests.toSet().length, 1);
    expect(find.text('Cancel active SOS'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    auth.dispose();
    await gps.close();
  });

  testWidgets(
      'sharing pauses outside the foreground and stops immediately on logout',
      (tester) async {
    final auth = _Session();
    final api = _SafetyApi();
    final gps = FakeForegroundLocation();
    final state = SafetyController(auth, api, gps, FakePresenceSocket());
    state.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await state.startShare(5);
    await tester.pump();
    expect(api.uploaded.length, 1);
    state.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 30));
    expect(api.uploaded.length, 1);
    state.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump();
    expect(api.uploaded.length, 2);
    auth.end();
    expect(state.share, isNull);
    await tester.pump(const Duration(seconds: 30));
    expect(api.uploaded.length, 2);
    state.dispose();
    auth.dispose();
    await gps.close();
  });
}
