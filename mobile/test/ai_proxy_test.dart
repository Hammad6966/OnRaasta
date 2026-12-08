import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:onraasta/services/ai_service.dart';
import 'package:onraasta/services/api_service.dart';

import 'bidding_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('text and estimates use the same mobile session and backend origin',
      () async {
    final claims = base64Url.encode(utf8.encode(jsonEncode({
      'exp': DateTime.now()
              .add(const Duration(minutes: 5))
              .millisecondsSinceEpoch ~/
          1000,
    })));
    final token = 'eyJhbGciOiJIUzI1NiJ9.$claims.fixture';
    FlutterSecureStorage.setMockInitialValues({'access_token': token});
    final dio = ApiService.instance.dio;
    final original = dio.httpClientAdapter;
    final adapter = BiddingAdapter();
    final direct = BiddingAdapter()
      ..respond = (_) async => throw StateError('Direct AI path called');
    final directClient = Dio()..httpClientAdapter = direct;
    addTearDown(() => dio.httpClientAdapter = original);
    dio.httpClientAdapter = adapter;
    final ai = AiService(diagnosisClient: directClient);
    adapter.respond = (options) async => ResponseBody.fromString(
          jsonEncode(options.path.endsWith('/text')
              ? {'fault_class': 'unknown', 'confidence': 0.43}
              : {
                  'fault_class': 'dead_battery',
                  'currency': 'PKR',
                  'indicative': true,
                  'cost_range': {'min_pkr': 1000, 'max_pkr': 2000}
                }),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType]
          },
        );

    expect((await ai.diagnoseBreakdown('tyre puncture'))['confidence'], 0.43);
    expect(await ai.repairEstimate('dead_battery'), (min: 1000, max: 2000));
    expect(adapter.requests.map((request) => request.uri.path),
        ['/api/ai/diagnose/text', '/api/ai/estimate']);
    expect(adapter.requests.first.data, {'text': 'tyre puncture'});
    expect(
        adapter.requests.last.queryParameters, {'fault_class': 'dead_battery'});
    for (final request in adapter.requests) {
      expect(request.headers['Authorization'], 'Bearer $token');
      expect(
          request.headers.keys
              .any((name) => name.toLowerCase() == 'x-internal-api-key'),
          isFalse);
    }
    expect(direct.requests, isEmpty);
  });
}
