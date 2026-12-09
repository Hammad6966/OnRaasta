import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/map_dashboard.dart';
import '../../core/widgets/screen_section.dart';
import '../../core/widgets/status_badge.dart';
import '../../core/widgets/sos_button.dart';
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
    final status = _booking.job['status'] as String;
    if (_assignment.accessDenied) {
      return Scaffold(
        appBar: AppBar(title: const Text('Live tracking')),
        body: SafeArea(child: AssignmentStateBanner(controller: _assignment)),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Live tracking')),
      body: LayoutBuilder(builder: (context, bounds) {
        return ListView(
          padding: EdgeInsets.zero,
          children: [
            MapHero(
              height: (bounds.maxHeight * .61).clamp(235.0, 560.0).toDouble(),
              map: Stack(
                fit: StackFit.expand,
                children: [
                  GoogleMap(
                    initialCameraPosition:
                        CameraPosition(target: center, zoom: 14),
                    markers: _markers,
                    myLocationEnabled: false,
                    myLocationButtonEnabled: false,
                    zoomControlsEnabled: false,
                    mapToolbarEnabled: false,
                    compassEnabled: false,
                    style: Theme.of(context).brightness == Brightness.dark
                        ? _darkMapStyle
                        : null,
                    padding: const EdgeInsets.only(
                        bottom: MapHero.attributionPadding),
                    onMapCreated: (controller) {
                      _mapController = controller;
                      _fitInitialMechanic();
                      if (!_fittedMechanic) _recenter();
                    },
                  ),
                  Positioned(
                    bottom: 54,
                    right: 16,
                    child: MapSurface(
                      child: IconButton(
                        tooltip: 'Recenter tracking map',
                        constraints:
                            const BoxConstraints(minWidth: 48, minHeight: 48),
                        onPressed:
                            _userPosition == null && _tracking.location == null
                                ? null
                                : _recenter,
                        icon: const Icon(Icons.my_location_rounded),
                      ),
                    ),
                  ),
                ],
              ),
              controls: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                      child: MapSurface(
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: StatusBadge(status: status),
                    ),
                  )),
                  const SizedBox(width: 8),
                  SosButton(
                      onPressed: () => context.push('/safety',
                          extra: _assignment.verified ? _booking.jobId : null)),
                ],
              ),
            ),
            MapActionSheet(children: [
              SectionHeading(
                switch (status) {
                  'accepted' => 'Mechanic assigned',
                  'en_route' => 'Mechanic is on the way',
                  'arrived' => 'Mechanic has arrived',
                  'in_progress' => 'Repair in progress',
                  'completed' => 'Job completed',
                  'cancelled' => 'Booking cancelled',
                  _ => 'Booking status',
                },
                description: _tracking.location == null && status != 'en_route'
                    ? 'Live location unavailable'
                    : _tracking.label,
              ),
              const SizedBox(height: 10),
              AssignmentStateBanner(controller: _assignment),
              const SafetyShareIndicator(),
              _buildBottomSheet(),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _tracking.foreground ? _tracking.retry : null,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Refresh mechanic location'),
              ),
            ]),
          ],
        );
      }),
    );
  }

  Widget _buildBottomSheet() {
    final bid = _booking.bid;
    final mechanicName = bid.mechanicName;
    final rating = bid.ratingLabel;

    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeading(mechanicName,
            description: rating,
            action: const IconTile(Icons.handyman_outlined)),
        const SizedBox(height: 12),
        Text('ETA from mechanic’s offer', style: theme.textTheme.bodySmall),
        Text(bid.eta == null ? 'Unavailable' : '${bid.eta} min',
            style: theme.textTheme.titleLarge),

        if (_distanceLabel case final distance?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(distance, style: theme.textTheme.bodySmall),
          ),
        const SizedBox(height: 16),
        const Divider(height: 1),
        const SizedBox(height: 16),

        Text('${money(bid.labourCost)} labour + ${money(bid.partsCost)} parts',
            style: theme.textTheme.bodySmall),
        Text(bid.priceLabel,
            key: const Key('confirmed-total'),
            style: theme.textTheme.titleLarge
                ?.copyWith(color: theme.colorScheme.secondary)),
        const SizedBox(height: 12),
        JobContactActions(
            booking: _booking,
            mechanic: false,
            enabled: _assignment.verified && !_assignment.loading),

        const SizedBox(height: 12),

        // 4-step progress tracker
        _buildProgressTracker(),
      ],
    );
  }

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
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context).colorScheme.onSurfaceVariant,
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
