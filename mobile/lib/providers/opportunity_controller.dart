import 'package:flutter/foundation.dart';
import '../models/bid_model.dart';
import '../services/assignment_service.dart';
import '../services/socket_service.dart';

/// A closed opportunity cannot be reopened by a stale HTTP response.
class OpportunityController extends ChangeNotifier {
  final String jobId;
  final PresenceSocket socket;
  final Future<bool> Function(String)? load;
  final Future<Map<String, dynamic>> Function(String)? loadDetails;
  Map<String, dynamic>? request;
  bool loading = false, isOpen = false, _closed = false, _disposed = false;
  int _generation = 0;
  String? error;
  bool get canBid => isOpen && !loading && !_closed && error == null;
  OpportunityController(
      {required this.jobId, required this.socket, this.load, this.loadDetails})
      : assert((load == null) != (loadDetails == null)) {
    socket.on('job:unavailable', _unavailable);
    socket.on('connect', _connected);
    socket.on('session:ended', _ended);
    socket.on('auth:error', _ended);
  }
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _connected(dynamic _) {
    refresh();
  }

  void _ended(dynamic _) {
    ++_generation;
    isOpen = false;
    request = null;
    loading = false;
    error = 'Session ended. Please sign in again.';
    _notify();
  }

  void _unavailable(dynamic data) {
    if (objectId(objectMap(data)['jobId']) == jobId) close();
  }

  void close() {
    ++_generation;
    _closed = true;
    isOpen = false;
    request = null;
    loading = false;
    error = 'This job is no longer accepting bids.';
    _notify();
  }

  Future<void> refresh() async {
    if (_disposed || _closed) return;
    final generation = ++_generation;
    loading = true;
    error = null;
    _notify();
    try {
      final details = await loadDetails?.call(jobId);
      final result =
          details == null ? await load!(jobId) : details['isOpen'] == true;
      if (_disposed || generation != _generation) return;
      if (!result) {
        close();
        return;
      }
      isOpen = true;
      final saved = objectMap(details?['request']);
      request = objectId(saved['jobId']) == jobId ? saved : null;
    } catch (e) {
      if (_disposed || generation != _generation) return;
      isOpen = false;
      request = null;
      error = e is AssignmentFailure
          ? e.message
          : 'Could not check job availability. Please retry.';
    } finally {
      if (!_disposed && generation == _generation) {
        loading = false;
        _notify();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    socket.off('job:unavailable', _unavailable);
    socket.off('connect', _connected);
    socket.off('session:ended', _ended);
    socket.off('auth:error', _ended);
    super.dispose();
  }
}
