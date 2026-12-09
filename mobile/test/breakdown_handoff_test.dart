import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show GoogleMap;
// The Maps plugin's existing platform interface is used only to isolate native UI.
// ignore: depend_on_referenced_packages
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart';
import 'package:onraasta/core/widgets/onraasta_button.dart';
import 'package:onraasta/features/user/mechanics_found_screen.dart';
import 'package:onraasta/features/user/report_breakdown_screen.dart';
import 'package:onraasta/services/ai_service.dart';
import 'package:onraasta/services/api_service.dart';
import 'package:onraasta/services/breakdown_speech_service.dart';
import 'package:onraasta/services/job_files_service.dart';
import 'package:onraasta/services/socket_service.dart';

class _MapPlatform extends GoogleMapsFlutterPlatform {
  @override
  Widget buildViewWithConfiguration(
    int creationId,
    PlatformViewCreatedCallback onPlatformViewCreated, {
    required MapWidgetConfiguration widgetConfiguration,
    MapConfiguration mapConfiguration = const MapConfiguration(),
    MapObjects mapObjects = const MapObjects(),
  }) =>
      const SizedBox();
}

class _JobFiles extends JobFilesService {
  final uploads = <(String, int)>[];
  bool rejectNext = false;
  @override
  Future<void> upload(String jobId, int slot, File file) async {
    uploads.add((jobId, slot));
    if (rejectNext) {
      rejectNext = false;
      throw StateError('Fixture upload interrupted');
    }
  }
}

final descriptionField = find.byWidgetPredicate((widget) =>
    widget is TextField && widget.key != const Key('breakdown-address'));

class _ApiAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  Future<ResponseBody> Function(RequestOptions)? respond;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    return respond!(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(dynamic body, {int status = 201}) =>
    ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType]
    });

class _Speech implements BreakdownSpeechService {
  SpeechProblem? preparationError;
  int cancels = 0, stops = 0, settings = 0;
  String? finalWords, selectedLocale;
  void Function(String, bool)? transcript;
  ValueChanged<SpeechProblem>? failure;
  VoidCallback? done;

  @override
  Future<List<SpeechLanguage>> prepare() async {
    if (preparationError case final error?) throw error;
    return breakdownSpeechLanguages(['en-US', 'ur_PK']);
  }

  @override
  Future<void> listen({
    required String locale,
    required void Function(String words, bool isFinal) onText,
    required VoidCallback onListening,
    required VoidCallback onDone,
    required ValueChanged<SpeechProblem> onError,
  }) async {
    selectedLocale = locale;
    transcript = onText;
    failure = onError;
    done = onDone;
    onListening();
  }

  @override
  Future<void> stop() async {
    stops++;
    if (finalWords case final words?) transcript?.call(words, true);
    done?.call();
  }

  @override
  Future<void> cancel() async {
    cancels++;
  }

  @override
  Future<bool> openSettings() async {
    settings++;
    return true;
  }
}

class _Diagnosis extends AiService {
  final texts = <String>[];
  bool unavailable = false;
  String fault = 'dead_battery';
  bool photoUnavailable = false;
  String? pilotPhotoOutcome;
  int analyzedPhotos = 0;
  final estimateFaults = <String>[];
  bool estimateUnavailable = false;

  @override
  Future<({int min, int max})?> repairEstimate(String faultClass) async {
    estimateFaults.add(faultClass);
    return estimateUnavailable ? null : (min: 500, max: 1500);
  }

  @override
  Future<Map<String, dynamic>> diagnosePhotos(List<File> photos,
      {CancelToken? cancelToken}) async {
    analyzedPhotos = photos.length;
    if (photoUnavailable) throw StateError('Photo analysis unavailable');
    if (pilotPhotoOutcome case final outcome?) {
      final sawFlat = outcome == 'flat_detected';
      return {
        'source': 'flat-tyre-pilot-onnx',
        'combined_fault_class': sawFlat ? 'flat_tire' : 'unknown',
        'photo_outcomes': [outcome],
        'detections': [
          if (sawFlat)
            {
              'class': 'flat_tire',
              'model': 'pilot',
              'confidence': .91,
              'image_index': 0,
              'bbox': [1, 2, 55, 60]
            },
        ],
      };
    }
    return {
      'source': 'colcar-onnx',
      'combined_fault_class': 'flat_tire',
      'detections': [
        {
          'class': 'tire_flat',
          'model': 'car',
          'confidence': .91,
          'image_index': 0,
          'bbox': [1, 2, 55, 60]
        },
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> diagnoseBreakdown(String text,
      {CancelToken? cancelToken}) async {
    texts.add(text);
    if (unavailable) throw StateError('Diagnosis unavailable');
    return {
      'fault_class': fault,
      'confidence': .88,
      'cost_range': {'min_pkr': 700, 'max_pkr': 1600},
      'skill_required': 'Electrician',
    };
  }
}

class _FixturePhoto extends Fake implements File {
  static final _bytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/n9sAAAAASUVORK5CYII=',
  );

  @override
  String get path => 'fixture.png';

  @override
  Future<int> length() async => _bytes.length;

  @override
  Future<Uint8List> readAsBytes() async => _bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _ApiAdapter adapter;
  late HttpClientAdapter originalAdapter;
  late GoogleMapsFlutterPlatform originalMaps;
  late GoRouter router;
  late _Speech speech;
  late _Diagnosis diagnosis;
  late _JobFiles files;
  Map<String, dynamic>? receivedJob;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'access_token': 'test-token'});
    originalAdapter = ApiService.instance.dio.httpClientAdapter;
    adapter = _ApiAdapter();
    ApiService.instance.dio.httpClientAdapter = adapter;
    originalMaps = GoogleMapsFlutterPlatform.instance;
    GoogleMapsFlutterPlatform.instance = _MapPlatform();
    receivedJob = null;
    speech = _Speech();
    diagnosis = _Diagnosis();
    files = _JobFiles();
    router = GoRouter(routes: [
      GoRoute(
          path: '/',
          builder: (_, __) => ReportBreakdownScreen(
              speech: speech,
              aiService: diagnosis,
              jobFiles: files,
              photoPicker: () async => _FixturePhoto())),
      GoRoute(
        path: '/mechanics-found',
        builder: (_, state) {
          receivedJob = state.extra as Map<String, dynamic>;
          return const Scaffold(body: Text('Mechanics destination'));
        },
      ),
      GoRoute(path: '/login', builder: (_, __) => const Scaffold()),
    ]);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/geolocator'),
      (call) async => call.method == 'getCurrentPosition'
          ? {
              'latitude': 33.6844,
              'longitude': 73.0479,
              'timestamp': DateTime.now().millisecondsSinceEpoch,
              'accuracy': 10.0,
              'altitude': 0.0,
              'altitude_accuracy': 0.0,
              'heading': 0.0,
              'heading_accuracy': 0.0,
              'speed': 0.0,
              'speed_accuracy': 0.0,
              'is_mocked': true,
            }
          : 2, // Controlled foreground permission and device position; no native GPS.
    );
    // Supply font assets in memory so button rendering never fetches fonts.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (message) async {
      final name = utf8.decode(message!.buffer.asUint8List());
      if (name == 'AssetManifest.bin') {
        return const StandardMessageCodec().encodeMessage({
          'DMSans-Medium.ttf': [
            {'asset': 'DMSans-Medium.ttf'}
          ],
        });
      }
      return ByteData(0);
    });
  });

  tearDown(() {
    router.dispose();
    SocketService().disconnect();
    ApiService.instance.dio.httpClientAdapter = originalAdapter;
    GoogleMapsFlutterPlatform.instance = originalMaps;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('flutter.baseflow.com/geolocator'), null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', null);
  });

  Future<void> goToStep(WidgetTester tester, int step) async {
    var current = int.parse(tester
        .widget<Text>(find.textContaining(RegExp(r'^Step [1-5] of 5$')))
        .data![5]);
    while (current != step) {
      await tester.tap(find.text(current < step ? 'Continue' : 'Back'));
      current += current < step ? 1 : -1;
      await tester.pump();
    }
  }

  Future<Future<void> Function()> openReport(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    await goToStep(tester, 2);
    // Three characters avoid scheduling an unrelated diagnosis request.
    await tester.enterText(descriptionField, 'SOS');
    final press = tester
        .widget<OnRaastaButton>(
            find.byType(OnRaastaButton, skipOffstage: false))
        .onPressed!;
    return () async {
      press();
      await tester.pump(const Duration(milliseconds: 300));
      final confirm = find.text('Confirm and find mechanics');
      if (confirm.evaluate().isNotEmpty) {
        await tester.tap(confirm);
        await tester.pump(const Duration(milliseconds: 300));
      }
    };
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  }

  Future<void> waitForRequest(WidgetTester tester) async {
    for (var i = 0; i < 10 && adapter.requests.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> tapVoice(WidgetTester tester, Finder control) async {
    if (control.evaluate().isEmpty) {
      for (var step = 1; step <= 5 && control.evaluate().isEmpty; step++) {
        await goToStep(tester, step);
      }
    }
    await tester.ensureVisible(control);
    await tester.pumpAndSettle();
    await tester.tap(control);
    await tester.pumpAndSettle();
  }

  Future<void> startVoice(WidgetTester tester) async {
    await tapVoice(tester, find.byTooltip('Voice input'));
    await tapVoice(tester, find.text('Start listening'));
  }

  String description(WidgetTester tester) =>
      tester.widget<TextField>(descriptionField).controller!.text;

  testWidgets('narrow breakdown steps keep the draft with enlarged text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp.router(
      routerConfig: router,
      builder: (context, child) => MediaQuery(
        data:
            MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.6)),
        child: child!,
      ),
    ));
    await tester.pumpAndSettle();
    await goToStep(tester, 2);
    await tester.ensureVisible(descriptionField);
    await tester.enterText(descriptionField, 'SOS');
    await goToStep(tester, 5);
    expect(find.text('Review your request'), findsOneWidget);
    expect(find.text('SOS'), findsOneWidget);
    await goToStep(tester, 2);
    expect(description(tester), 'SOS');
    expect(adapter.requests, isEmpty);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  test('voice language choices use only exposed English and Urdu locales', () {
    expect(breakdownSpeechLanguages(['fr-FR', 'en_US']),
        [(id: 'en_US', label: 'English')]);
    expect(breakdownSpeechLanguages(['ur-IN', 'ur_PK', 'en-GB']),
        [(id: 'en-GB', label: 'English'), (id: 'ur_PK', label: 'Urdu')]);
    expect(breakdownSpeechLanguages(['fr-FR']), isEmpty);
  });

  testWidgets(
      'voice adds the final transcript once and preserves edited description text',
      (tester) async {
    await openReport(tester);
    await startVoice(tester);
    expect(speech.selectedLocale, 'en-US');
    speech.transcript?.call('Car will', false);
    await tester.pump(const Duration(seconds: 1));
    speech.transcript?.call('Car will not start', false);
    await tester.pump(const Duration(seconds: 1));
    expect(diagnosis.texts, isEmpty);
    expect(description(tester), 'SOS');

    speech.finalWords = 'Car will not start';
    await tapVoice(tester, find.widgetWithText(TextButton, 'Stop listening'));
    expect(speech.stops, 1);
    expect(description(tester), 'SOS');
    final accept = find.text('Add to description');
    await tester.ensureVisible(accept);
    await tester.pumpAndSettle();
    await tester.tap(accept);
    await tester.pump();
    expect(description(tester), 'SOS\nCar will not start');
    expect(diagnosis.texts, isEmpty);
    await tester.pump(const Duration(milliseconds: 799));
    expect(diagnosis.texts, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(diagnosis.texts, ['SOS\nCar will not start']);
    await goToStep(tester, 4);
    expect(find.textContaining('Electrician'), findsOneWidget);
    expect(adapter.requests, isEmpty);
    await finish(tester);
  });

  testWidgets('voice reports denied permissions and speech service failure',
      (tester) async {
    await openReport(tester);
    speech.preparationError = SpeechProblem.blocked;
    await tapVoice(tester, find.byTooltip('Voice input'));
    expect(find.text(SpeechProblem.blocked.message), findsOneWidget);
    await tapVoice(tester, find.text('Open Settings'));
    expect(speech.settings, 1);
    speech.preparationError = null;
    await tapVoice(tester, find.text('Retry voice input'));
    await tapVoice(tester, find.byType(DropdownButton<String>));
    await tester.tap(find.text('Urdu').last);
    await tester.pumpAndSettle();
    await tapVoice(tester, find.text('Start listening'));
    expect(speech.selectedLocale, 'ur_PK');
    speech.failure?.call(SpeechProblem.language);
    await tester.pumpAndSettle();
    expect(find.textContaining('English selected.'), findsOneWidget);
    await tapVoice(tester, find.text('Start listening'));
    expect(speech.selectedLocale, 'en-US');
    speech.failure?.call(SpeechProblem.network);
    await tester.pumpAndSettle();
    expect(find.text(SpeechProblem.network.message), findsOneWidget);
    expect(description(tester), 'SOS');
    expect(diagnosis.texts, isEmpty);
    await finish(tester);
  });

  testWidgets('voice cancels on demand, in the background, and on disposal',
      (tester) async {
    await openReport(tester);
    await startVoice(tester);
    final delayed = speech.transcript!;
    delayed('Discard this', false);
    await tester.pumpAndSettle();
    await tapVoice(tester, find.text('Cancel voice input'));
    expect(speech.cancels, 1);
    delayed('Late final words', true);
    await tester.pumpAndSettle();
    expect(description(tester), 'SOS');

    await startVoice(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(speech.cancels, 2);
    expect(find.text('Add to description'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    await startVoice(tester);
    await finish(tester);
    expect(speech.cancels, 3);
    expect(diagnosis.texts, isEmpty);
  });

  testWidgets('voice times out without applying empty or unconfirmed text',
      (tester) async {
    await openReport(tester);
    await startVoice(tester);
    await tester.pump(const Duration(seconds: 25));
    await tester.pump(const Duration(milliseconds: 900));
    expect(speech.stops, 1);
    expect(find.text(SpeechProblem.timeout.message), findsOneWidget);
    expect(find.text('Add to description'), findsNothing);
    expect(description(tester), 'SOS');
    expect(diagnosis.texts, isEmpty);
    await finish(tester);
  });

  testWidgets('passes the complete saved job and real ID to the route',
      (tester) async {
    final savedJob = {
      '_id': 'saved-job-id',
      'description': 'SOS',
      'location': {'lat': 33.6844, 'lng': 73.0479},
      'aiDiagnosis': {'fault_class': 'dead_battery'},
      'vehicleId': 'saved-vehicle-id',
      'photos': ['https://example.test/photo.png'],
    };
    adapter.respond =
        (_) async => _jsonResponse({'success': true, 'data': savedJob});
    final submit = await openReport(tester);
    await submit();
    await tester.pumpAndSettle();
    expect(receivedJob, savedJob);
    expect(find.text('Mechanics destination'), findsOneWidget);
    expect(adapter.requests.single.path, '/jobs');
    expect(adapter.requests.single.data['description'], 'SOS');
    expect(adapter.requests.single.data['location']['lat'], 33.6844);
    expect(adapter.requests.single.data, contains('aiDiagnosis'));
    await finish(tester);
  });

  testWidgets(
      'corrected pin survives a later GPS fix and requires confirmation',
      (tester) async {
    adapter.respond = (_) async => _jsonResponse({
          'success': true,
          'data': {'_id': 'corrected-request'}
        });
    final submit = await openReport(tester);
    await goToStep(tester, 1);
    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    map.markers.single.onDragEnd!(const LatLng(32.1, 73.1));
    await tester.pumpAndSettle();
    await tapVoice(tester, find.text('Retry GPS location'));
    expect(find.textContaining('Breakdown location selected'), findsOneWidget);
    expect(
        tester
            .widget<GoogleMap>(find.byType(GoogleMap))
            .markers
            .single
            .position,
        const LatLng(32.1, 73.1));
    final address = find.byKey(const Key('breakdown-address'));
    await tester.ensureVisible(address);
    await tester.enterText(address, 'East bridge entrance');
    tester
        .widget<OnRaastaButton>(
            find.byType(OnRaastaButton, skipOffstage: false))
        .onPressed!();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AlertDialog, 'Confirm breakdown location'),
        findsOneWidget);
    expect(find.text('Use the pinned location near East bridge entrance?'),
        findsOneWidget);
    expect(find.textContaining('32.100000'), findsNothing);
    expect(adapter.requests, isEmpty);
    await tester.tap(find.text('Adjust pin'));
    await tester.pumpAndSettle();
    expect(adapter.requests, isEmpty);
    await submit();
    await tester.pumpAndSettle();
    expect(adapter.requests.single.data['location'],
        {'lat': 32.1, 'lng': 73.1, 'address': 'East bridge entrance'});
    await finish(tester);
  });

  testWidgets(
      'optional photo retry reuses the saved request and never resubmits it',
      (tester) async {
    adapter.respond = (_) async => _jsonResponse({
          'success': true,
          'data': {'_id': 'existing-request'}
        });
    final submit = await openReport(tester);
    await goToStep(tester, 3);
    await tapVoice(tester, find.text('Add').first);
    files.rejectNext = true;
    await submit();
    await tester.pumpAndSettle();
    expect(find.text('Request saved'), findsOneWidget);
    expect(receivedJob, isNull);
    await tester.tap(find.text('Retry photos'));
    await tester.pumpAndSettle();
    expect(adapter.requests.map((r) => r.path), ['/jobs']);
    expect(files.uploads, [('existing-request', 0), ('existing-request', 0)]);
    expect(receivedJob?['_id'], 'existing-request');
    await finish(tester);
  });

  testWidgets('includes a model suggestion only after explicit confirmation',
      (tester) async {
    final submit = await openReport(tester);
    adapter.respond = (_) async => _jsonResponse({'success': false});
    await tester.enterText(descriptionField, 'Engine does not crank');
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    await goToStep(tester, 4);
    expect(find.text('AI suggestion'), findsOneWidget);
    await submit();
    await tester.pumpAndSettle();
    expect(adapter.requests.single.data['aiDiagnosis'], isNull);
    await tapVoice(tester, find.text('Confirm suggestion'));
    await submit();
    await tester.pumpAndSettle();
    expect(adapter.requests.last.data['aiDiagnosis']['fault_class'],
        'dead_battery');
    await goToStep(tester, 2);
    await tester.enterText(descriptionField, 'New symptom after editing');
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    await goToStep(tester, 4);
    expect(find.text('Confirm suggestion'), findsOneWidget);
    await finish(tester);
  });

  testWidgets(
      'pilot photo finding reaches job matching only after confirmation',
      (tester) async {
    diagnosis.pilotPhotoOutcome = 'flat_detected';
    final submit = await openReport(tester);
    adapter.respond = (_) async => _jsonResponse({'success': false});
    await goToStep(tester, 3);
    await tapVoice(tester, find.text('Add').first);
    await tapVoice(tester, find.text('Analyze photos'));
    expect(diagnosis.analyzedPhotos, 1);
    expect(diagnosis.estimateFaults, isEmpty);
    expect(find.textContaining('91% model score'), findsOneWidget);
    await goToStep(tester, 5);
    await submit();
    await tester.pumpAndSettle();
    expect(adapter.requests.single.data, isNot(contains('faultClass')));
    await tapVoice(tester, find.text('Confirm flat tyre suggestion'));
    expect(diagnosis.estimateFaults, ['flat_tire']);
    await goToStep(tester, 4);
    expect(find.textContaining('Indicative estimate: PKR 500'), findsOneWidget);
    await submit();
    await tester.pumpAndSettle();
    expect(adapter.requests.last.data['faultClass'], 'flat_tire');
    expect(adapter.requests.last.data['aiDiagnosis'], isNull);
    expect(adapter.requests.last.data, isNot(contains('photos')));
    await goToStep(tester, 3);
    await tapVoice(tester, find.byIcon(Icons.close));
    expect(find.text('Remove confirmed photo suggestion'), findsNothing);
    await finish(tester);
  });

  for (final (outcome, message) in [
    ('no_supported_fault', 'No supported fault detected'),
    ('uncertain', 'Try a clear vehicle or tyre photo'),
  ]) {
    testWidgets('pilot photo shows $outcome without a fault suggestion',
        (tester) async {
      diagnosis.pilotPhotoOutcome = outcome;
      await openReport(tester);
      await goToStep(tester, 3);
      await tapVoice(tester, find.text('Add').first);
      await tapVoice(tester, find.text('Analyze photos'));
      expect(find.textContaining(message), findsOneWidget);
      expect(find.text('Confirm flat tyre suggestion'), findsNothing);
      expect(diagnosis.estimateFaults, isEmpty);
      await finish(tester);
    });
  }

  testWidgets('failed photo analysis preserves manual fault selection',
      (tester) async {
    diagnosis.photoUnavailable = true;
    final submit = await openReport(tester);
    adapter.respond = (_) async => _jsonResponse({
          'success': true,
          'data': {'_id': 'manual-photo-job'}
        });
    await goToStep(tester, 3);
    await tapVoice(tester, find.text('Add').first);
    await tapVoice(tester, find.text('Analyze photos'));
    expect(find.textContaining('Photo analysis unavailable'), findsOneWidget);
    await tapVoice(tester, find.text('Choose a fault manually (optional)'));
    await tapVoice(tester, find.text('Flat tyre'));
    expect(diagnosis.estimateFaults, ['flat_tire']);
    await submit();
    await tester.pumpAndSettle();
    expect(adapter.requests.single.data['faultClass'], 'flat_tire');
    expect(receivedJob?['_id'], 'manual-photo-job');
    await finish(tester);
  });

  for (final unavailable in [false, true]) {
    testWidgets(
        'manual selection remains usable when AI is ${unavailable ? 'unavailable' : 'uncertain'}',
        (tester) async {
      diagnosis.unavailable = unavailable;
      diagnosis.fault = 'unknown';
      final submit = await openReport(tester);
      adapter.respond = (_) async => _jsonResponse({
            'success': true,
            'data': {'_id': 'manual-job'}
          });
      await tester.enterText(descriptionField, 'Air escaped from a tyre');
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pumpAndSettle();
      await goToStep(tester, 4);
      expect(
          find.textContaining(unavailable
              ? 'AI suggestion unavailable'
              : 'Could not determine'),
          findsOneWidget);
      expect(find.text('Confirm suggestion'), findsNothing);
      await tapVoice(tester, find.text('Choose a fault manually (optional)'));
      await tapVoice(tester, find.text('Flat tyre'));
      await submit();
      await tester.pumpAndSettle();
      expect(adapter.requests.single.data['faultClass'], 'flat_tire');
      expect(adapter.requests.single.data['aiDiagnosis'], isNull);
      expect(receivedJob?['_id'], 'manual-job');
      await finish(tester);
    });
  }

  final invalidJobs = <String, dynamic>{
    'missing ID': <String, dynamic>{},
    'empty ID': {'_id': ''},
    'whitespace ID': {'_id': '   '},
    'non-string ID': {'_id': 12},
    'missing job': null,
    'list instead of job': <dynamic>[],
  };
  for (final entry in invalidJobs.entries) {
    testWidgets('rejects ${entry.key} without navigating', (tester) async {
      adapter.respond =
          (_) async => _jsonResponse({'success': true, 'data': entry.value});
      await (await openReport(tester))();
      await tester.pumpAndSettle();
      expect(receivedJob, isNull);
      expect(
          find.text(
              'The server returned an invalid job. Unable to find mechanics.'),
          findsOneWidget);
      expect(
          tester
              .widget<OnRaastaButton>(
                  find.byType(OnRaastaButton, skipOffstage: false))
              .isLoading,
          isFalse);
      await finish(tester);
    });
  }

  for (final body in <dynamic>[
    null,
    'not an object',
    <dynamic>[],
    {
      'data': {'_id': 'id'}
    }
  ]) {
    testWidgets('rejects malformed envelope ${jsonEncode(body)}',
        (tester) async {
      adapter.respond = (_) async => _jsonResponse(body);
      await (await openReport(tester))();
      await tester.pumpAndSettle();
      expect(receivedJob, isNull);
      expect(
          find.text('Failed to create job. Please try again.'), findsOneWidget);
      await finish(tester);
    });
  }

  testWidgets('shows unsuccessful response message without navigating',
      (tester) async {
    adapter.respond = (_) async =>
        _jsonResponse({'success': false, 'message': 'Request rejected'});
    await (await openReport(tester))();
    await tester.pumpAndSettle();
    expect(receivedJob, isNull);
    expect(find.text('Request rejected'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('handles failed backend and malformed error message',
      (tester) async {
    adapter.respond =
        (_) async => _jsonResponse({'message': <String>[]}, status: 500);
    await (await openReport(tester))();
    await tester.pumpAndSettle();
    expect(receivedJob, isNull);
    expect(
        find.text('Failed to create job. Please try again.'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('blocks repeat submission before and during the request',
      (tester) async {
    final response = Completer<ResponseBody>();
    adapter.respond = (_) => response.future;
    final submit = await openReport(tester);
    await submit();
    await submit(); // Includes the asynchronous secure-storage lookup window.
    await waitForRequest(tester);
    expect(adapter.requests, hasLength(1));
    expect(
        tester
            .widget<OnRaastaButton>(
                find.byType(OnRaastaButton, skipOffstage: false))
            .isLoading,
        isTrue);
    await submit();
    await tester.pump();
    expect(adapter.requests, hasLength(1));
    response.complete(_jsonResponse({
      'success': true,
      'data': {'_id': 'saved-id'}
    }));
    await tester.pumpAndSettle();
    expect(receivedJob?['_id'], 'saved-id');
    await finish(tester);
  });

  testWidgets('allows retry after a network failure', (tester) async {
    adapter.respond = (options) async => throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
    final submit = await openReport(tester);
    await submit();
    await tester.pumpAndSettle();
    expect(receivedJob, isNull);
    expect(
        find.text('Failed to create job. Please try again.'), findsOneWidget);
    expect(
        tester
            .widget<OnRaastaButton>(
                find.byType(OnRaastaButton, skipOffstage: false))
            .isLoading,
        isFalse);
    adapter.respond = (_) async => _jsonResponse({
          'success': true,
          'data': {'_id': 'retry-job-id'}
        });
    await submit();
    await tester.pumpAndSettle();
    expect(adapter.requests, hasLength(2));
    expect(receivedJob?['_id'], 'retry-job-id');
    await finish(tester);
  });

  testWidgets('handles a non-JSON backend error without navigating',
      (tester) async {
    adapter.respond = (_) async => ResponseBody.fromString('Unavailable', 503);
    await (await openReport(tester))();
    await tester.pumpAndSettle();
    expect(receivedJob, isNull);
    expect(
        find.text('Failed to create job. Please try again.'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('Mechanics Found fetches bids using the saved job ID',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    adapter.respond =
        (_) async => _jsonResponse({'success': true, 'data': []}, status: 200);
    await tester.pumpWidget(const MaterialApp(
      home: MechanicsFoundScreen(job: {'_id': 'actual-saved-id'}),
    ));
    await waitForRequest(tester);
    expect(adapter.requests.single.path, '/bids');
    expect(
        adapter.requests.single.queryParameters, {'jobId': 'actual-saved-id'});
    await tester.pump(const Duration(milliseconds: 500));
    SocketService().disconnect();
    await finish(tester);
  });
  testWidgets('missing GPS never saves fallback map coordinates as a breakdown',
      (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('flutter.baseflow.com/geolocator'),
            (_) async => 0);
    final submit = await openReport(tester);
    await submit();
    await tester.pumpAndSettle();
    expect(adapter.requests, isEmpty);
    expect(receivedJob, isNull);
    expect(find.textContaining('Set a breakdown location'), findsOneWidget);
    await goToStep(tester, 1);
    expect(find.text('Retry GPS location'), findsOneWidget);
    await tapVoice(tester, find.text('Enter coordinates'));
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Latitude'), '91');
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Longitude'), '74');
    await tester.tap(find.text('Set pin'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a number from -90 to 90.'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Latitude'), '32.5');
    await tester.tap(find.text('Set pin'));
    await tester.pumpAndSettle();
    adapter.respond = (_) async => _jsonResponse({
          'success': true,
          'data': {'_id': 'manual-point'}
        });
    await submit();
    await tester.pumpAndSettle();
    expect(
        adapter.requests.single.data['location'], {'lat': 32.5, 'lng': 74.0});
    await finish(tester);
  });
}
