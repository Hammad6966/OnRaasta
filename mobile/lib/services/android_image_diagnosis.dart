import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AndroidImageDiagnosis {
  static const _channel = MethodChannel('onraasta/local_image');

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> isInstalled() async =>
      await _channel.invokeMethod<bool>('status') ?? false;

  Future<bool> install() async =>
      await _channel.invokeMethod<bool>('import') ?? false;

  Future<List<LocalTyreFinding>> analyze(File photo) async {
    final rows = await _channel.invokeListMethod<Map<dynamic, dynamic>>(
        'analyze', {'path': photo.path});
    if (rows == null) throw const FormatException('Missing photo analysis');
    return rows.map(LocalTyreFinding.fromPlatform).toList(growable: false);
  }
}

class LocalTyreFinding {
  const LocalTyreFinding(this.confidence, this.box, this.aspectRatio);

  factory LocalTyreFinding.fromPlatform(Map<dynamic, dynamic> row) {
    final confidence = (row['confidence'] as num).toDouble();
    final coordinates = (row['box'] as List)
        .map((coordinate) => (coordinate as num).toDouble())
        .toList(growable: false);
    final aspect = (row['aspect'] as num).toDouble();
    if (!confidence.isFinite ||
        confidence < 0 ||
        confidence > 1 ||
        !aspect.isFinite ||
        aspect <= 0 ||
        coordinates.length != 4 ||
        coordinates.any((value) => !value.isFinite || value < 0 || value > 1) ||
        coordinates[0] >= coordinates[2] ||
        coordinates[1] >= coordinates[3]) {
      throw const FormatException('Invalid local photo analysis');
    }
    return LocalTyreFinding(
        confidence,
        Rect.fromLTRB(
            coordinates[0], coordinates[1], coordinates[2], coordinates[3]),
        aspect);
  }

  final double confidence;
  final Rect box;
  final double aspectRatio;
}
