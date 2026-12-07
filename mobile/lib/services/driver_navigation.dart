import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/bid_model.dart';
import 'foreground_location.dart';

({double lat, double lng})? breakdownCoordinates(Object? value) {
  final location = objectMap(value);
  final lat = finiteNumber(location['lat']);
  final lng = finiteNumber(location['lng']);
  return validGpsCoordinates(lat, lng) ? (lat: lat!, lng: lng!) : null;
}

class DriverNavigation {
  static Future<bool> open(({double lat, double lng}) point,
      {required bool Function() stillAuthorized}) async {
    if (!validGpsCoordinates(point.lat, point.lng)) return false;
    final destination = '${point.lat},${point.lng}';
    final links = [
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
        Uri.parse('google.navigation:q=$destination&mode=d'),
      Uri.https('www.google.com', '/maps/dir/', {
        'api': '1',
        'destination': destination,
        'travelmode': 'driving',
        'dir_action': 'navigate',
      }),
    ];
    for (final link in links) {
      if (!stillAuthorized()) return false;
      try {
        if (await launchUrl(link, mode: LaunchMode.externalApplication)) {
          return true;
        }
      } catch (_) {
        // Native Maps can be missing or disabled; try the HTTPS URL next.
      }
    }
    return false;
  }
}
