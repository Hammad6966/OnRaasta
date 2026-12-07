import 'package:dio/dio.dart';
import '../models/app_notification.dart';
import '../models/bid_model.dart';
import 'api_service.dart';

String? notificationIdFrom(Object? value) =>
    value is String && RegExp(r'^[a-f0-9]{24}$').hasMatch(value) ? value : null;

class NotificationService {
  NotificationService({Dio? client}) : _client = client;
  final Dio? _client;
  Dio get _dio => _client ?? ApiService.instance.dio;

  Future<({List<AppNotification> items, int unread, bool hasMore})> list(
      int page) async {
    final response =
        await _dio.get('/notifications', queryParameters: {'page': page});
    final body = objectMap(response.data);
    final data = body['data'];
    final unread = body['unreadCount'];
    final more = objectMap(body['pagination'])['hasMore'];
    if (body['success'] != true ||
        data is! List ||
        unread is! int ||
        unread < 0 ||
        more is! bool) {
      throw const FormatException();
    }
    return (
      items: data.map(AppNotification.fromJson).toList(),
      unread: unread,
      hasMore: more
    );
  }

  Future<AppNotification> markRead(String id) async {
    final response = await _dio.patch('/notifications/$id/read');
    final body = objectMap(response.data);
    if (body['success'] != true) throw const FormatException();
    final item = AppNotification.fromJson(body['data']);
    if (item.id != id || item.unread) throw const FormatException();
    return item;
  }

  Future<AppNotification> getById(String id) async {
    if (notificationIdFrom(id) == null) throw const FormatException();
    final body = objectMap((await _dio.get('/notifications/$id')).data);
    if (body['success'] != true) throw const FormatException();
    final item = AppNotification.fromJson(body['data']);
    if (item.id != id) throw const FormatException();
    return item;
  }

  Future<void> markAll() async {
    final response = await _dio.patch('/notifications/read-all');
    if (objectMap(response.data)['success'] != true) {
      throw const FormatException();
    }
  }
}
