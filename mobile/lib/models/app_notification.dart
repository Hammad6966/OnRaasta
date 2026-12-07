import 'bid_model.dart';

class AppNotification {
  final String id, type, title, message;
  final String? jobId;
  final DateTime createdAt;
  final DateTime? readAt;

  AppNotification.fromJson(Object? value) : this._(objectMap(value));

  AppNotification._(Map<String, dynamic> data)
      : id = objectId(data['_id']) ?? (throw const FormatException()),
        type = textValue(data['type']) ?? (throw const FormatException()),
        title = textValue(data['title']) ?? (throw const FormatException()),
        message = textValue(data['message']) ?? (throw const FormatException()),
        jobId = objectId(data['jobId']),
        createdAt = DateTime.parse(data['createdAt'] as String),
        readAt = data['readAt'] == null
            ? null
            : DateTime.parse(data['readAt'] as String);

  bool get unread => readAt == null;
}
