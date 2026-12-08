import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:share_plus/share_plus.dart';

import '../models/bid_model.dart';
import 'api_service.dart';

class JobPhoto {
  const JobPhoto(this.id, this.slot);
  final String id;
  final int slot;
}

class JobFilesService {
  JobFilesService({Dio? dio}) : _dio = dio ?? ApiService.instance.dio;
  final Dio _dio;

  Future<List<JobPhoto>> photos(String jobId) async {
    final response = await _dio.get('/jobs/$jobId/photos');
    final items = objectMap(response.data)['data'];
    if (items is! List) throw const FormatException();
    return items.map((item) {
      final row = objectMap(item), id = objectId(row['id']), slot = row['slot'];
      if (id == null || slot is! int || slot < 0 || slot > 2) {
        throw const FormatException();
      }
      return JobPhoto(id, slot);
    }).toList(growable: false);
  }

  Future<Uint8List> photo(String jobId, String photoId) =>
      _binary('/jobs/$jobId/photos/$photoId', 'image/jpeg', 384 * 1024);

  Future<void> upload(String jobId, int slot, File file) async {
    final form = FormData.fromMap({
      'file': await MultipartFile.fromFile(file.path, filename: 'job-photo'),
    });
    final response =
        await _dio.put('/jobs/$jobId/photos/slots/$slot', data: form);
    if (objectMap(response.data)['success'] != true) {
      throw const FormatException();
    }
  }

  Future<void> remove(String jobId, String id) async {
    await _dio.delete('/jobs/$jobId/photos/$id');
  }

  Future<Uint8List> receipt(String jobId) =>
      _binary('/jobs/$jobId/receipt', 'application/pdf', 1024 * 1024);

  Future<Uint8List> _binary(String path, String contentType, int max) async {
    final response = await _dio.get<List<int>>(path,
        options: Options(responseType: ResponseType.bytes));
    final mime = response.headers.value('content-type'), data = response.data;
    if (mime?.split(';').first != contentType ||
        data == null ||
        data.isEmpty ||
        data.length > max) {
      throw const FormatException('Unexpected file response');
    }
    return Uint8List.fromList(data);
  }

  Future<void> shareReceipt(String jobId, Uint8List bytes,
      {Rect? shareOrigin}) async {
    await SharePlus.instance.share(ShareParams(
      files: [XFile.fromData(bytes, mimeType: 'application/pdf')],
      fileNameOverrides: ['onraasta-receipt-$jobId.pdf'],
      sharePositionOrigin: shareOrigin,
    ));
  }
}
