import 'package:dio/dio.dart';
import '../models/bid_model.dart';
import 'api_service.dart';
import 'foreground_location.dart';
import 'socket_service.dart';

class MechanicService {
  static final instance = MechanicService();
  Future<Object?> _get(String path, [Map<String, dynamic>? query]) async {
    final Response<dynamic> response;
    try {
      response =
          await ApiService.instance.dio.get(path, queryParameters: query);
    } on DioException catch (error) {
      if (error.response?.statusCode == 401) {
        throw const SocketFailure(
            'Session expired. Please sign in again.', 401);
      }
      if (error.response?.statusCode == 403) {
        throw const SocketFailure(
            'Mechanic access denied. Check account approval and status.', 403);
      }
      rethrow;
    }
    final envelope = objectMap(response.data);
    if (envelope['success'] != true) {
      throw const SocketFailure(
          'Server returned invalid mechanic information.');
    }
    return envelope['data'];
  }

  Future<Map<String, dynamic>> profile() async {
    final data = objectMap(await _get('/mechanics/profile'));
    if (objectId(data['_id']) == null || data['isApproved'] is! bool) {
      throw const SocketFailure('Mechanic profile is unavailable.');
    }
    return data;
  }

  Future<List<dynamic>> requests() async {
    final data = await _get('/mechanics/requests');
    if (data is! List) {
      throw const SocketFailure('Invalid nearby requests response.');
    }
    return data;
  }

  Future<void> declineRequest(String jobId) async {
    try {
      final response =
          await ApiService.instance.dio.patch('/jobs/$jobId/decline');
      if (objectMap(response.data)['success'] != true) {
        throw const SocketFailure(
            'Decline could not be confirmed. Please retry.');
      }
    } on DioException catch (error) {
      final data = objectMap(error.response?.data);
      throw SocketFailure(
          textValue(data['message']) ??
              'Unable to decline this request. Check your connection and try again.',
          error.response?.statusCode);
    }
  }

  Future<int> nearbyCount(GpsPoint point) async {
    if (!point.valid) {
      throw const LocationFailure(
          'Valid location is required for nearby discovery.');
    }
    final data = objectMap(await _get('/mechanics/nearby', point.toJson()));
    final count = data['availableCount'];
    if (count is! int || count < 0) {
      throw const SocketFailure('Invalid nearby mechanics response.');
    }
    return count;
  }
}
