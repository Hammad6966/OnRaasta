import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/status_badge.dart';
import '../../models/bid_model.dart';
import '../../models/booking_arguments.dart';
import '../../providers/assignment_controller.dart';
import '../../providers/job_location_controller.dart';
import '../../providers/job_tracking_publisher.dart' show distanceMeters;
import '../../services/driver_navigation.dart';
import '../../services/job_location_service.dart';
import '../../services/assignment_service.dart';
import '../../services/socket_service.dart';
import '../../core/widgets/assignment_state_banner.dart';
import '../shared/job_contact_actions.dart';
import 'safety_screen.dart';

// ── Dark map style (same as M05) ──────────────────────────────────────────────

const _darkMapStyle = '''[
  {"elementType":"geometry","stylers":[{"color":"#050A14"}]},
  {"elementType":"labels.text.fill","stylers":[{"color":"#94A3B8"}]},
  {"elementType":"labels.text.stroke","stylers":[{"color":"#050A14"}]},
  {"featureType":"road","elementType":"geometry","stylers":[{"color":"#0F2040"}]},
  {"featureType":"road","elementType":"geometry.stroke","stylers":[{"color":"#1E3A5F"}]},
  {"featureType":"water","elementType":"geometry","stylers":[{"color":"#0D1B2E"}]},
  {"featureType":"poi","stylers":[{"visibility":"off"}]},
  {"featureType":"transit","stylers":[{"visibility":"off"}]}
]''';

// ── Screen ────────────────────────────────────────────────────────────────────

class LiveTrackingScreen extends StatefulWidget {
  final AcceptedBooking booking;
  final AssignmentDetailController? controller;
  final JobLocationController? locationController;
  const LiveTrackingScreen(
      {super.key,
      required this.booking,
      this.controller,
      this.locationController});

  @override
  State<LiveTrackingScreen> createState() => _LiveTrackingScreenState();
}

class _LiveTrackingScreenState extends State<LiveTrackingScreen>
    with WidgetsBindingObserver {
  GoogleMapController? _mapController;
  bool _progressScheduled = false;
  bool _fittedMechanic = false;
  late final JobLocationController _tracking;
  late final AssignmentDetailController _assignment;
  AcceptedBooking get _booking => _assignment.booking;

  LatLng? _userPosition;
  // A viewport fallback is not a claimed driver or mechanic position.
  static const LatLng _fallback = LatLng(33.6844, 73.0479);
  int get _currentStep => ['en_route', 'arrived', 'in_progress', 'completed']
      .indexOf(_booking.job['status'] as String);

  static const _steps = [
    (label: 'En Route', icon: Icons.directions_car_rounded),
    (label: 'Arrived', icon: Icons.place_rounded),
    (label: 'In Progress', icon: Icons.build_rounded),
    (label: 'Completed', icon: Icons.check_circle_rounded),
  ];

  // ── Lifecycle ──────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _assignment = widget.controller ??
        AssignmentDetailController(
            booking: widget.booking,
            socket: SocketService(),
            load: AssignmentService.instance.load);
    _tracking = widget.locationController ??
        JobLocationController(
            assignment: _assignment,
            socket: SocketService(),
            load: JobLocationService.instance.latest);
    _tracking.addListener(_locationChanged);
    _assignment.addListener(_changed);
    _assignment.reload();
    _updatePosition();
  }

  void _locationChanged() {
    if (!mounted) return;
    setState(() {});
    _fitInitialMechanic();
  }

  void _fitInitialMechanic() {
    if (_fittedMechanic ||
        _mapController == null ||
        _userPosition == null ||
        _tracking.location == null) {
      return;
    }
    _fittedMechanic = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _recenter();
    });
  }

  void _changed() {
    if (mounted) {
      setState(_updatePosition);
      _fitInitialMechanic();
      if (!_progressScheduled &&
          _assignment.verified &&
          !_assignment.accessDenied &&
          ['in_progress', 'disputed', 'completed']
              .contains(_booking.job['status'])) {
        _progressScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_assignment.verified &&
              !_assignment.accessDenied &&
              ['in_progress', 'disputed', 'completed']
                  .contains(_booking.job['status']) &&
              (ModalRoute.of(context)?.isCurrent ?? false)) {
            context.pushReplacement('/job-in-progress', extra: _booking);
          } else {
            _progressScheduled = false;
          }
        });
      }
    }
  }

  void _updatePosition() {
    final point = _assignment.verified && !_assignment.accessDenied
        ? breakdownCoordinates(_booking.job['location'])
        : null;
    _userPosition = point == null ? null : LatLng(point.lat, point.lng);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _tracking.setForeground(true);
      _assignment.reload();
    } else if ([
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.detached
    ].contains(state)) {
      _tracking.setForeground(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tracking.removeListener(_locationChanged);
    _tracking.dispose();
    _assignment.removeListener(_changed);
    _assignment.dispose();
    _mapController?.dispose();
    super.dispose();
  }

  Future<void> _recenter() async {
    final controller = _mapController;
    if (controller == null) return;
    final breakdown = _userPosition;
    final point = _tracking.location;
    final mechanic = point == null ? null : LatLng(point.lat, point.lng);
    final target = breakdown ?? mechanic;
    if (target == null) return;
    try {
      if (breakdown == null ||
          mechanic == null ||
          distanceMeters(breakdown.latitude, breakdown.longitude,
                  mechanic.latitude, mechanic.longitude) <
              20) {
        await controller.animateCamera(CameraUpdate.newLatLngZoom(target, 15));
      } else {
        final west = math.min(breakdown.longitude, mechanic.longitude);
        final east = math.max(breakdown.longitude, mechanic.longitude);
        final crossesDateLine = east - west > 180;
        await controller.animateCamera(CameraUpdate.newLatLngBounds(
            LatLngBounds(
              southwest: LatLng(math.min(breakdown.latitude, mechanic.latitude),
                  crossesDateLine ? east : west),
              northeast: LatLng(math.max(breakdown.latitude, mechanic.latitude),
                  crossesDateLine ? west : east),
            ),
            32));
      }
    } catch (_) {
      // The native map can still be laying out or closing. The control can retry.
    }
  }

  String? get _distanceLabel {
    final breakdown = _userPosition;
    final mechanic = _tracking.location;
    if (breakdown == null || mechanic == null) return null;
    final distance = distanceMeters(
        breakdown.latitude, breakdown.longitude, mechanic.lat, mechanic.lng);
    final formatted = distance < 1000
        ? '${distance.round()} m'
        : '${(distance / 1000).toStringAsFixed(1)} km';
    final fresh = _tracking.socket.isConnected &&
        _tracking.error == null &&
        mechanic.fresh(_tracking.clock());
    return fresh
        ? '$formatted straight-line distance'
        : '$formatted straight-line from last known location';
  }

  // ── Map markers & polyline ─────────────────────────────────────────────────

  Set<Marker> get _markers {
    final user = _userPosition;
    final mechanic = _tracking.location;
    return {
      if (mechanic != null)
        Marker(
            markerId: const MarkerId('mechanic'),
            position: LatLng(mechanic.lat, mechanic.lng),
            icon: BitmapDescriptor.defaultMarkerWithHue(30),
            infoWindow: InfoWindow(
                title: _booking.bid.mechanicName, snippet: _tracking.label)),
      if (user != null)
        Marker(
          markerId: const MarkerId('user'),
          position: user,
          icon: BitmapDescriptor.defaultMarkerWithHue(210),
          infoWindow: const InfoWindow(title: 'Breakdown location'),
          zIndexInt: 2,
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final center = _userPosition ?? _fallback;
    final screen = MediaQuery.of(context);

    if (_assignment.accessDenied) {
      return Scaffold(
          backgroundColor: AppColors.darkBg,
          body:
              SafeArea(child: AssignmentStateBanner(controller: _assignment)));
    }
    return Scaffold(
      backgroundColor: AppColors.darkBg,
      body: Stack(
        children: [
          // ── Layer 1: Fullscreen map ────────────────────────────────────────
          GoogleMap(
            initialCameraPosition: CameraPosition(target: center, zoom: 14),
            markers: _markers,
            myLocationEnabled: false,
            myLocationButtonEnabled: false,
            zoomControlsEnabled: false,
            mapToolbarEnabled: false,
            compassEnabled: false,
            style: _darkMapStyle,
            padding: EdgeInsets.only(
              top: math.min(110 + screen.padding.top, screen.size.height * .22),
              bottom: math.min(
                  315 + screen.padding.bottom, screen.size.height * .60),
            ),
            onMapCreated: (c) {
              _mapController = c;
              _fitInitialMechanic();
              if (!_fittedMechanic) _recenter();
            },
          ),

          // ── Layer 2: Top status bar ────────────────────────────────────────
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Container(
                color: const Color(0xE6050A14),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: () => context.pop(),
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AppColors.darkSurface,
                          border: Border.all(color: AppColors.darkBorder),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.arrow_back_rounded,
                            color: Colors.white, size: 18),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _booking.job['status'] == 'cancelled'
                                ? 'Booking Cancelled'
                                : 'Booking Confirmed',
                            style: const TextStyle(
                              color: Colors.white,
                              fontFamily: 'Syne',
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            _tracking.location == null &&
                                    _booking.job['status'] != 'en_route'
                                ? 'Live location unavailable'
                                : _tracking.label,
                            style: const TextStyle(
                              color: AppColors.darkTextSecondary,
                              fontFamily: 'DM Sans',
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    StatusBadge(status: _booking.job['status'] as String),
                    IconButton(
                      tooltip: 'Emergency safety',
                      icon: const Icon(Icons.sos, color: AppColors.darkError),
                      onPressed: () => context.push('/safety',
                          extra: _assignment.verified ? _booking.jobId : null),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // ── Layer 3: ETA bottom sheet ──────────────────────────────────────
          Positioned(
              top: 140,
              left: 12,
              right: 12,
              child: SafeArea(
                  child: Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(children: [
                        TextButton(
                            onPressed:
                                _tracking.foreground ? _tracking.retry : null,
                            child: const Text('Refresh mechanic location')),
                        const SafetyShareIndicator(),
                      ])))),
          Positioned(
              top: 92,
              left: 12,
              right: 12,
              child: SafeArea(
                  child: AssignmentStateBanner(controller: _assignment))),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 16, bottom: 12),
                  child: Material(
                    color: AppColors.darkPrimary,
                    borderRadius: BorderRadius.circular(12),
                    child: IconButton(
                      tooltip: 'Recenter tracking map',
                      onPressed:
                          _userPosition == null && _tracking.location == null
                              ? null
                              : _recenter,
                      icon: const Icon(Icons.my_location_rounded,
                          color: Colors.white, size: 20),
                    ),
                  ),
                ),
              ),
              _buildBottomSheet(),
            ]),
          ),
        ],
      ),
    );
  }

  // ── Bottom sheet ───────────────────────────────────────────────────────────

  Widget _buildBottomSheet() {
    final bid = _booking.bid;
    final mechanicName = bid.mechanicName;
    final rating = bid.ratingLabel;

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.darkSurface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        border: Border(top: BorderSide(color: AppColors.darkBorder)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Mechanic info row
              Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: AppColors.darkPrimary.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: const Icon(Icons.build_circle_rounded,
                        color: AppColors.darkPrimary, size: 28),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          mechanicName,
                          style: const TextStyle(
                            color: Colors.white,
                            fontFamily: 'Syne',
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            const Icon(Icons.star_rounded,
                                color: AppColors.darkAccent, size: 14),
                            Text(
                              ' $rating',
                              style: const TextStyle(
                                color: AppColors.darkTextSecondary,
                                fontFamily: 'DM Sans',
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Text(
                        'ETA from mechanic’s offer',
                        style: TextStyle(
                          color: AppColors.darkTextSecondary,
                          fontFamily: 'DM Sans',
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        bid.eta == null ? 'Unavailable' : '${bid.eta} min',
                        style: const TextStyle(
                          color: AppColors.darkAccent,
                          fontFamily: 'Syne',
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ],
              ),

              if (_distanceLabel case final distance?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(distance,
                      style:
                          const TextStyle(color: AppColors.darkTextSecondary)),
                ),
              const SizedBox(height: 16),
              const Divider(color: AppColors.darkBorder, height: 1),
              const SizedBox(height: 16),

              Text(
                  '${money(bid.labourCost)} labour + ${money(bid.partsCost)} parts',
                  style: const TextStyle(
                      color: AppColors.darkTextSecondary,
                      fontFamily: 'DM Sans')),
              Text(bid.priceLabel,
                  key: const Key('confirmed-total'),
                  style: const TextStyle(
                      color: AppColors.darkAccent,
                      fontFamily: 'Syne',
                      fontSize: 18)),
              const SizedBox(height: 12),
              JobContactActions(
                  booking: _booking,
                  mechanic: false,
                  enabled: _assignment.verified && !_assignment.loading),

              const SizedBox(height: 12),

              // 4-step progress tracker
              _buildProgressTracker(),
            ],
          ),
        ),
      ),
    );
  }

  // ── Progress tracker ───────────────────────────────────────────────────────

  Widget _buildProgressTracker() {
    return Row(
      children: [
        for (int i = 0; i < _steps.length; i++) ...[
          Expanded(
            child: Column(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: i <= _currentStep
                        ? AppColors.darkPrimary
                        : AppColors.darkSurfaceVariant,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    _steps[i].icon,
                    color: i <= _currentStep
                        ? Colors.white
                        : AppColors.darkTextSecondary,
                    size: 16,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _steps[i].label,
                  style: TextStyle(
                    color: i <= _currentStep
                        ? AppColors.darkPrimary
                        : AppColors.darkTextSecondary,
                    fontFamily: 'DM Sans',
                    fontSize: 10,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
          if (i < _steps.length - 1)
            Expanded(
              child: Container(
                height: 2,
                margin: const EdgeInsets.only(bottom: 18),
                color: i < _currentStep
                    ? AppColors.darkPrimary
                    : AppColors.darkBorder,
              ),
            ),
        ],
      ],
    );
  }
}
