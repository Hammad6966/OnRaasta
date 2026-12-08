enum ObdSignal {
  rpm(0x0c, 'Engine RPM', 'rpm', 2),
  speed(0x0d, 'Vehicle speed', 'km/h', 1),
  coolant(0x05, 'Coolant temperature', '°C', 1),
  voltage(0x42, 'Voltage', 'V', 2);

  const ObdSignal(this.pid, this.label, this.unit, this.width);
  final int pid;
  final String label;
  final String unit;
  final int width;

  String get command =>
      '01${pid.toRadixString(16).padLeft(2, '0').toUpperCase()}';

  double? decode(String response) {
    final data = ObdProtocol.pidData(response, pid, width);
    if (data.isEmpty) return null;
    final bytes = data.first;
    return switch (this) {
      rpm => (bytes[0] * 256 + bytes[1]) / 4,
      speed => bytes[0].toDouble(),
      coolant => (bytes[0] - 40).toDouble(),
      voltage => (bytes[0] * 256 + bytes[1]) / 1000,
    };
  }
}

class ObdThresholds {
  const ObdThresholds({this.highCoolant = 110, this.lowVoltage = 11.5});

  final double highCoolant;
  final double lowVoltage;

  List<String> alerts(Map<ObdSignal, double> readings) {
    final coolant = readings[ObdSignal.coolant];
    final voltage = readings[ObdSignal.voltage];
    return [
      if (coolant != null && coolant >= highCoolant)
        'Coolant is at or above the ${highCoolant.toStringAsFixed(0)} °C alert setting.',
      if (voltage != null && voltage < lowVoltage)
        'Measured voltage is below the ${lowVoltage.toStringAsFixed(1)} V alert setting.',
    ];
  }
}

abstract final class ObdProtocol {
  static final _hex = RegExp(r'^[0-9A-F]+$');
  static final _numbered = RegExp(r'^([0-9A-F]):(.*)$');
  static final _can29 = RegExp(r'^18(?:DA|DB)[0-9A-F]{4}');
  static final _can11 = RegExp(r'^[0-7][0-9A-F]{2}');
  static final _voltage = RegExp(r'^([0-9]{1,2}(?:\.[0-9]+)?)\s*V$');

  static Iterable<String> lines(String response) => response
      .toUpperCase()
      .replaceAll(RegExp(r'SEARCHING\.{0,3}'), '')
      .split(RegExp(r'[\r\n>]+'))
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty);

  static List<int>? _bytes(String hex) {
    if (hex.length.isOdd || !_hex.hasMatch(hex)) return null;
    return [
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
  }

  static Iterable<List<int>> _messages(String response, int mode) sync* {
    // ELM CAN auto-formatting emits a length followed by numbered segments.
    // Raw CAN with headers keeps ISO-TP state separately per responder.
    int? length;
    var segment = 0;
    final assembled = <int>[];
    final canFrames = <String, ({int length, int next, List<int> data})>{};
    for (final line in lines(response)) {
      final hex = line.replaceAll(RegExp(r'\s+'), '');
      final numbered = _numbered.firstMatch(hex);
      if (numbered != null) {
        final data = _bytes(numbered[2]!);
        if (length == null ||
            data == null ||
            int.parse(numbered[1]!, radix: 16) != segment % 16) {
          length = null;
          continue;
        }
        assembled.addAll(data);
        segment++;
        if (assembled.length >= length) {
          if (assembled.first == mode) yield assembled.sublist(0, length);
          length = null;
        }
        continue;
      }
      length = null;
      if (hex.length == 3 && _hex.hasMatch(hex)) {
        length = int.parse(hex, radix: 16);
        if (length == 0) length = null;
        segment = 0;
        assembled.clear();
        continue;
      }

      final headerWidth = _can29.hasMatch(hex)
          ? 8
          : hex.length.isOdd && hex.length > 3 && _can11.hasMatch(hex)
              ? 3
              : 0;
      final data = _bytes(hex.substring(headerWidth));
      if (data == null || data.isEmpty) continue;
      if (data.first == mode) {
        yield data;
      } else if (headerWidth > 0) {
        final header = hex.substring(0, headerWidth);
        final type = data.first >> 4;
        final size = data.first & 0xf;
        if (type == 0 && size > 0 && data.length > size && data[1] == mode) {
          yield data.sublist(1, size + 1);
        } else if (type == 1 && data.length >= 3 && data[2] == mode) {
          final total = size * 256 + data[1];
          if (total > data.length - 2) {
            canFrames[header] = (length: total, next: 1, data: data.sublist(2));
          }
        } else if (type == 2) {
          final frame = canFrames[header];
          if (frame == null || frame.next != size) {
            canFrames.remove(header);
            continue;
          }
          frame.data.addAll(data.skip(1));
          if (frame.data.length >= frame.length) {
            yield frame.data.sublist(0, frame.length);
            canFrames.remove(header);
          } else {
            canFrames[header] =
                (length: frame.length, next: (size + 1) % 16, data: frame.data);
          }
        }
      } else if (data.length >= 6) {
        final format = data.first;
        if ((format == 0x48 || format == 0x68) && data[3] == mode) {
          // ISO 9141 or SAE J1850 header and trailing checksum.
          yield data.sublist(3, data.length - 1);
        } else if ((format & 0xc0) == 0x80 || (format & 0xc0) == 0xc0) {
          final formatLength = format & 0x3f;
          final start = formatLength == 0 ? 4 : 3;
          final size = formatLength == 0 ? data[3] : formatLength;
          if (data[start] == mode && start + size == data.length - 1) {
            yield data.sublist(start, start + size);
          }
        }
      }
    }
  }

  static List<List<int>> pidData(String response, int pid, int width) => [
        for (final message in _messages(response, 0x41))
          if (message.length >= 2 + width && message[1] == pid)
            message.sublist(2, 2 + width),
      ];

  static Set<int>? supported(String response, int base) {
    final masks = pidData(response, base, 4);
    if (masks.isEmpty) return null;
    return {
      for (final mask in masks)
        for (var bit = 0; bit < 32; bit++)
          if (mask[bit ~/ 8] & (0x80 >> (bit % 8)) != 0) base + bit + 1,
    };
  }

  static double? adapterVoltage(String response) {
    for (final line in lines(response)) {
      final match = _voltage.firstMatch(line);
      if (match != null) return double.parse(match[1]!);
    }
    return null;
  }

  static bool? canProtocol(String response) {
    for (final line in lines(response)) {
      final match = RegExp(r'^A?([1-9A-C])$').firstMatch(line);
      if (match != null) {
        final protocol = int.parse(match[1]!, radix: 16);
        return protocol < 10 ? protocol >= 6 : null;
      }
    }
    return null;
  }

  static List<String>? storedCodes(String response, {required bool? can}) {
    if (can == null) return null;
    final codes = <String>{};
    var valid = false;
    for (final message in _messages(response, 0x43)) {
      final start = can ? 2 : 1;
      if (message.length < start || (!can && message.length < 3)) continue;
      final count = can ? message[1] : (message.length - start) ~/ 2;
      final end = start + count * 2;
      if (end > message.length || (!can && end != message.length)) continue;
      valid = true;
      for (var i = start; i < end; i += 2) {
        final high = message[i];
        final low = message[i + 1];
        if (high == 0 && low == 0) continue;
        final digits = (((high & 0x3f) << 8) | low)
            .toRadixString(16)
            .toUpperCase()
            .padLeft(4, '0');
        codes.add('${'PCBU'[high >> 6]}$digits');
      }
    }
    return valid ? (codes.toList()..sort()) : null;
  }
}
