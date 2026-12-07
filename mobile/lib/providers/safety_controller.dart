import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/auth_service.dart';
import '../services/foreground_location.dart';
import '../services/safety_service.dart';
import '../services/socket_service.dart';
import 'auth_provider.dart';

final safetyProvider = ChangeNotifierProvider((ref) => SafetyController(
    ref.watch(authProvider),
    SafetyService(),
    DeviceForegroundLocation.shared,
    SocketService()));

class SafetyController extends ChangeNotifier with WidgetsBindingObserver {
  SafetyController(this._auth, this.service, this._gps, this._socket)
      : _epoch = _auth.epoch {
    final binding = WidgetsBinding.instance;
    _foreground = binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
    binding.addObserver(this);
    _auth.addListener(_sessionChanged);
    _socket.on('sos:changed', _alertChanged);
    _socket.on('connect', _alertChanged);
  }

  final AuthService _auth;
  final SafetyService service;
  final ForegroundLocation _gps;
  final PresenceSocket _socket;
  int _epoch, _alertRead = 0, _shareRead = 0;
  bool _disposed = false,
      _opened = false,
      _foreground = true,
      _sendingFix = false;
  bool loading = false, recording = false, changingShare = false;
  bool _shareEnabled = false;
  Timer? _heartbeat, _expiry;
  String? _requestId;
  Uri? _link;
  SosAlert? alert;
  LocationShare? share;
  List<Map<String, dynamic>> contacts = [];
  String? alertMessage, shareMessage, contactsError;
  bool get sharingUpdates => _shareEnabled && _foreground && _liveShare;
  bool get _liveShare => share?.expiresAt.isAfter(DateTime.now()) ?? false;
  Uri? get link => _liveShare ? _link : null;

  bool _current(int epoch) =>
      !_disposed && _auth.epoch == epoch && _auth.role == 'user';
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _sessionChanged() {
    if (_epoch == _auth.epoch) return;
    _epoch = _auth.epoch;
    _alertRead++;
    _shareRead++;
    _opened = false;
    _requestId = null;
    alert = null;
    alertMessage = shareMessage = contactsError = null;
    contacts = [];
    loading = recording = changingShare = false;
    _endLocalShare();
    _notify();
  }

  void _alertChanged(dynamic _) {
    if (_opened) unawaited(refreshAlert());
  }

  Future<void> refresh() async {
    if (!_current(_epoch) || loading) return;
    final epoch = _epoch;
    _opened = loading = true;
    _notify();
    await Future.wait(
        [refreshAlert(), _refreshShare(epoch), _loadContacts(epoch)]);
    if (_current(epoch)) {
      loading = false;
      _notify();
    }
  }

  Future<void> _loadContacts(int epoch) async {
    try {
      final saved = await service.contacts();
      if (_current(epoch)) {
        contacts = saved;
        contactsError = null;
      }
    } catch (_) {
      if (_current(epoch)) {
        contactsError = 'Could not refresh emergency contacts.';
      }
    }
  }

  Future<void> refreshAlert() async {
    final epoch = _epoch;
    final read = ++_alertRead;
    if (!_current(epoch) || recording) return;
    try {
      final saved = await service.activeAlert();
      if (!_current(epoch) || read != _alertRead) return;
      if (alert?.active == true && saved == null) {
        alertMessage = 'Your SOS alert is no longer active.';
      }
      alert = saved;
    } catch (_) {
      if (_current(epoch) && read == _alertRead) {
        alertMessage =
            'Could not confirm your SOS status. Check your connection and refresh.';
      }
    }
    if (_current(epoch)) _notify();
  }

  Future<GpsPoint?> locate() async {
    try {
      final point = await _gps.current().timeout(const Duration(seconds: 10));
      return point.fresh &&
              !point.observedAt
                  .isAfter(DateTime.now().add(const Duration(seconds: 10))) &&
              (point.accuracy == null ||
                  point.accuracy!.isFinite &&
                      point.accuracy! >= 0 &&
                      point.accuracy! <= 10000)
          ? point
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> record({String? jobId}) => _mutateAlert((epoch) async {
        final id = _requestId ??= safetyRequestId();
        final point = await locate();
        if (!_current(epoch)) return;
        SosAlert saved;
        try {
          saved = await service.record(id, point, jobId: jobId);
        } on DioException catch (error) {
          if (jobId == null ||
              error.response?.statusCode != 404 ||
              !_current(epoch)) {
            rethrow;
          }
          saved = await service.record(id, point);
        }
        if (!_current(epoch)) return;
        alert = saved;
        _requestId = null;
        alertMessage = saved.active
            ? 'SOS alert recorded by OnRaasta.'
            : 'This SOS request was already recorded and closed.';
      }, 'Unable to send SOS. Check your connection and retry.');

  Future<void> cancelAlert() async {
    final id = alert?.id;
    if (id == null) return;
    await _mutateAlert((epoch) async {
      final saved = await service.cancelAlert(id);
      if (!_current(epoch)) return;
      alert = saved;
      alertMessage = saved.status == 'cancelled'
          ? 'SOS alert cancelled.'
          : 'SOS alert is closed.';
    }, 'Unable to close SOS. Refresh and retry.');
  }

  Future<void> _mutateAlert(
      Future<void> Function(int) action, String failure) async {
    final epoch = _epoch;
    if (recording || !_current(epoch)) return;
    recording = true;
    _alertRead++;
    alertMessage = null;
    _notify();
    try {
      await action(epoch);
    } on DioException catch (error) {
      if (_current(epoch)) {
        alertMessage = error.response?.statusCode == 404
            ? 'The associated job or alert is unavailable. Refresh or use Safety from Home.'
            : failure;
      }
    } catch (_) {
      if (_current(epoch)) alertMessage = failure;
    } finally {
      if (_current(epoch)) {
        recording = false;
        _notify();
      }
    }
  }

  Future<void> _refreshShare(int epoch) async {
    final read = ++_shareRead;
    if (changingShare) return;
    try {
      final current = await service.activeShare();
      if (!_current(epoch) || read != _shareRead) return;
      if (current?.id != share?.id) _endLocalShare();
      if (current != null) _saveShare(current);
    } catch (_) {
      if (_current(epoch) && read == _shareRead) {
        shareMessage = 'Could not check existing location sharing.';
      }
    }
  }

  Future<void> startShare(int minutes) => _mutateShare((epoch) async {
        final saved = await service.startShare(minutes);
        if (!_current(epoch)) return;
        _endLocalShare();
        _link = saved.link;
        _shareEnabled = true;
        _saveShare(saved);
        _startUpdates();
      }, 'Unable to create a sharing link. Check your connection and retry.');

  void resumeSharing() {
    if (!_current(_epoch) || !_liveShare || !_foreground) return;
    _shareEnabled = true;
    _startUpdates();
    _notify();
  }

  Future<void> revokeShare() async {
    final id = share?.id;
    if (id == null) return;
    _shareEnabled = false;
    _heartbeat?.cancel();
    await _mutateShare((epoch) async {
      await service.revokeShare(id);
      if (_current(epoch)) {
        _endLocalShare();
        shareMessage = 'Location sharing ended.';
      }
    }, 'Updates paused. Could not confirm revocation. Reconnect and try again.');
  }

  Future<void> _mutateShare(
      Future<void> Function(int) action, String failure) async {
    final epoch = _epoch;
    if (changingShare || !_current(epoch)) return;
    changingShare = true;
    _shareRead++;
    shareMessage = null;
    _notify();
    try {
      await action(epoch);
    } catch (_) {
      if (_current(epoch)) shareMessage = failure;
    } finally {
      if (_current(epoch)) {
        changingShare = false;
        _notify();
      }
    }
  }

  void _saveShare(LocationShare value) {
    share = value;
    _expiry?.cancel();
    final remaining = value.expiresAt.difference(DateTime.now());
    _expiry = Timer(remaining.isNegative ? Duration.zero : remaining, () {
      _endLocalShare();
      shareMessage = 'Location sharing expired.';
      _notify();
    });
  }

  void _startUpdates() {
    _heartbeat?.cancel();
    if (!sharingUpdates) return;
    _heartbeat =
        Timer.periodic(const Duration(seconds: 15), (_) => _publishFix());
    unawaited(_publishFix());
  }

  Future<void> _publishFix() async {
    final epoch = _epoch;
    final id = share?.id;
    if (!_current(epoch) || !sharingUpdates || id == null || _sendingFix) {
      return;
    }
    _sendingFix = true;
    bool current() => _current(epoch) && sharingUpdates && share?.id == id;
    try {
      final point = await locate();
      if (!current()) return;
      if (point == null) {
        shareMessage = 'Location unavailable. Waiting for a fresh GPS fix.';
        return;
      }
      final saved = await service.updateShare(id, point);
      if (current()) {
        share = saved;
        shareMessage = null;
      }
    } on DioException catch (error) {
      if (!current()) return;
      if (error.response?.statusCode == 404) {
        _endLocalShare();
        shareMessage = 'Location sharing has ended.';
      } else {
        shareMessage =
            'Location update unavailable. Retrying while OnRaasta is open.';
      }
    } catch (_) {
      if (current()) {
        shareMessage = 'Location update unavailable. Retrying shortly.';
      }
    } finally {
      if (_epoch == epoch && share?.id == id) _sendingFix = false;
      if (_current(epoch)) _notify();
    }
  }

  void _endLocalShare() {
    _shareEnabled = _sendingFix = false;
    _heartbeat?.cancel();
    _expiry?.cancel();
    share = null;
    _link = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      if (_opened) unawaited(refreshAlert());
      _startUpdates();
    } else {
      _heartbeat?.cancel();
    }
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _endLocalShare();
    _socket.off('sos:changed', _alertChanged);
    _socket.off('connect', _alertChanged);
    _auth.removeListener(_sessionChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
