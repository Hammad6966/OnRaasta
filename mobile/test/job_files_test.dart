import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:onraasta/features/shared/job_files_screen.dart';
import 'package:onraasta/services/api_service.dart';
import 'package:onraasta/services/auth_service.dart';
import 'package:onraasta/services/job_files_service.dart';

import 'bidding_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const id = '00000000000000000000000a';
  late BiddingAdapter adapter;
  late ApiService api;
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    adapter = BiddingAdapter();
    api = ApiService.forTesting(AuthService.forTesting(Dio()));
    api.dio.httpClientAdapter = adapter;
  });

  testWidgets(
      'receipt action follows the saved job status and photo access errors recover',
      (tester) async {
    var status = 'disputed';
    var denyPhotos = true;
    adapter.respond = (request) async {
      if (request.path.endsWith('/photos')) {
        return denyPhotos
            ? apiResponse(null, status: 403, success: false)
            : apiResponse([]);
      }
      expect(request.path, '/jobs/$id');
      return apiResponse({'_id': id, 'status': status});
    };
    await tester
        .pumpWidget(MaterialApp(home: JobFilesScreen(jobId: id, api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Download or share receipt'), findsNothing);
    expect(
        find.text('Your account cannot perform this action.'), findsOneWidget);
    status = 'completed';
    denyPhotos = false;
    await tester.tap(find.byTooltip('Refresh job files'));
    await tester.pumpAndSettle();
    expect(find.text('No current photos for this job.'), findsOneWidget);
    expect(find.text('Download or share receipt'), findsOneWidget);
    expect(find.textContaining('Payment status is unverified'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test(
      'downloads receipt as protected bytes and rejects an unexpected MIME type',
      () async {
    final service = JobFilesService(dio: api.dio);
    adapter.respond = (request) async {
      expect(request.path, '/jobs/$id/receipt');
      expect(request.responseType, ResponseType.bytes);
      return ResponseBody.fromString('%PDF-1.4 fixture', 200, headers: {
        Headers.contentTypeHeader: ['application/pdf']
      });
    };
    expect(String.fromCharCodes(await service.receipt(id)), '%PDF-1.4 fixture');
    adapter.respond =
        (_) async => ResponseBody.fromString('<html>', 200, headers: {
              Headers.contentTypeHeader: ['text/html']
            });
    await expectLater(service.receipt(id), throwsFormatException);
  });
}
