import 'package:flutter/material.dart';
import '../../core/theme/onraasta_map_style.dart';
import '../../core/widgets/screen_section.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:onraasta/core/widgets/onraasta_button.dart';
import 'package:onraasta/core/widgets/status_badge.dart';
import 'package:onraasta/services/socket_service.dart';

import '../../core/theme/onraasta_theme.dart';
import '../../models/bid_model.dart';
import '../../models/booking_arguments.dart';
import '../../providers/assignment_controller.dart';
import '../../services/assignment_service.dart';
import '../../core/widgets/assignment_state_banner.dart';
import '../shared/job_contact_actions.dart';

class JobInProgressScreen extends StatefulWidget {
  final AcceptedBooking booking;
  final AssignmentDetailController? controller;
  const JobInProgressScreen(
      {super.key, required this.booking, this.controller});
  @override
  State<JobInProgressScreen> createState() => _JobInProgressScreenState();
}

class _JobInProgressScreenState extends State<JobInProgressScreen>
    with WidgetsBindingObserver {
  late final AssignmentDetailController _assignment;
  AcceptedBooking get _booking => _assignment.booking;
  String get _status => _booking.job['status'] as String;
  final _statuses = ['en_route', 'arrived', 'in_progress', 'completed'];
  final _labels = ['En Route', 'Arrived', 'In Progress', 'Completed'];
  final _icons = [
    Icons.directions_car,
    Icons.location_on,
    Icons.build,
    Icons.check_circle
  ];
  int get _step =>
      _statuses.indexOf(_status == 'disputed' ? 'in_progress' : _status);
  String get _title => switch (_status) {
        'accepted' => 'Booking accepted',
        'en_route' => 'Mechanic En Route',
        'arrived' => 'Mechanic Arrived',
        'in_progress' => 'Repair In Progress',
        'disputed' => 'Job Disputed',
        'completed' => 'Job Completed',
        'cancelled' => 'Job Cancelled',
        _ => 'Saved Job'
      };
  String get _subtitle => switch (_status) {
        'accepted' => 'Waiting for the mechanic to start travel',
        'en_route' => 'Your mechanic is on the way',
        'arrived' => 'Your mechanic confirmed arrival',
        'in_progress' => 'Your mechanic is working on your vehicle',
        'disputed' => 'Job on hold for Admin review',
        'completed' => 'This job has been completed',
        'cancelled' => 'This job has been cancelled',
        _ => 'Reload the saved job'
      };
  GoogleMapController? _mapController;
  static const _fallback = LatLng(33.6844, 73.0479); // Viewport only.
  LatLng? get _userPosition {
    final location = objectMap(_booking.job['location']),
        lat = finiteNumber(objectMap(_booking.job['location'])['lat']),
        lng = finiteNumber(location['lng']);
    return lat != null && lng != null && lat.abs() <= 90 && lng.abs() <= 180
        ? LatLng(lat, lng)
        : null;
  }

  bool _openingReview = false;
  bool get _reviewed => objectMap(_booking.job['review'])['stars'] != null;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _assignment = widget.controller ??
        AssignmentDetailController(
            booking: widget.booking,
            socket: SocketService(),
            load: AssignmentService.instance.load);
    _assignment.addListener(_changed);
    _assignment.reload();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _assignment.reload();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _assignment.removeListener(_changed);
    _assignment.dispose();
    _mapController?.dispose();
    super.dispose();
  }

  Future<void> _review() async {
    if (_openingReview ||
        !_assignment.verified ||
        _reviewed ||
        _status != 'completed') {
      return;
    }
    setState(() => _openingReview = true);
    try {
      await _assignment.reload();
      if (!mounted ||
          !_assignment.verified ||
          _assignment.accessDenied ||
          _status != 'completed' ||
          _reviewed) {
        return;
      }
      await context.push('/rate-review', extra: _booking);
      if (mounted) await _assignment.reload();
    } finally {
      if (mounted) setState(() => _openingReview = false);
    }
  }

  Color _color() {
    final colors = Theme.of(context).colorScheme;
    switch (_step) {
      case 1:
        return colors.success;
      case 2:
        return colors.secondary;
      case 3:
        return colors.success;
      default:
        return colors.primary;
    }
  }

  Set<Marker> get _markers => {
        if (_userPosition != null)
          Marker(
              markerId: const MarkerId('job'),
              position: _userPosition!,
              infoWindow: const InfoWindow(title: 'Breakdown location'))
      };

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final center = _userPosition ?? _fallback;

    if (_assignment.accessDenied) {
      return Scaffold(
          body:
              SafeArea(child: AssignmentStateBanner(controller: _assignment)));
    }
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          // ── Top bar ────────────────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              GestureDetector(
                onTap: () => context.pop(),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: colors.surfaceContainer,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Icon(Icons.arrow_back, color: colors.onSurface),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                  child: Text('Job In Progress',
                      style: Theme.of(context).textTheme.titleLarge)),
              const SizedBox(width: 8),
              StatusBadge(status: _status),
            ]),
          ),

          // ── Map ────────────────────────────────────────────────────────────────
          AssignmentStateBanner(controller: _assignment),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: MapPanel(
              height: (MediaQuery.sizeOf(context).height * .27)
                  .clamp(140.0, 240.0)
                  .toDouble(),
              map: GoogleMap(
                style: onRaastaMapStyle(context),
                initialCameraPosition: CameraPosition(target: center, zoom: 14),
                markers: _markers,
                myLocationEnabled: false,
                zoomControlsEnabled: false,
                mapToolbarEnabled: false,
                compassEnabled: false,
                onMapCreated: (c) {
                  _mapController = c;
                  if (_userPosition != null) {
                    c.animateCamera(
                        CameraUpdate.newLatLngZoom(_userPosition!, 14));
                  }
                },
              ),
              footer: SectionHeading(
                _userPosition == null
                    ? 'Breakdown location unavailable'
                    : 'Pinned breakdown location',
                description:
                    'Live mechanic location unavailable on this screen.',
              ),
            ),
          ),

          const SizedBox(height: 8),

          // ── Scrollable cards ────────────────────────────────────────────────────
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(children: [
                // Status banner
                Container(
                  padding: const EdgeInsets.all(16),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: _color().withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: _color()),
                  ),
                  child: Row(children: [
                    Icon(_step >= 0 ? _icons[_step] : Icons.info_outline,
                        color: _color(), size: 24),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(_title,
                                style: TextStyle(
                                    fontFamily: 'Syne',
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: colors.onSurface)),
                            Text(_subtitle,
                                style: TextStyle(
                                    fontFamily: 'DM Sans',
                                    fontSize: 13,
                                    color: colors.onSurfaceVariant)),
                          ]),
                    ),
                  ]),
                ),

                // Progress steps
                Container(
                  padding: const EdgeInsets.all(20),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainer,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Row(
                    children: List.generate(_labels.length * 2 - 1, (i) {
                      if (i.isOdd) {
                        return Expanded(
                            child: Container(
                          height: 2,
                          color: i ~/ 2 < _step
                              ? colors.success
                              : colors.outlineVariant,
                        ));
                      }
                      final idx = i ~/ 2;
                      return Column(children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: idx < _step
                                ? colors.success.withValues(alpha: .15)
                                : idx == _step
                                    ? colors.primary
                                    : colors.outlineVariant,
                          ),
                          child: Icon(
                            idx < _step ? Icons.check : _icons[idx],
                            color: idx < _step
                                ? colors.success
                                : idx == _step
                                    ? colors.onPrimary
                                    : colors.onSurfaceVariant,
                            size: 18,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(_labels[idx],
                            style: TextStyle(
                              fontFamily: 'DM Sans',
                              fontSize: 10,
                              color: idx < _step
                                  ? colors.success
                                  : idx == _step
                                      ? colors.primary
                                      : colors.onSurfaceVariant,
                            )),
                      ]);
                    }),
                  ),
                ),

                // Mechanic card
                Container(
                  padding: const EdgeInsets.all(16),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainer,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Row(children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundColor: colors.primaryContainer,
                      child: Text(
                        _booking.bid.mechanicName.substring(0, 1),
                        style: TextStyle(
                            fontFamily: 'Syne',
                            fontWeight: FontWeight.w600,
                            color: colors.onSurface),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_booking.bid.mechanicName,
                              style: TextStyle(
                                  fontFamily: 'Syne',
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: colors.onSurface)),
                          Row(children: [
                            Icon(Icons.star, color: colors.secondary, size: 14),
                            Text(' ${_booking.bid.ratingLabel}',
                                style: TextStyle(
                                    fontFamily: 'DM Sans',
                                    fontSize: 13,
                                    color: colors.onSurfaceVariant)),
                          ]),
                        ]),
                  ]),
                ),

                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: JobContactActions(
                      booking: _booking,
                      mechanic: false,
                      enabled: _assignment.verified && !_assignment.loading),
                ),
                if (_assignment.verified &&
                    (_status == 'in_progress' ||
                        _status == 'disputed' ||
                        _booking.job['disputeId'] != null))
                  TextButton.icon(
                    onPressed: () async {
                      await context.push('/jobs/${_booking.jobId}/dispute');
                      if (mounted) await _assignment.reload();
                    },
                    icon: const Icon(Icons.gavel_outlined),
                    label: Text(_status == 'in_progress'
                        ? 'Raise dispute'
                        : 'View dispute'),
                  ),
                if (_assignment.verified)
                  TextButton.icon(
                    onPressed: () =>
                        context.push('/jobs/${_booking.jobId}/files'),
                    icon: const Icon(Icons.attach_file),
                    label: Text(_status == 'completed'
                        ? 'Photos and receipt'
                        : 'Job photos'),
                  ),

                // Bid details
                Container(
                  padding: const EdgeInsets.all(16),
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainer,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Column(children: [
                    Text('Bid Details',
                        style: TextStyle(
                            fontFamily: 'Syne',
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: colors.onSurface)),
                    const SizedBox(height: 12),
                    Row(children: [
                      Text('Labour',
                          style: TextStyle(
                              fontFamily: 'DM Sans',
                              fontSize: 13,
                              color: colors.onSurfaceVariant)),
                      const Spacer(),
                      Text(money(_booking.bid.labourCost),
                          style: TextStyle(
                              fontFamily: 'DM Sans',
                              fontSize: 13,
                              color: colors.onSurface))
                    ]),
                    Divider(color: colors.outlineVariant, height: 20),
                    Row(children: [
                      Text('Parts',
                          style: TextStyle(
                              fontFamily: 'DM Sans',
                              fontSize: 13,
                              color: colors.onSurfaceVariant)),
                      const Spacer(),
                      Text(money(_booking.bid.partsCost),
                          style: TextStyle(
                              fontFamily: 'DM Sans',
                              fontSize: 13,
                              color: colors.onSurface))
                    ]),
                    Divider(color: colors.outlineVariant, height: 20),
                    Row(children: [
                      Text('Total',
                          style: TextStyle(
                              fontFamily: 'Syne',
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: colors.onSurface)),
                      const Spacer(),
                      Text(_booking.bid.priceLabel,
                          style: TextStyle(
                              fontFamily: 'Syne',
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: colors.secondary))
                    ]),
                  ]),
                ),
              ]),
            ),
          ),

          // ── Bottom button ──────────────────────────────────────────────────────
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: colors.surfaceContainer,
              border: Border(top: BorderSide(color: colors.outlineVariant)),
            ),
            child: SafeArea(
              top: false,
              child: OnRaastaButton(
                label: switch (_status) {
                  'completed' =>
                    _reviewed ? 'Review submitted' : 'Rate Mechanic',
                  'cancelled' => 'Job Cancelled',
                  'disputed' => 'Waiting for dispute resolution',
                  _ => 'Waiting for mechanic confirmation',
                },
                isLoading: _openingReview,
                isDisabled: _reviewed ||
                    !_assignment.verified ||
                    _assignment.loading ||
                    _status != 'completed',
                onPressed: _assignment.verified &&
                        !_assignment.loading &&
                        _status == 'completed'
                    ? _review
                    : null,
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
