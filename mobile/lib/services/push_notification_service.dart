import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api_service.dart';
import 'auth_service.dart';
import 'notification_service.dart';

class PushNotificationService with WidgetsBindingObserver {
  PushNotificationService({
    required this.auth,
    required this.refreshInbox,
    required this.showForeground,
    required this.openNotification,
  });

  final AuthService auth;
  final VoidCallback refreshInbox;
  final ValueChanged<String> showForeground;
  final ValueChanged<String> openNotification;
  static const _storage = FlutterSecureStorage();
  static const _native = MethodChannel('onraasta/push');
  static const _idKey = 'fcm_installation_id';
  static const _permissionKey = 'fcm_permission_requested';
  final _foregroundIds = <String>{};
  final _tapIds = <String>{};
  final _subscriptions = <StreamSubscription<dynamic>>[];
  FirebaseMessaging? _messaging;
  Future<void> _tail = Future.value();
  bool _disposed = false, _removed = false;
  int _epoch = -1;
  String? _registeredToken;
  DateTime? _registeredAt;

  Future<void> start() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await Firebase.initializeApp();
      if (_disposed) return;
      final messaging = _messaging = FirebaseMessaging.instance;
      _subscriptions.addAll([
        FirebaseMessaging.onMessage.listen(_receive),
        FirebaseMessaging.onMessageOpenedApp.listen(_opened),
        messaging.onTokenRefresh.listen((_) => _sync(), onError: (Object _) {
          debugPrint('OnRaasta push token refresh failed.');
        }),
      ]);
      WidgetsBinding.instance.addObserver(this);
      auth.addListener(_sessionChanged);
      _sessionChanged();
      final initial = await messaging.getInitialMessage();
      if (initial != null) _opened(initial);
    } catch (_) {
      debugPrint(
          'OnRaasta push unavailable. Verify Android Firebase configuration.');
    }
  }

  bool _current(int epoch) =>
      !_disposed &&
      auth.epoch == epoch &&
      auth.status == SessionStatus.authenticated &&
      (auth.role == 'user' || auth.role == 'mechanic');

  void _enqueue(Future<void> Function() work) {
    _tail = _tail.then((_) async {
      if (_disposed) return;
      try {
        await work();
      } catch (_) {
        debugPrint('OnRaasta push registration could not be updated.');
      }
    });
  }

  void _sessionChanged() {
    if (_epoch != auth.epoch) {
      _epoch = auth.epoch;
      _registeredToken = null;
      _registeredAt = null;
      _removed = false;
      _foregroundIds.clear();
      if (auth.status == SessionStatus.signedOut) {
        _tapIds.clear();
        _enqueue(() async {
          final messaging = _messaging!;
          // Always finish retiring the previous token before a new session registers.
          try {
            await _native.invokeMethod<void>('clearUpdates');
          } finally {
            if (messaging.isAutoInitEnabled) {
              await messaging.setAutoInitEnabled(false);
            }
            await messaging.deleteToken();
          }
        });
        return;
      }
    }
    if (_current(_epoch)) _sync();
  }

  Future<String> _installationId() async {
    final stored = await _storage.read(key: _idKey);
    if (stored != null && RegExp(r'^[a-f0-9]{32}$').hasMatch(stored)) {
      return stored;
    }
    final random = Random.secure();
    final id = List.generate(
            16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
        .join();
    await _storage.write(key: _idKey, value: id);
    return id;
  }

  void _sync() {
    final epoch = auth.epoch;
    if (!_current(epoch)) return;
    _enqueue(() async {
      if (!_current(epoch)) return;
      final messaging = _messaging!;
      var settings = await messaging.getNotificationSettings();
      if (settings.authorizationStatus != AuthorizationStatus.authorized &&
          await _storage.read(key: _permissionKey) == null &&
          _current(epoch)) {
        await _storage.write(key: _permissionKey, value: 'true');
        if (!_current(epoch)) return;
        settings = await messaging.requestPermission();
      }
      final id = await _installationId();
      if (!_current(epoch)) return;
      final options = Options(extra: {'sessionEpoch': epoch});
      if (settings.authorizationStatus != AuthorizationStatus.authorized) {
        if (!_removed) {
          await messaging.setAutoInitEnabled(false);
          if (!_current(epoch)) return;
          await ApiService.instance.dio
              .delete('/push-devices/$id', options: options);
          if (_current(epoch)) {
            _registeredToken = null;
            _removed = true;
          }
        }
        return;
      }
      if (!messaging.isAutoInitEnabled) {
        await messaging.setAutoInitEnabled(true);
      }
      // Read the current SDK token even on refresh callbacks. An older callback
      // may have queued while the transport was rotating to a new token.
      final token = await messaging.getToken();
      if (!_current(epoch) ||
          token == null ||
          (token == _registeredToken &&
              _registeredAt != null &&
              DateTime.now().difference(_registeredAt!) <
                  const Duration(hours: 24))) {
        return;
      }
      await ApiService.instance.dio
          .put('/push-devices/$id', data: {'token': token}, options: options);
      if (_current(epoch)) {
        _registeredToken = token;
        _registeredAt = DateTime.now();
        _removed = false;
      }
    });
  }

  bool _remember(Set<String> ids, String id) {
    if (!ids.add(id)) return false;
    if (ids.length > 100) ids.remove(ids.first);
    return true;
  }

  Future<void> _receive(RemoteMessage message) async {
    final id = notificationIdFrom(message.data['notificationId']);
    final epoch = auth.epoch;
    if (id == null || !_current(epoch) || !_remember(_foregroundIds, id)) {
      return;
    }
    refreshInbox();
    try {
      final item = await NotificationService().getById(id);
      if (_current(epoch) &&
          item.unread &&
          item.type != 'chat_message' &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        showForeground(id);
      }
    } catch (_) {
      // A delayed push for another account must never create an alert in-app.
    }
  }

  void _opened(RemoteMessage message) {
    final id = notificationIdFrom(message.data['notificationId']);
    if (!_disposed && id != null && _remember(_tapIds, id)) {
      openNotification(id);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _sync();
  }

  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    auth.removeListener(_sessionChanged);
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
  }
}
