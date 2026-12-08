import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

class ObdFailure implements Exception {
  const ObdFailure(this.message);
  final String message;
}

class ObdDevice {
  const ObdDevice(this.id, this.name);
  final String id;
  final String name;
}

class ObdGattProfile {
  const ObdGattProfile(this.service, this.write, this.notify);

  final String service;
  final String write;
  final String notify;

  static const ffe = ObdGattProfile('FFE0', 'FFE1', 'FFE1');
  static const nordic = ObdGattProfile(
    '6E400001-B5A3-F393-E0A9-E50E24DCCA9E',
    '6E400002-B5A3-F393-E0A9-E50E24DCCA9E',
    '6E400003-B5A3-F393-E0A9-E50E24DCCA9E',
  );

  static final _uuid = RegExp(
    r'^(?:[0-9a-f]{4}|[0-9a-f]{8}|[0-9a-f]{32}|[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})$',
    caseSensitive: false,
  );
  bool get isValid => [service, write, notify].every(_uuid.hasMatch);
}

abstract interface class ObdLink {
  Stream<List<int>> get bytes;
  Stream<void> get disconnected;
  Future<void> write(List<int> bytes);
  Future<void> close();
}

abstract interface class ObdTransport {
  bool get simulated;
  Future<void> scan(void Function(List<ObdDevice>) onDevices);
  Future<void> stopScan();
  Future<ObdLink> connect(ObdDevice device, ObdGattProfile profile);
  Future<void> disconnect();
}

class FlutterObdTransport implements ObdTransport {
  final _devices = <String, BluetoothDevice>{};
  BluetoothDevice? _target;
  _GattLink? _link;
  int _scanGeneration = 0;
  int _connectionGeneration = 0;
  bool _ownsScan = false;

  @override
  bool get simulated => false;

  @override
  Future<void> scan(void Function(List<ObdDevice>) onDevices) async {
    final generation = ++_scanGeneration;
    _devices.clear();
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS) ||
        !await FlutterBluePlus.isSupported) {
      throw const ObdFailure(
          'BLE diagnostics require a compatible Android or iOS device.');
    }
    // The plugin can log GATT values at verbose levels.
    await FlutterBluePlus.setLogLevel(LogLevel.none);
    final android = defaultTargetPlatform == TargetPlatform.android;
    final adapter = android
        ? BluetoothAdapterState.unknown
        : await FlutterBluePlus.adapterState
            .where((state) => state != BluetoothAdapterState.unknown)
            .timeout(const Duration(seconds: 5),
                onTimeout: (sink) => sink.add(BluetoothAdapterState.unknown))
            .first;
    if (generation != _scanGeneration) return;
    if (adapter == BluetoothAdapterState.unauthorized) {
      throw const ObdFailure(
          'Allow Bluetooth access in your device settings and try again.');
    }
    if (!android && adapter != BluetoothAdapterState.on) {
      throw const ObdFailure(
          'Turn on Bluetooth in device settings and try again.');
    }

    final finished = Completer<void>();
    var scanFailed = false;
    final results = FlutterBluePlus.onScanResults.listen((results) {
      if (generation != _scanGeneration) return;
      final devices = <ObdDevice>[];
      for (final result in results) {
        if (!result.advertisementData.connectable) continue;
        final device = result.device;
        final id = device.remoteId.str;
        _devices[id] = device;
        final name = result.advertisementData.advName;
        devices.add(ObdDevice(id, name.isEmpty ? 'Unnamed BLE device' : name));
      }
      onDevices(devices);
    }, onError: (Object error) {
      scanFailed = true;
      if (!finished.isCompleted) finished.complete();
    });
    _ownsScan = true;
    try {
      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 10),
        androidCheckLocationServices: false,
      );
      if (generation != _scanGeneration) return;
      final ended = FlutterBluePlus.isScanning.listen((scanning) {
        if (!scanning && !finished.isCompleted) finished.complete();
      });
      try {
        await finished.future.timeout(const Duration(seconds: 12));
        if (scanFailed) {
          throw const ObdFailure(
              'Bluetooth discovery failed. Try scanning again.');
        }
      } finally {
        await ended.cancel();
      }
    } on FlutterBluePlusException catch (error) {
      final description = error.description?.toLowerCase() ?? '';
      if (description.contains('permission')) {
        throw const ObdFailure(
            'Allow Nearby devices in settings. On Android 11 or earlier, allow Location and turn on location services.');
      }
      if (description.contains('turned on') ||
          description.contains('adapter is on')) {
        throw const ObdFailure(
            'Turn on Bluetooth in device settings and try again.');
      }
      rethrow;
    } finally {
      await results.cancel();
      if (generation == _scanGeneration) await stopScan();
    }
  }

  @override
  Future<void> stopScan() async {
    ++_scanGeneration;
    if (!_ownsScan) return;
    _ownsScan = false;
    await FlutterBluePlus.stopScan();
  }

  @override
  Future<ObdLink> connect(ObdDevice device, ObdGattProfile profile) async {
    final target = _devices[device.id];
    if (target == null || !profile.isValid) {
      throw const ObdFailure('Scan for your adapter and check the GATT UUIDs.');
    }
    final generation = ++_connectionGeneration;
    _target = target;
    void check() {
      if (generation != _connectionGeneration || !target.isConnected) {
        throw const ObdFailure('The adapter disconnected during setup.');
      }
    }

    _GattLink? link;
    try {
      await target.connect(timeout: const Duration(seconds: 12), mtu: null);
      check();
      final services = await target.discoverServices(timeout: 8);
      check();
      final serviceId = Guid(profile.service);
      final writeId = Guid(profile.write);
      final notifyId = Guid(profile.notify);
      final endpoints = services
          .where((service) => service.uuid == serviceId)
          .expand((service) => service.characteristics)
          .toList();
      final write = endpoints
          .where((item) =>
              item.uuid == writeId &&
              (item.properties.write || item.properties.writeWithoutResponse))
          .firstOrNull;
      final notify = endpoints
          .where((item) =>
              item.uuid == notifyId &&
              (item.properties.notify || item.properties.indicate))
          .firstOrNull;
      if (write == null || notify == null) {
        throw const ObdFailure(
            'The adapter does not match this BLE profile. Check its service, write and notify UUIDs.');
      }
      link = _GattLink(target, write, notify);
      _link = link;
      await notify.setNotifyValue(true, timeout: 6);
      check();
      return link;
    } catch (_) {
      if (generation == _connectionGeneration) await disconnect();
      rethrow;
    }
  }

  @override
  Future<void> disconnect() async {
    ++_connectionGeneration;
    final target = _target;
    final link = _link;
    _target = null;
    _link = null;
    if (link != null) {
      await link.close();
    } else if (target != null) {
      await target.disconnect(queue: false, timeout: 5);
    }
  }
}

class _GattLink implements ObdLink {
  _GattLink(this.device, this.tx, this.rx);
  final BluetoothDevice device;
  final BluetoothCharacteristic tx;
  final BluetoothCharacteristic rx;
  bool _closed = false;

  @override
  Stream<List<int>> get bytes => rx.onValueReceived;

  @override
  Stream<void> get disconnected => device.connectionState
      .where((state) => state == BluetoothConnectionState.disconnected)
      .map<void>((_) {});

  @override
  Future<void> write(List<int> bytes) =>
      tx.write(bytes, withoutResponse: !tx.properties.write, timeout: 4);

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await device.disconnect(queue: false, timeout: 5);
  }
}

class ElmChannel {
  ElmChannel(this.link, {this.timeout = const Duration(seconds: 5)}) {
    _subscription = link.bytes.listen(_receive,
        onError: (Object error) {
          _fail(const ObdFailure('The BLE notification stream failed.'));
        },
        onDone: () =>
            _fail(const ObdFailure('The adapter stopped sending data.')));
  }

  final ObdLink link;
  final Duration timeout;
  late final StreamSubscription<List<int>> _subscription;
  Completer<String>? _pending;
  String _buffer = '';
  bool _failed = false;

  static const allowed = {
    'ATZ',
    'ATE0',
    'ATL0',
    'ATS0',
    'ATH0',
    'ATSP0',
    'ATDPN',
    'ATRV',
    '0100',
    '0120',
    '0140',
    '0105',
    '010C',
    '010D',
    '0142',
    '03',
  };

  Future<String> request(String command) async {
    if (!allowed.contains(command)) {
      throw const ObdFailure('This diagnostic command is unavailable.');
    }
    if (_failed || _pending != null) {
      throw const ObdFailure('The diagnostic channel is busy or closed.');
    }
    final reply = Completer<String>();
    _buffer = '';
    _pending = reply;
    try {
      final results = await Future.wait<Object?>([
        reply.future,
        Future<void>.sync(() => link.write(ascii.encode('$command\r'))),
      ], eagerError: true)
          .timeout(timeout, onTimeout: () {
        throw const ObdFailure(
            'The adapter timed out. Reconnect and check the ignition.');
      });
      return results.first as String;
    } catch (_) {
      _fail(const ObdFailure('The diagnostic channel closed.'));
      rethrow;
    } finally {
      _pending = null;
    }
  }

  void _receive(List<int> bytes) {
    final pending = _pending;
    if (pending == null || pending.isCompleted) return;
    _buffer += ascii.decode(bytes, allowInvalid: true);
    final prompt = _buffer.indexOf('>');
    if (_buffer.length > 8192) {
      _fail(const ObdFailure('The adapter returned an oversized response.'));
    } else if (prompt >= 0) {
      pending.complete(_buffer.substring(0, prompt));
    }
  }

  void _fail(ObdFailure failure) {
    _failed = true;
    final pending = _pending;
    if (pending != null && !pending.isCompleted) pending.completeError(failure);
  }

  Future<void> close() async {
    _fail(const ObdFailure('The adapter disconnected.'));
    await _subscription.cancel();
  }
}
