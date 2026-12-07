import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import '../models/bid_model.dart';
import '../models/booking_arguments.dart';
import '../models/job_location.dart';
import '../services/foreground_location.dart';
import '../services/socket_service.dart';

/// Owned by the mounted mechanic home beneath pushed routes, never a job page.
class JobTrackingPublisher extends ChangeNotifier {
  static JobTrackingPublisher? current;
  final PresenceSocket socket;
  final ForegroundLocation gps;
  final Future<List<AcceptedBooking>> Function() assignments;
  final Future<Map<String, dynamic>> Function() profile;
  final Future<String?> Function() token;
  final void Function(bool)? setContinuedTracking;
  final Duration interval;
  final Duration stationaryInterval;
  final double minimumMovement;
  final Map<String, AcceptedBooking> _jobs = {};
  final Map<String, JobLocation> _confirmed = {};
  StreamSubscription<GpsPoint>? _positions;
  StreamSubscription<bool>? _services;
  Timer? _heartbeat;
  Completer<bool>? _continuedReady;
  String? _continuedJob;
  DateTime? _lastObservation;
  bool _polling = false;
  int _generation = 0;
  bool _disposed = false, _sending = false, foreground = true, loading = false;
  String? error;
  JobTrackingPublisher(
      {required this.socket,
      required this.gps,
      required this.assignments,
      required this.profile,
      required this.token,
      this.setContinuedTracking,
      this.interval = const Duration(seconds: 10),
      this.stationaryInterval = const Duration(seconds: 25),
      this.minimumMovement = 10}) {
    socket.on('connect', _connect);
    socket.on('disconnect', _lost);
    socket.on('session:ended', _ended);
    socket.on('auth:error', _ended);
    socket.on('job:assigned', _changed);
    socket.on('job:status_changed', _changed);
    socket.on('mechanic:availability', _revoked);
    socket.on('mechanic:approval_changed', _approval);
    socket.on('security:error', _security);
  }
  bool get continuingInBackground =>
      _continuedJob != null &&
      _continuedReady?.isCompleted == true &&
      _positions != null;
  bool get _canShare => foreground || continuingInBackground;
  bool sharing(String id) =>
      _canShare &&
      socket.isConnected &&
      _jobs.containsKey(id) &&
      _confirmed.containsKey(id) &&
      error == null;
  String message(String id) => !_canShare
      ? 'Location sharing paused outside foreground.'
      : error ??
          (sharing(id)
              ? 'Location sharing confirmed by server.'
              : _jobs.containsKey(id)
                  ? 'Waiting for GPS sharing confirmation.'
                  : 'Location sharing is available while en route.');
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _connect(dynamic _) {
    if (!loading) reconcile();
  }

  void _changed(dynamic data) {
    final hint = objectMap(data);
    final id = objectId(hint['jobId']);
    if (id == null) return;
    final continued = _continuedJob;
    if (continued != null) {
      final known = _jobs[continued];
      if (id == continued &&
          (hint['status'] != 'en_route' ||
              hint['acceptedBidId'] != null &&
                  hint['acceptedBidId'] != known?.bid.bidId)) {
        _stop(null);
      }
    } else {
      reconcile();
    }
  }

  void _approval(dynamic data) {
    if (objectMap(data)['isApproved'] == false) {
      _stop('Mechanic approval was withdrawn. Location sharing stopped.');
    }
  }

  void _security(dynamic data) {
    final info = objectMap(data);
    if (info['status'] == 401 ||
        info['status'] == 403 && info['event'] == 'job:mechanic_location') {
      _ended(data);
    }
  }

  void _revoked(dynamic data) {
    if (objectMap(data)['isOnline'] == false) {
      _stop('Availability changed. Recheck approval before sharing.');
    }
  }

  void _lost(dynamic _) {
    _stop(
        'Connection lost. Location sharing will recheck assignment on reconnect.');
  }

  void _ended(dynamic _) {
    _stop(
        'Location sharing stopped. Recheck GPS, connection and sign-in, then retry.');
  }

  void _stop(String? reason) {
    ++_generation;
    _sending = false;
    _polling = false;
    _jobs.clear();
    _confirmed.clear();
    _positions?.cancel();
    _services?.cancel();
    _positions = null;
    _services = null;
    _heartbeat?.cancel();
    _heartbeat = null;
    _lastObservation = null;
    if (_continuedJob != null) {
      final ready = _continuedReady;
      if (ready != null && !ready.isCompleted) ready.complete(false);
      _continuedReady = null;
      _continuedJob = null;
      setContinuedTracking?.call(false);
    }
    loading = false;
    error = reason;
    _notify();
  }

  Future<void> reconcile() async {
    if (_disposed || !foreground || _continuedJob != null) return;
    _stop(null);
    final generation = _generation;
    loading = true;
    _notify();
    try {
      final account = await profile();
      if (_disposed || generation != _generation) return;
      if (account['isApproved'] != true) {
        throw const SocketFailure(
            'Approval is required for job location sharing.', 403);
      }
      final jobs = await assignments();
      final access = await token();
      if (_disposed || generation != _generation || !foreground) return;
      if (access == null || access.isEmpty) {
        throw const SocketFailure('Sign in again to share location.', 401);
      }
      // Reuse the authenticated singleton, including account/token replacement.
      await socket.ensureConnected(access);
      if (_disposed || generation != _generation || !foreground) return;
      for (final job in jobs) {
        if (job.job['status'] == 'en_route' &&
            job.bid.mechanicId == objectId(account['_id'])) {
          _jobs[job.jobId] = job;
        }
      }
      if (_jobs.isEmpty) return;
      final point = await gps.current();
      if (_disposed || generation != _generation) return;
      _positions = gps.positions().listen((p) {
        if (generation != _generation) return;
        if (_isUsable(p)) {
          if (_lastObservation == null ||
              p.observedAt.isAfter(_lastObservation!)) {
            _lastObservation = p.observedAt;
          }
          final ready = _continuedReady;
          if (p.continuedTracking && ready != null && !ready.isCompleted) {
            ready.complete(true);
          }
        }
        unawaited(publish(p));
      }, onError: (Object _) {
        if (generation == _generation) {
          _stop(
              'Location permission or GPS access was lost. Enable it and retry.');
        }
      });
      _services = gps.serviceChanges().listen((enabled) {
        if (generation == _generation && !enabled) {
          _stop('Location services disabled. Enable GPS and retry.');
        }
      }, onError: (Object _) {
        if (generation == _generation) {
          _stop('Location services could not be monitored. Retry.');
        }
      });
      _lastObservation = point.observedAt;
      _heartbeat = Timer.periodic(interval, (_) => _refreshStationary());
      await publish(point);
    } catch (e) {
      if (!_disposed && generation == _generation) {
        _stop(e is LocationFailure
            ? e.message
            : e is SocketFailure
                ? e.message
                : 'Could not verify assigned jobs. Retry location sharing.');
      }
    } finally {
      if (!_disposed && generation == _generation) {
        loading = false;
        _notify();
      }
    }
  }

  bool _isUsable(GpsPoint point) =>
      point.fresh &&
      point.observedAt.difference(DateTime.now()) <=
          const Duration(seconds: 10) &&
      (point.accuracy == null ||
          point.accuracy!.isFinite &&
              point.accuracy! >= 0 &&
              point.accuracy! <= 100);

  Future<void> _refreshStationary() async {
    if (!_canShare ||
        !socket.isConnected ||
        _polling ||
        _sending ||
        _jobs.isEmpty) {
      return;
    }
    final now = DateTime.now();
    if (_continuedJob != null) {
      final last = _lastObservation;
      if (last != null && now.difference(last) > const Duration(seconds: 60)) {
        _stop(
            'GPS stopped providing fresh fixes. Return to OnRaasta to share again.');
      }
      return; // Android requests regular fixes from the foreground-service stream.
    }
    if (_confirmed.length == _jobs.length &&
        _confirmed.values.every(
            (point) => now.difference(point.observedAt) < stationaryInterval)) {
      return;
    }
    final generation = _generation;
    _polling = true;
    try {
      final point = await gps.current();
      if (generation == _generation) await publish(point);
    } catch (error) {
      if (generation == _generation) {
        _stop(error is LocationFailure
            ? error.message
            : 'GPS refresh failed. Retry location sharing.');
      }
    } finally {
      if (generation == _generation) _polling = false;
    }
  }

  /// Promote the authorized job stream from an explicit foreground action.
  Future<bool> continueWhileNavigating(AcceptedBooking booking) async {
    if (_disposed ||
        !foreground ||
        setContinuedTracking == null ||
        booking.job['status'] != 'en_route') {
      return false;
    }
    if (_continuedJob == booking.jobId) return continuingInBackground;
    if (_continuedJob != null) _stop(null);
    if (loading || !_jobs.containsKey(booking.jobId)) await reconcile();
    final verified = _jobs[booking.jobId];
    if (_disposed ||
        !foreground ||
        _positions == null ||
        !socket.isConnected ||
        verified?.bid.bidId != booking.bid.bidId ||
        verified?.bid.mechanicId != booking.bid.mechanicId) {
      return false;
    }
    _continuedJob = booking.jobId;
    final ready = _continuedReady = Completer<bool>();
    setContinuedTracking!(true);
    final started = await ready.future
        .timeout(const Duration(seconds: 16), onTimeout: () => false);
    if (!started && identical(_continuedReady, ready)) {
      _stop(
          'Background location could not start. Return to OnRaasta to share GPS.');
    }
    return started &&
        identical(_continuedReady, ready) &&
        continuingInBackground;
  }

  void stopForJob(String jobId) {
    if (_jobs.containsKey(jobId)) _stop(null);
  }

  void stopContinuing() {
    if (_continuedJob == null) return;
    _stop(null);
    if (foreground) reconcile();
  }

  Future<void> publish(GpsPoint point) async {
    if (_disposed ||
        !_canShare ||
        !socket.isConnected ||
        _jobs.isEmpty ||
        _sending) {
      return;
    }
    if (!_isUsable(point)) {
      error = 'Waiting for a fresh, accurate GPS fix.';
      _notify();
      return;
    }
    final generation = _generation;
    _sending = true;
    try {
      for (final entry in _jobs.entries.toList()) {
        if (_disposed || generation != _generation || !_canShare) return;
        if (_continuedJob != null && _continuedJob != entry.key) continue;
        final previous = _confirmed[entry.key];
        if (previous != null) {
          final elapsed = point.observedAt.difference(previous.observedAt);
          if (elapsed < interval ||
              elapsed < stationaryInterval &&
                  distanceMeters(
                          previous.lat, previous.lng, point.lat, point.lng) <
                      minimumMovement) {
            continue;
          }
        }
        final ack = await socket.request('job:mechanic_location', {
          'jobId': entry.key,
          'lat': point.lat,
          'lng': point.lng,
          if (point.accuracy != null) 'accuracy': point.accuracy,
          'observedAt': point.observedAt.toUtc().toIso8601String()
        });
        if (_disposed || generation != _generation) return;
        final saved = JobLocation.parse(ack['location']);
        if (saved.jobId != entry.key ||
            saved.mechanicId != entry.value.bid.mechanicId ||
            saved.lat != point.lat ||
            saved.lng != point.lng ||
            ack['accepted'] is! bool) {
          throw const SocketFailure('Invalid location sharing acknowledgment.');
        }
        _confirmed[entry.key] = saved;
        error = null;
        _notify();
      }
    } catch (e) {
      if (!_disposed && generation == _generation) {
        if (e is SocketFailure && e.status == 429) {
          error =
              'Location updates are temporarily throttled. The next GPS observation will retry.';
          _notify();
        } else {
          _stop(e is SocketFailure
              ? e.message
              : 'Location update was not confirmed. Retry.');
        }
      }
    } finally {
      if (generation == _generation) _sending = false;
    }
  }

  void observeAssignment(AcceptedBooking booking) {
    if (_disposed) return;
    if (_continuedJob == booking.jobId &&
        (booking.job['status'] != 'en_route' ||
            booking.bid.bidId != _jobs[booking.jobId]?.bid.bidId)) {
      _stop(null);
      return;
    }
    if (booking.job['status'] == 'en_route') {
      if (!_jobs.containsKey(booking.jobId) && !loading && foreground) {
        reconcile();
      }
    } else if (_jobs.remove(booking.jobId) != null) {
      _confirmed.remove(booking.jobId);
      if (_jobs.isEmpty) {
        _stop(null);
      } else {
        _notify();
      }
    }
  }

  void setForeground(bool value) {
    if (_disposed || foreground == value) return;
    foreground = value;
    if (value) {
      reconcile();
    } else if (!continuingInBackground) {
      _stop('Location sharing paused outside foreground.');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _stop(null);
    socket.off('connect', _connect);
    socket.off('disconnect', _lost);
    socket.off('session:ended', _ended);
    socket.off('auth:error', _ended);
    socket.off('job:assigned', _changed);
    socket.off('job:status_changed', _changed);
    socket.off('mechanic:availability', _revoked);
    socket.off('mechanic:approval_changed', _approval);
    socket.off('security:error', _security);
    if (identical(current, this)) current = null;
    super.dispose();
  }
}

double distanceMeters(double a, double b, double c, double d) {
  double rad(double v) => v * math.pi / 180;
  final h = math.pow(math.sin(rad(c - a) / 2), 2) +
          math.cos(rad(a)) *
              math.cos(rad(c)) *
              math.pow(math.sin(rad(d - b) / 2), 2),
      bounded = h.clamp(0, 1);
  return 6371000 * 2 * math.atan2(math.sqrt(bounded), math.sqrt(1 - bounded));
}
