import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:onraasta/features/shared/job_dispute_screen.dart';
import 'package:onraasta/services/api_service.dart';
import 'package:onraasta/services/auth_service.dart';

import 'bidding_fixtures.dart';
import 'presence_fixtures.dart';

const jobId = '000000000000000000000001';
const open = {
  'status': 'open',
  'reason': 'Repair concern',
  'description': 'Work was interrupted',
  'createdAt': '2026-01-01T10:00:00Z',
};

void main() {
  late BiddingAdapter adapter;
  late FakePresenceSocket socket;
  late ApiService api;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    adapter = BiddingAdapter();
    socket = FakePresenceSocket();
    api = ApiService.forTesting(AuthService.forTesting(Dio()));
    api.dio.httpClientAdapter = adapter;
  });

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: JobDisputeScreen(jobId: jobId, api: api, socket: socket),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('Driver validates and explicitly confirms filing',
      (tester) async {
    var filed = false;
    adapter.respond = (request) async {
      if (request.method == 'POST') {
        expect(request.path, '/disputes');
        expect(
            request.data,
            {...open}
              ..remove('status')
              ..remove('createdAt')
              ..['jobId'] = jobId);
        filed = true;
        return apiResponse(open, status: 201);
      }
      return apiResponse({'canRaise': !filed, 'dispute': filed ? open : null});
    };
    await show(tester);
    await tester.tap(find.text('Raise dispute'));
    await tester.pumpAndSettle();
    expect(find.text('Enter at least 3 characters.'), findsNWidgets(2));
    await tester.enterText(find.byType(TextFormField).at(0), 'Repair concern');
    await tester.enterText(
        find.byType(TextFormField).at(1), 'Work was interrupted');
    await tester.tap(find.text('Raise dispute'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Go back'));
    await tester.pumpAndSettle();
    expect(filed, isFalse);
    await tester.tap(find.text('Raise dispute'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit'));
    await tester.pumpAndSettle();
    expect(filed, isTrue);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Raise dispute'), findsNothing);
  });

  testWidgets('view-only case refreshes after a matching notification',
      (tester) async {
    var resolved = false;
    adapter.respond = (_) async => apiResponse({
          'canRaise': false,
          'dispute': resolved
              ? {
                  ...open,
                  'status': 'resolved',
                  'decision': 'driver',
                  'explanation': 'Reviewed the evidence',
                  'resolvedAt': '2026-01-01T12:00:00Z'
                }
              : open,
        });
    await show(tester);
    expect(find.byType(TextFormField), findsNothing);
    resolved = true;
    socket.fire('notification:new',
        {'type': 'dispute_resolved', 'jobId': 'another-job'});
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
    socket
        .fire('notification:new', {'type': 'dispute_resolved', 'jobId': jobId});
    await tester.pumpAndSettle();
    expect(find.text('Reviewed the evidence'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(socket.listeners['notification:new'], isEmpty);
    expect(socket.listeners['connect'], isEmpty);
  });

  testWidgets(
      'denied reads show an error and a successful retry shows an empty case',
      (tester) async {
    adapter.respond =
        (_) async => apiResponse(null, status: 403, success: false);
    await show(tester);
    expect(
        find.text('Your account cannot perform this action.'), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
    adapter.respond =
        (_) async => apiResponse({'canRaise': false, 'dispute': null});
    await tester.tap(find.text('Refresh and retry'));
    await tester.pumpAndSettle();
    expect(
        find.text('No dispute has been filed for this job.'), findsOneWidget);
  });
}
