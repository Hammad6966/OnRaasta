import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:onraasta/models/app_notification.dart';
import 'package:onraasta/providers/notification_controller.dart';
import 'package:onraasta/services/auth_service.dart';
import 'package:onraasta/services/notification_service.dart';
import 'presence_fixtures.dart';

typedef _Page = ({List<AppNotification> items, int unread, bool hasMore});

AppNotification _item(String id, {bool read = false}) =>
    AppNotification.fromJson({
      '_id': id.padLeft(24, '0'),
      'title': 'New bid',
      'message': 'A mechanic placed a bid.',
      'type': 'bid_received',
      'createdAt': '2026-12-07T10:00:00Z',
      if (read) 'readAt': '2026-12-07T11:00:00Z',
    });

class _Auth extends AuthService {
  _Auth() : super.forTesting(Dio());
  int generation = 0;
  @override
  int get epoch => generation;

  void session(String? accountRole) {
    generation++;
    role = accountRole;
    status = accountRole == null
        ? SessionStatus.signedOut
        : SessionStatus.authenticated;
    notifyListeners();
  }
}

class _Notifications extends NotificationService {
  late Future<_Page> Function(int) readPage;

  @override
  Future<_Page> list(int page) => readPage(page);

  @override
  Future<AppNotification> markRead(String id) async => _item(id, read: true);
}

void main() {
  testWidgets(
      'deduplicates pages and push/socket refreshes, and isolates sessions',
      (tester) async {
    final auth = _Auth();
    final socket = FakePresenceSocket();
    final api = _Notifications();
    final state = NotificationController(auth, api, socket);
    var calls = 0;
    api.readPage = (page) async {
      calls++;
      return (
        items: [_item('1'), if (page == 2) _item('2')],
        unread: 2,
        hasMore: page == 1,
      );
    };
    auth.session('user');
    await tester.pump();
    expect(state.unreadCount, 2);
    await state.loadMore();
    expect(state.items.length, 2);
    expect(await state.markRead(state.items.first), isTrue);
    expect(state.items.first.unread, isFalse);
    expect(state.unreadCount, 1);
    socket.fire('notification:new');
    socket.fire('notification:new');
    state.onPushReceived();
    await tester.pump(const Duration(milliseconds: 201));
    expect(calls, 3);
    expect(state.items.length, 1);

    final latePage = Completer<_Page>();
    api.readPage = (_) => latePage.future;
    final pending = state.refresh();
    await tester.pump();
    auth.session(null);
    expect(state.items, isEmpty);
    expect(state.unreadCount, 0);
    expect(socket.listeners['notification:new'], isEmpty);

    api.readPage =
        (_) async => (items: [_item('3')], unread: 1, hasMore: false);
    auth.session('mechanic');
    await tester.pump();
    latePage.complete((items: [_item('1')], unread: 2, hasMore: true));
    await pending;
    expect(state.items.single.id, _item('3').id);
    expect(state.unreadCount, 1);
    state.dispose();
    auth.dispose();
  });
}
