import 'dart:math';

import 'package:dio/dio.dart';
import '../core/constants/api_constants.dart';
import '../models/bid_model.dart';
import 'api_service.dart';
import 'driver_navigation.dart';
import 'foreground_location.dart';
import 'job_contact_service.dart';

String safetyRequestId() {
  final random = Random.secure();
  return List.generate(
      16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

String? emergencyContactNumber(String raw) {
  final pakistani = pakistaniDialNumber(raw);
  if (pakistani != null) return pakistani;
  final compact = raw.replaceAll(RegExp(r'[\s()-]'), '');
  final number = RegExp(r'^0[1-9]\d{8,9}$').hasMatch(compact)
      ? '+92${compact.substring(1)}'
      : compact.startsWith('00')
          ? '+${compact.substring(2)}'
          : compact.startsWith('+')
              ? compact
              : '+$compact';
  return RegExp(r'^\+[1-9]\d{9,14}$').hasMatch(number) ? number : null;
}

Uri? safetyMapLink(GpsPoint? point) {
  if (point == null || !point.fresh) return null;
  return Uri.https('www.google.com', '/maps/search/', {
    'api': '1',
    'query': '${point.lat},${point.lng}',
  });
}

String emergencyMessage(GpsPoint? point) {
  final map = safetyMapLink(point);
  return map == null
      ? 'I need help. Please call me. My current location is unavailable.'
      : 'I need help. Please call me. My location when I opened this message: $map';
}

Uri emergencySmsUri(String number, GpsPoint? point) => Uri(
    scheme: 'sms',
    path: number,
    query: 'body=${Uri.encodeComponent(emergencyMessage(point))}');

class SosAlert {
  SosAlert.fromJson(Object? value) : this._(objectMap(value));
  SosAlert._(Map<String, dynamic> data)
      : id = objectId(data['_id']) ?? (throw const FormatException()),
        status = textValue(data['status']) ?? (throw const FormatException()),
        createdAt = DateTime.parse(data['createdAt'] as String),
        coordinates = data['locationUnavailable'] == true
            ? null
            : breakdownCoordinates(data['location']);
  final String id, status;
  final DateTime createdAt;
  final ({double lat, double lng})? coordinates;
  bool get active => status == 'active';
}

class LocationShare {
  LocationShare.fromJson(Object? value) : this._(objectMap(value));
  LocationShare._(Map<String, dynamic> data)
      : id = objectId(data['_id']) ?? (throw const FormatException()),
        expiresAt = DateTime.parse(data['expiresAt'] as String),
        lastUpdateAt = DateTime.tryParse(textValue(data['lastUpdateAt']) ?? ''),
        token = textValue(data['token']);
  final String id;
  final DateTime expiresAt;
  final DateTime? lastUpdateAt;
  final String? token;

  Uri? get link {
    final value = token;
    if (value == null || !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(value)) {
      return null;
    }
    return Uri.parse(ApiConstants.socketUrl)
        .replace(path: '/share/location', fragment: value);
  }
}

class SafetyService {
  SafetyService({Dio? dio}) : _client = dio;
  final Dio? _client;
  Dio get _dio => _client ?? ApiService.instance.dio;

  Object? _data(Response response) {
    final value = objectMap(response.data);
    if (value['success'] != true) throw const FormatException();
    return value['data'];
  }

  Map<String, dynamic> _point(GpsPoint point) => {
        ...point.toJson(),
        'observedAt': point.observedAt.toUtc().toIso8601String(),
        if (point.accuracy case final accuracy?) 'accuracy': accuracy,
      };

  Future<SosAlert> record(String requestId, GpsPoint? point,
          {String? jobId}) async =>
      SosAlert.fromJson(_data(await _dio.post('/sos', data: {
        'requestId': requestId,
        'location': point != null && point.fresh ? _point(point) : null,
        if (jobId != null) 'jobId': jobId,
      })));

  Future<SosAlert?> activeAlert() async {
    final data = _data(await _dio.get('/sos/active'));
    return data == null ? null : SosAlert.fromJson(data);
  }

  Future<List<SosAlert>> history() async =>
      (_data(await _dio.get('/sos')) as List).map(SosAlert.fromJson).toList();

  Future<SosAlert> cancelAlert(String id) async =>
      SosAlert.fromJson(_data(await _dio.patch('/sos/$id/cancel')));

  Future<List<Map<String, dynamic>>> contacts() async {
    final data = objectMap(_data(await _dio.get('/users/profile')));
    return (data['emergencyContacts'] as List? ?? []).map(objectMap).toList();
  }

  Future<LocationShare> startShare(int minutes) async => LocationShare.fromJson(
      _data(await _dio.post('/location-shares', data: {'minutes': minutes})));

  Future<LocationShare?> activeShare() async {
    final data = _data(await _dio.get('/location-shares/active'));
    return data == null ? null : LocationShare.fromJson(data);
  }

  Future<LocationShare> updateShare(String id, GpsPoint point) async =>
      LocationShare.fromJson(_data(await _dio
          .patch('/location-shares/$id/location', data: _point(point))));

  Future<void> revokeShare(String id) async {
    _data(await _dio.delete('/location-shares/$id'));
  }
}
