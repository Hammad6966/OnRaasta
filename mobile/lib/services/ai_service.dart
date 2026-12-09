import 'dart:io';

import 'package:dio/dio.dart';
import '../core/constants/api_constants.dart';
import '../models/recommendation.dart';
import 'api_service.dart';
import 'bidding_service.dart';

// Private Job candidate selection belongs to Node, not the mobile client.
class AiService {
  AiService({this.client, Dio? diagnosisClient})
      : _diagnosisClient = diagnosisClient ?? Dio();
  static final instance = AiService();
  final Dio? client;
  final Dio _diagnosisClient;

  bool get imageAnalysisIsLocal {
    final uri = Uri.tryParse(ApiConstants.aiUrl);
    return uri != null &&
        const {'localhost', '127.0.0.1', '::1', '10.0.2.2'}
            .contains(uri.host) &&
        const {'http', 'https'}.contains(uri.scheme);
  }

  Future<Map<String, dynamic>> diagnoseBreakdown(String text,
      {CancelToken? cancelToken}) async {
    final response = await (client ?? ApiService.instance.dio).post(
      '/ai/diagnose/text',
      data: {'text': text},
      cancelToken: cancelToken,
      options: Options(
        contentType: Headers.jsonContentType,
        receiveTimeout: const Duration(seconds: 10),
        sendTimeout: const Duration(seconds: 10),
      ),
    );
    return response.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> diagnosePhotos(List<File> photos,
      {CancelToken? cancelToken}) async {
    final url = '${ApiConstants.aiUrl}/diagnose/image';
    if (!imageAnalysisIsLocal) {
      throw StateError(
          'Image diagnosis is available only in local development');
    }
    final options = Options(
      followRedirects: false,
      receiveTimeout: const Duration(seconds: 25),
      sendTimeout: const Duration(seconds: 10),
    );
    final readiness = await _diagnosisClient.get<Map<String, dynamic>>(
      '$url/status',
      cancelToken: cancelToken,
      options: options,
    );
    final source = readiness.data?['source'];
    if (!const {'colcar-onnx', 'flat-tyre-pilot-onnx'}.contains(source) ||
        readiness.data?['available'] != true) {
      throw StateError('Image diagnosis model unavailable');
    }
    final form = FormData();
    for (final (index, file) in photos.indexed) {
      form.files.add(MapEntry(
          'images',
          await MultipartFile.fromFile(
            file.path,
            filename: 'photo-${index + 1}',
          )));
    }
    final response = await _diagnosisClient.post<Map<String, dynamic>>(
      url,
      data: form,
      cancelToken: cancelToken,
      options: options,
    );
    final data = response.data;
    if (data == null || data['source'] != source) {
      throw const FormatException('Unexpected image diagnosis response');
    }
    return data;
  }

  Future<({int min, int max})?> repairEstimate(String faultClass) async {
    final response =
        await (client ?? ApiService.instance.dio).get<Map<String, dynamic>>(
      '/ai/estimate',
      queryParameters: {'fault_class': faultClass},
      options: Options(receiveTimeout: const Duration(seconds: 5)),
    );
    final data = response.data;
    if (data == null ||
        data['currency'] != 'PKR' ||
        data['indicative'] != true) {
      throw const FormatException('Invalid estimate response');
    }
    if (data['fault_class'] == 'unknown' && data['cost_range'] == null) {
      return null;
    }
    final range = data['cost_range'];
    if (data['fault_class'] != faultClass || range is! Map) {
      throw const FormatException('Invalid estimate range');
    }
    final min = range['min_pkr'], max = range['max_pkr'];
    if (min is! int || max is! int || min < 0 || min > max) {
      throw const FormatException('Invalid estimate range');
    }
    return (min: min, max: max);
  }

  Future<RecommendationPage> recommendations(String jobId) async {
    if (jobId.trim().isEmpty) {
      throw const BidFlowException('Saved job ID is missing.');
    }
    try {
      final response = await (client ?? ApiService.instance.dio).get(
          '/jobs/$jobId/recommendations',
          options: Options(
              receiveTimeout: const Duration(seconds: 7),
              sendTimeout: const Duration(seconds: 3)));
      return RecommendationPage.parse(response.data, jobId);
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      throw BidFlowException(
          switch (status) {
            401 => 'Session expired. Please sign in again.',
            403 => 'You cannot access recommendations for this job.',
            404 => 'This job is no longer available.',
            409 =>
              'Offers or job availability changed. Refresh bids and retry ranking.',
            _ =>
              'Recommendations unavailable. Offers shown in bid ID order; acceptance is still available.',
          },
          status);
    } on FormatException {
      throw const BidFlowException(
          'Recommendations could not be verified. Offers shown in bid ID order.');
    }
  }
}
