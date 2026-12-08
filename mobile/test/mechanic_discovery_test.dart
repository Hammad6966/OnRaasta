import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:onraasta/services/api_service.dart';
import 'package:onraasta/services/foreground_location.dart';
import 'package:onraasta/services/mechanic_service.dart';
import 'package:onraasta/services/socket_service.dart';
import 'bidding_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpClientAdapter original;
  late BiddingAdapter adapter;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    original = ApiService.instance.dio.httpClientAdapter;
    adapter = BiddingAdapter();
    ApiService.instance.dio.httpClientAdapter = adapter;
  });
  tearDown(() => ApiService.instance.dio.httpClientAdapter = original);
  test(
      'profile authentication errors request sign-in instead of claiming reconnect recovery',
      () async {
    adapter.respond =
        (_) async => apiResponse(null, status: 401, success: false);
    await expectLater(
        MechanicService.instance.profile(),
        throwsA(isA<SocketFailure>()
            .having((error) => error.status, 'status', 401)
            .having((error) => error.message, 'message', contains('sign in'))));
  });
  test('nearby sends the actual driver coordinates and reads only a count',
      () async {
    adapter.respond = (_) async => apiResponse({
          'availableCount': 2,
          'legacy': {'lat': 31.2, 'lng': 74.3},
        });
    final result = await MechanicService.instance.nearbyCount(GpsPoint(31, 74));
    expect(adapter.requests.single.queryParameters, {'lat': 31.0, 'lng': 74.0});
    expect(result, 2);
  });
  test('empty nearby result is legitimate and malformed response is an error',
      () async {
    adapter.respond = (_) async => apiResponse({'availableCount': 0});
    expect(await MechanicService.instance.nearbyCount(GpsPoint(31, 74)), 0);
    for (final malformed in [
      [],
      {'availableCount': -1},
      {'availableCount': '2'}
    ]) {
      adapter.respond = (_) async => apiResponse(malformed);
      await expectLater(MechanicService.instance.nearbyCount(GpsPoint(31, 74)),
          throwsA(isA<SocketFailure>()));
    }
  });
  test('network failures and invalid driver GPS do not produce fake results',
      () async {
    adapter.respond =
        (_) async => apiResponse(null, status: 503, success: false);
    await expectLater(MechanicService.instance.nearbyCount(GpsPoint(31, 74)),
        throwsA(isA<DioException>()));
    await expectLater(MechanicService.instance.nearbyCount(GpsPoint(0, 0)),
        throwsA(isA<LocationFailure>()));
    expect(adapter.requests, hasLength(1));
  });
}
