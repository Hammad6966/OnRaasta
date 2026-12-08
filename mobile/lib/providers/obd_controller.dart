import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/obd_ble.dart';
import '../services/obd_protocol.dart';

final obdTransportProvider = Provider.autoDispose<ObdTransport>(
  (ref) => FlutterObdTransport(),
);

final obdControllerProvider =
    ChangeNotifierProvider.autoDispose<ObdController>((ref) {
  return ObdController(ref.watch(obdTransportProvider));
});

enum ObdStatus { idle, scanning, connecting, connected, disconnecting, error }

class ObdController extends ChangeNotifier {
  ObdController(this._transport,
      {this.pollInterval = const Duration(seconds: 3)});

  final ObdTransport _transport;
  final Duration pollInterval;
  bool get simulated => _transport.simulated;

  ObdStatus status = ObdStatus.idle;
  List<ObdDevice> devices = const [];
  String? notice;
  ObdDevice? selected;
  Map<ObdSignal, double> readings = const {};
  Set<ObdSignal> unsupported = const {};
  List<String>? codes;
  bool codeAttempted = false;
  bool adapterVoltage = false;
  bool readingCodes = false;
  DateTime? lastUpdated;

  ElmChannel? _elm;
  StreamSubscription<void>? _linkEvents;
  Timer? _timer;
  int _generation = 0;
  bool _disposed = false;
  bool? _can;
  Future<void>? _cleanup;

  bool _current(int generation) => !_disposed && _generation == generation;
  bool get canReadCodes =>
      status == ObdStatus.connected && !readingCodes && _timer != null;

  Future<void> scan() async {
    if (_disposed || status != ObdStatus.idle && status != ObdStatus.error) {
      return;
    }
    final generation = ++_generation;
    selected = null;
    devices = const [];
    status = ObdStatus.scanning;
    notice = null;
    notifyListeners();
    try {
      await _transport.scan((found) {
        if (!_current(generation)) return;
        devices = List.unmodifiable(found);
        notifyListeners();
      });
      if (!_current(generation)) return;
      status = ObdStatus.idle;
      if (devices.isEmpty) {
        notice =
            'No BLE adapters found. Check adapter power and Bluetooth permissions. Older Android devices also need location services for discovery.';
      }
      notifyListeners();
    } catch (error) {
      if (!_current(generation)) return;
      status = ObdStatus.error;
      notice = _message(
          error, 'Unable to scan. Check Bluetooth access in device settings.');
      notifyListeners();
    }
  }

  Future<void> connect(ObdDevice device, ObdGattProfile profile) async {
    if (_disposed ||
        !devices.any((found) => found.id == device.id) ||
        !{ObdStatus.idle, ObdStatus.error, ObdStatus.scanning}
            .contains(status)) {
      return;
    }
    final generation = ++_generation;
    selected = device;
    status = ObdStatus.connecting;
    notice = null;
    notifyListeners();
    try {
      await _transport.stopScan();
      if (!_current(generation)) return;
      final link = await _transport.connect(device, profile);
      if (!_current(generation)) {
        await link.close();
        return;
      }
      final elm = ElmChannel(link);
      _elm = elm;
      _linkEvents = link.disconnected.listen((_) {
        if (_current(generation)) {
          unawaited(disconnect(error: 'The BLE adapter disconnected.'));
        }
      });
      final reset = await elm.request('ATZ');
      if (!ObdProtocol.lines(reset).any((line) =>
          line != 'ATZ' &&
          line != '?' &&
          line != 'ERROR' &&
          line != 'NO DATA')) {
        throw const ObdFailure(
            'The adapter did not respond to ELM327 initialization.');
      }
      for (final command in ['ATE0', 'ATL0', 'ATS0', 'ATH0', 'ATSP0']) {
        if (!ObdProtocol.lines(await elm.request(command)).contains('OK')) {
          throw const ObdFailure(
              'The adapter does not support ELM327 initialization.');
        }
      }
      final first = ObdProtocol.supported(await elm.request('0100'), 0);
      Set<int>? second;
      Set<int>? third;
      if (first?.contains(0x20) == true) {
        second = ObdProtocol.supported(await elm.request('0120'), 0x20);
      }
      if (second?.contains(0x40) == true) {
        third = ObdProtocol.supported(await elm.request('0140'), 0x40);
      }
      final protocol = ObdProtocol.canProtocol(await elm.request('ATDPN'));
      if (!_current(generation)) return;
      _can = protocol;
      unsupported = {
        for (final signal in ObdSignal.values)
          if (signal.pid < 0x20 && first != null && !first.contains(signal.pid))
            signal,
        if ((first != null && !first.contains(0x20)) ||
            (second != null && !second.contains(0x40)) ||
            (third != null && !third.contains(0x42)))
          ObdSignal.voltage,
      };
      status = ObdStatus.connected;
      notifyListeners();
      await _poll(generation, elm);
    } catch (error) {
      if (_current(generation)) {
        await disconnect(
            error:
                _message(error, 'Unable to connect to the selected adapter.'));
      }
    }
  }

  void _schedule(int generation, ElmChannel elm) {
    _timer = Timer(pollInterval, () {
      _timer = null;
      unawaited(_poll(generation, elm));
    });
  }

  Future<void> _poll(int generation, ElmChannel elm) async {
    if (!_current(generation)) return;
    notifyListeners();
    try {
      final next = <ObdSignal, double>{};
      for (final signal in ObdSignal.values) {
        if (unsupported.contains(signal)) continue;
        final value = signal.decode(await elm.request(signal.command));
        if (value != null) next[signal] = value;
      }
      final useAdapter = !next.containsKey(ObdSignal.voltage);
      if (useAdapter) {
        final voltage = ObdProtocol.adapterVoltage(await elm.request('ATRV'));
        if (voltage != null) next[ObdSignal.voltage] = voltage;
      }
      if (!_current(generation)) return;
      readings = Map.unmodifiable(next);
      adapterVoltage = useAdapter;
      if (next.isNotEmpty) lastUpdated = DateTime.now();
      _schedule(generation, elm);
      notifyListeners();
    } catch (error) {
      if (_current(generation)) {
        await disconnect(
            error: _message(
                error, 'Unable to read the adapter. Reconnect to retry.'));
      }
    }
  }

  Future<void> readCodes() async {
    final elm = _elm;
    if (!canReadCodes || elm == null) return;
    _timer!.cancel();
    _timer = null;
    final generation = _generation;
    readingCodes = true;
    codes = null;
    notifyListeners();
    try {
      // The protocol may become available after the ignition is switched on.
      final response = await elm.request('03');
      final can = _can ?? ObdProtocol.canProtocol(await elm.request('ATDPN'));
      final result = ObdProtocol.storedCodes(response, can: can);
      if (!_current(generation)) return;
      _can = can;
      codeAttempted = true;
      codes = result == null ? null : List.unmodifiable(result);
      readingCodes = false;
      _schedule(generation, elm);
      notifyListeners();
    } catch (error) {
      if (_current(generation)) {
        await disconnect(
            error: _message(error, 'Unable to read stored trouble codes.'));
      }
    }
  }

  Future<void> disconnect({String? error, bool clearDevices = false}) async {
    if (clearDevices) devices = const [];
    if (_cleanup != null) return _cleanup;
    ++_generation;
    _timer?.cancel();
    _timer = null;
    final events = _linkEvents;
    final elm = _elm;
    _linkEvents = null;
    _elm = null;
    _can = null;
    readings = const {};
    unsupported = const {};
    selected = null;
    codes = null;
    codeAttempted = false;
    readingCodes = false;
    lastUpdated = null;
    adapterVoltage = false;
    notice = error;
    status = ObdStatus.disconnecting;
    _cleanup = Future.wait([
      if (events != null) _bestEffort(events.cancel),
      if (elm != null) _bestEffort(elm.close),
      _bestEffort(_transport.stopScan),
      _bestEffort(_transport.disconnect),
    ]);
    if (!_disposed) notifyListeners();
    await _cleanup;
    _cleanup = null;
    status = error == null ? ObdStatus.idle : ObdStatus.error;
    if (!_disposed) notifyListeners();
  }

  static String _message(Object error, String fallback) =>
      error is ObdFailure ? error.message : fallback;

  static Future<void> _bestEffort(Future<void> Function() operation) async {
    try {
      await operation();
    } catch (_) {
      // Platform disconnect can fail when Bluetooth is already off.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(disconnect(clearDevices: true));
    super.dispose();
  }
}
