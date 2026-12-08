import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:onraasta/features/user/obd_panel_screen.dart';
import 'package:onraasta/providers/obd_controller.dart';
import 'package:onraasta/services/obd_ble.dart';
import 'package:onraasta/services/obd_protocol.dart';

// Fixtures are test-only. No simulated vehicle profile is shipped to drivers.
class SimulatedLink implements ObdLink {
  final notifications = StreamController<List<int>>.broadcast(sync: true);
  final drop = StreamController<void>.broadcast(sync: true);
  final commands = <String>[];
  bool closed = false;
  bool silent = false;
  final responses = <String, String>{
    'ATZ': 'ATZ\rELM327 v1.5',
    '0100': 'SEARCHING...\r410008180001',
    '0120': '412000000001',
    '0140': '414040000000',
    'ATDPN': 'A6',
    '010C': '410C1AF8',
    '010D': '410D00',
    '0105': '410596',
    '0142': '41422AF8',
    'ATRV': '12.7V',
    '03': '43010300',
  };

  @override
  Stream<List<int>> get bytes => notifications.stream;
  @override
  Stream<void> get disconnected => drop.stream;

  @override
  Future<void> write(List<int> data) async {
    final command = ascii.decode(data).trim();
    commands.add(command);
    if (silent) return;
    final response = responses[command] ?? 'OK';
    notifications.add(ascii.encode(response.substring(0, 1)));
    notifications.add(ascii.encode(response.substring(1)));
    notifications.add(ascii.encode('\r>'));
  }

  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    await notifications.close();
    await drop.close();
  }
}

class SimulatedTransport implements ObdTransport {
  final link = SimulatedLink();
  final device = const ObdDevice('TEST', 'Fixture adapter');
  Completer<void>? scanGate;
  ObdFailure? scanFailure;
  int scanStops = 0;
  int connects = 0;

  @override
  bool get simulated => true;

  @override
  Future<void> scan(void Function(List<ObdDevice>) onDevices) async {
    if (scanFailure case final error?) throw error;
    onDevices([device]);
    await scanGate?.future;
  }

  @override
  Future<void> stopScan() async {
    scanStops++;
    if (scanGate?.isCompleted == false) scanGate!.complete();
  }

  @override
  Future<ObdLink> connect(ObdDevice device, ObdGattProfile profile) async {
    connects++;
    return link;
  }

  @override
  Future<void> disconnect() => link.close();
}

void main() {
  test('PID masks, units, echoed requests and multi-ECU responses', () {
    expect(ObdProtocol.supported('0100\r410000100000\r41 00 08 08 00 01', 0),
        {0x05, 0x0c, 0x0d, 0x20});
    expect(
        ObdSignal.rpm
            .decode('010C\rSEARCHING...\r7E8 04 41 0C 1A F8\r410C1900'),
        1726);
    expect(ObdSignal.speed.decode('18 DA F1 10 03 41 0D 00'), 0);
    expect(ObdSignal.coolant.decode('48 6B 10 41 05 00 99'), -40);
    expect(ObdSignal.voltage.decode('41 42 36 B0'), 14);
    expect(ObdProtocol.adapterVoltage('ATRV\r 12.7 V'), 12.7);
    expect(ObdProtocol.adapterVoltage('UNABLE TO CONNECT'), isNull);
    expect(ObdSignal.rpm.decode('41 0C FF'), isNull);
    expect(ObdSignal.speed.decode('NO DATA'), isNull);
    expect(ObdSignal.coolant.decode('7F 01 12'), isNull);
    expect(ObdProtocol.supported('STOPPED', 0), isNull);
  });

  test('stored DTCs handle legacy, CAN count, numbered frames and ISO-TP', () {
    expect(ObdProtocol.canProtocol('ATDPN\rA6'), isTrue);
    expect(ObdProtocol.canProtocol('A3'), isFalse);
    expect(ObdProtocol.canProtocol('?'), isNull);
    expect(
        ObdProtocol.storedCodes('43 01 33 00 00 00 00', can: false), ['P0133']);
    expect(ObdProtocol.storedCodes('4300', can: true), isEmpty);
    expect(ObdProtocol.storedCodes('43010133', can: null), isNull);
    expect(ObdProtocol.storedCodes('43020133', can: true), isNull);
    expect(ObdProtocol.storedCodes('NO DATA', can: true), isNull);
    expect(
        ObdProtocol.storedCodes('03\r00A\r0:430401330300\r1:5102C123\r43010300',
            can: true),
        ['C1102', 'P0133', 'P0300', 'U0123']);
    expect(
        ObdProtocol.storedCodes(
            '7E8 10 08 43 03 01 33 03 00\r7E9 04 43 01 51 02\r7E8 21 C1 23 00',
            can: true),
        ['C1102', 'P0133', 'P0300', 'U0123']);
    expect(ObdProtocol.storedCodes('008\r0:430301330300\r2:C123', can: true),
        isNull);
  });

  test('prompt framing, safe command allowlist, timeout and closed session',
      () async {
    final link = SimulatedLink();
    final channel = ElmChannel(link, timeout: const Duration(milliseconds: 25));
    expect(await channel.request('010C'), '410C1AF8\r');
    await expectLater(channel.request('04'), throwsA(isA<ObdFailure>()));
    expect(link.commands, ['010C']);
    link.silent = true;
    final pending = channel.request('010D');
    await expectLater(channel.request('0105'), throwsA(isA<ObdFailure>()));
    await expectLater(
        pending,
        throwsA(isA<ObdFailure>().having(
            (error) => error.message, 'message', contains('timed out'))));
    link.notifications.add(ascii.encode('410D88>'));
    await expectLater(channel.request('010D'), throwsA(isA<ObdFailure>()));
    await channel.close();
    await link.close();
  });

  test(
      'explicit selection, initialization, genuine-value pipeline and remote drop',
      () async {
    final fixture = SimulatedTransport();
    final controller = ObdController(fixture);
    final transitions = <ObdStatus>[];
    controller.addListener(() => transitions.add(controller.status));
    await controller.scan();
    expect(fixture.connects, 0);
    await controller.connect(fixture.device, ObdGattProfile.nordic);
    expect(
        transitions,
        containsAllInOrder([
          ObdStatus.scanning,
          ObdStatus.idle,
          ObdStatus.connecting,
          ObdStatus.connected
        ]));
    expect(controller.readings, {
      ObdSignal.rpm: 1726,
      ObdSignal.speed: 0,
      ObdSignal.coolant: 110,
      ObdSignal.voltage: 11
    });
    expect(controller.lastUpdated, isNotNull);
    expect(controller.simulated, isTrue);
    expect(controller.adapterVoltage, isFalse);
    expect(const ObdThresholds().alerts(controller.readings), hasLength(2));
    expect(
        const ObdThresholds(highCoolant: 120, lowVoltage: 10)
            .alerts(controller.readings),
        isEmpty);
    await controller.readCodes();
    expect(controller.codes, ['P0300']);
    fixture.link.drop.add(null);
    await controller.disconnect();
    expect(controller.status, ObdStatus.error);
    expect(controller.readings, isEmpty);
    expect(controller.codes, isNull);
    expect(controller.lastUpdated, isNull);
    expect(fixture.link.closed, isTrue);
    controller.dispose();
  });

  test('unsupported PIDs are skipped and voltage fallback is identified',
      () async {
    final fixture = SimulatedTransport();
    fixture.link.responses['0100'] = '410008000000';
    final controller = ObdController(fixture);
    await controller.scan();
    await controller.connect(fixture.device, ObdGattProfile.ffe);
    expect(controller.unsupported,
        {ObdSignal.rpm, ObdSignal.speed, ObdSignal.voltage});
    expect(fixture.link.commands, isNot(contains('0142')));
    expect(controller.readings[ObdSignal.voltage], 12.7);
    expect(controller.adapterVoltage, isTrue);
    await controller.disconnect();
    controller.dispose();
  });

  testWidgets(
      'panel distinguishes loading, simulated readings and lifecycle cleanup',
      (tester) async {
    final fixture = SimulatedTransport()..scanGate = Completer<void>();
    await tester.pumpWidget(ProviderScope(
      overrides: [obdTransportProvider.overrideWithValue(fixture)],
      child: const MaterialApp(home: ObdPanelScreen()),
    ));
    expect(find.text('SIMULATED — no vehicle connected'), findsOneWidget);
    expect(find.text('Last update unavailable'), findsOneWidget);
    await tester.tap(find.text('Scan for adapters'));
    await tester.pump();
    expect(find.text('Scanning for BLE devices…'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.text('Fixture adapter'));
    await tester.pumpAndSettle();
    expect(find.text('Simulated adapter: Fixture adapter'), findsOneWidget);
    expect(find.text('1726 rpm'), findsOneWidget);
    final context = tester.element(find.byType(ObdPanelScreen));
    final controller = ProviderScope.containerOf(context, listen: false)
        .read(obdControllerProvider);
    final messenger = tester.binding.defaultBinaryMessenger;
    await messenger.handlePlatformMessage(SystemChannels.lifecycle.name,
        const StringCodec().encodeMessage('AppLifecycleState.paused'), (_) {});
    expect(fixture.link.closed, isTrue);
    await messenger.handlePlatformMessage(SystemChannels.lifecycle.name,
        const StringCodec().encodeMessage('AppLifecycleState.resumed'), (_) {});
    expect(controller.readings, isEmpty);
    expect(controller.lastUpdated, isNull);
    final requests = fixture.link.commands.length;
    await tester.pump(const Duration(seconds: 4));
    expect(fixture.link.commands, hasLength(requests));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('panel presents scan errors and retry', (tester) async {
    final fixture = SimulatedTransport()
      ..scanFailure = const ObdFailure('Permission denied.');
    await tester.pumpWidget(ProviderScope(
      overrides: [obdTransportProvider.overrideWithValue(fixture)],
      child: const MaterialApp(home: ObdPanelScreen()),
    ));
    await tester.tap(find.text('Scan for adapters'));
    await tester.pumpAndSettle();
    expect(find.text('Adapter unavailable'), findsOneWidget);
    expect(find.text('Permission denied.'), findsOneWidget);
    expect(find.text('Scan for adapters'), findsOneWidget);
  });
}
