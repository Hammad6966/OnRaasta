import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/app_notification.dart';
import '../services/auth_service.dart';
import '../services/notification_service.dart';
import '../services/socket_service.dart';
import 'auth_provider.dart';

final notificationProvider = ChangeNotifierProvider((ref) =>
    NotificationController(
        ref.watch(authProvider), NotificationService(), SocketService()));

class NotificationController extends ChangeNotifier
    with WidgetsBindingObserver {
  NotificationController(this._auth, this._service, this._socket) {
    WidgetsBinding.instance.addObserver(this);
    _auth.addListener(_sessionChanged);
    _sessionChanged();
  }

  final AuthService _auth;
  final NotificationService _service;
  final PresenceSocket _socket;
  final _items = <String, AppNotification>{};
  Future<void> _tail = Future.value();
  Timer? _refreshTimer;
  bool _active = false, _disposed = false;
  int _epoch = -1, _generation = 0, _page = 0;
  int unreadCount = 0;
  int _failedPage = 1;
  bool loading = false, hasMore = false, markingAll = false;
  String? error;

  List<AppNotification> get items => _items.values.toList(growable: false);

  void _sessionChanged() {
    final active = _auth.status == SessionStatus.authenticated &&
        ['user', 'mechanic'].contains(_auth.role);
    if (_epoch == _auth.epoch && active == _active) return;
    _detachSocket();
    _epoch = _auth.epoch;
    _generation++;
    _active = active;
    _tail = Future.value();
    _items.clear();
    _page = unreadCount = 0;
    loading = active;
    hasMore = markingAll = false;
    error = null;
    if (active) {
      _socket.on('notification:new', _invalidate);
      _socket.on('connect', _invalidate);
      unawaited(refresh());
    }
    notifyListeners();
  }

  void _invalidate(dynamic _) {
    if (!_active) return;
    // The API remains authoritative for deduplication and the unread total.
    _refreshTimer ??= Timer(const Duration(milliseconds: 200), () {
      _refreshTimer = null;
      unawaited(refresh());
    });
  }

  void onPushReceived() => _invalidate(null);

  void _detachSocket() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _socket.off('notification:new', _invalidate);
    _socket.off('connect', _invalidate);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _invalidate(null);
  }

  bool _current(int generation) =>
      !_disposed &&
      _active &&
      generation == _generation &&
      _epoch == _auth.epoch;

  Future<bool> _enqueue(Future<bool> Function(int) action) {
    final generation = _generation;
    final result = _tail.then<bool>((_) async {
      if (!_current(generation)) return false;
      return action(generation);
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<void> refresh() => _enqueue((epoch) => _load(epoch, 1));
  Future<void> loadMore() =>
      _enqueue((epoch) async => hasMore && await _load(epoch, _page + 1));
  Future<void> retry() => _enqueue((epoch) => _load(epoch, _failedPage));

  Future<bool> _load(int epoch, int page) async {
    loading = true;
    error = null;
    notifyListeners();
    try {
      final result = await _service.list(page);
      if (!_current(epoch)) return false;
      if (page == 1) _items.clear();
      for (final item in result.items) {
        _items[item.id] = item;
      }
      _page = page;
      hasMore = result.hasMore;
      unreadCount = result.unread;
      return true;
    } catch (_) {
      if (_current(epoch)) {
        _failedPage = page;
        error = 'Could not load notifications.';
      }
      return false;
    } finally {
      if (_current(epoch)) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<bool> markRead(AppNotification item) => _enqueue((epoch) async {
        if (!(_items[item.id] ?? item).unread) return true;
        try {
          final saved = await _service.markRead(item.id);
          if (!_current(epoch)) return false;
          // If a refresh removed this item, reconcile the count with the server.
          if (_items.containsKey(item.id)) {
            _items[item.id] = saved;
            if (unreadCount > 0) unreadCount--;
            notifyListeners();
          } else {
            await _load(epoch, 1);
          }
          return _current(epoch);
        } catch (_) {
          return false;
        }
      });

  Future<bool> markAll() => _enqueue((epoch) async {
        markingAll = true;
        notifyListeners();
        try {
          await _service.markAll();
          return _current(epoch) && await _load(epoch, 1);
        } catch (_) {
          return false;
        } finally {
          if (_current(epoch)) {
            markingAll = false;
            notifyListeners();
          }
        }
      });

  @override
  void dispose() {
    _disposed = true;
    _detachSocket();
    _auth.removeListener(_sessionChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
