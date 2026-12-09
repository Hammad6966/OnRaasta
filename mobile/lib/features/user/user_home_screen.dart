import '../../core/widgets/assignment_panel.dart';
import '../../models/booking_arguments.dart';
import '../../providers/assignment_controller.dart';
import '../../services/assignment_service.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/onraasta_map_style.dart';
import '../../core/widgets/map_dashboard.dart';
import '../../core/widgets/onraasta_logo.dart';
import '../../core/widgets/screen_section.dart';
import '../../core/widgets/sos_button.dart';
import '../../services/foreground_location.dart';
import '../../services/mechanic_service.dart';
import '../../services/auth_service.dart';
import '../../services/socket_service.dart';
import '../shared/notifications_screen.dart';
import 'safety_screen.dart';

class UserHomeScreen extends StatefulWidget {
  const UserHomeScreen({super.key});

  @override
  State<UserHomeScreen> createState() => _UserHomeScreenState();
}

class _UserHomeScreenState extends State<UserHomeScreen>
    with WidgetsBindingObserver {
  GoogleMapController? _mapController;
  late final AssignmentInboxController _assignments;
  bool _openingAssignment = false;
  LatLng? _userLocation;
  final Set<Marker> _markers = {};
  int _nearbyCount = 0;
  bool _locationLoading = true;
  String? _nearbyError;
  int _generation = 0;
  Timer? _refresh;
  bool _foreground = true;
  String? _driverName;

  static const LatLng _lahoreFallback = LatLng(31.5204, 74.3587);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _assignments = AssignmentInboxController(
        socket: SocketService(),
        loadActive: AssignmentService.instance.recover,
        loadOne: AssignmentService.instance.load);
    _assignments.refresh();
    _init();
    _startRefresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refresh?.cancel();
    _assignments.dispose();
    ++_generation;
    _mapController?.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final token = await AuthService.instance.getAccessToken();
    if (!mounted) return;
    if (token != null) {
      SocketService().connect(token);
    }
    final session = await AuthService.instance.snapshot();
    if (!mounted) return;
    final user = session['user'];
    final name = user is Map ? user['name'] : null;
    if (name is String && name.trim().isNotEmpty) {
      setState(() => _driverName = name.trim().split(RegExp(r'\s+')).first);
    }
    await _getLocation();
  }

  Future<void> _openAssignment(AcceptedBooking booking) async {
    if (_openingAssignment) return;
    _openingAssignment = true;
    try {
      await context.push('/live-tracking', extra: booking);
    } finally {
      if (mounted) {
        _openingAssignment = false;
        _assignments.refresh();
      }
    }
  }

  void _startRefresh() {
    _refresh?.cancel();
    _refresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_locationLoading) _getLocation();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _foreground = true;
      _assignments.refresh();
      _startRefresh();
      _getLocation();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      _foreground = false;
      _refresh?.cancel();
      ++_generation;
      if (mounted) {
        setState(() {
          _locationLoading = false;
          _nearbyCount = 0;
        });
      }
    }
  }

  Future<void> _getLocation() async {
    if (!mounted || !_foreground) return;
    final generation = ++_generation;
    setState(() {
      _locationLoading = true;
      _nearbyError = null;
    });
    try {
      final point = await DeviceForegroundLocation().current();
      if (!mounted || !_foreground || generation != _generation) return;
      final loc = LatLng(point.lat, point.lng);
      setState(() {
        _userLocation = loc;
        _markers.removeWhere((m) => m.markerId.value == 'user');
        _markers.add(Marker(
            markerId: const MarkerId('user'),
            position: loc,
            icon: BitmapDescriptor.defaultMarkerWithHue(
                BitmapDescriptor.hueAzure),
            infoWindow: const InfoWindow(title: 'You are here')));
      });
      _mapController?.animateCamera(CameraUpdate.newLatLngZoom(loc, 14));
      final count = await MechanicService.instance.nearbyCount(point);
      if (!mounted || !_foreground || generation != _generation) return;
      setState(() {
        _nearbyCount = count;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _nearbyError = e is LocationFailure
            ? e.message
            : 'Nearby discovery unavailable. Tap refresh to retry.';
        _nearbyCount = 0;
      });
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _locationLoading = false);
      }
    }
  }

  void _recenter() {
    _getLocation();
    final target = _userLocation ?? _lahoreFallback;
    _mapController?.animateCamera(CameraUpdate.newLatLngZoom(target, 14));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mapCenter = _userLocation ?? _lahoreFallback;
    final locationStatus = _locationLoading
        ? 'Checking your location…'
        : _nearbyError ??
            switch (_nearbyCount) {
              0 => 'No mechanics available nearby',
              1 => '1 mechanic available nearby',
              _ => '$_nearbyCount mechanics available nearby',
            };

    return Scaffold(
      body: LayoutBuilder(builder: (context, bounds) {
        final mapHeight =
            (bounds.maxHeight * .59).clamp(235.0, 520.0).toDouble();
        return ListView(
          padding: EdgeInsets.zero,
          children: [
            MapHero(
              height: mapHeight,
              map: GoogleMap(
                style: onRaastaMapStyle(context),
                initialCameraPosition:
                    CameraPosition(target: mapCenter, zoom: 14),
                markers: _markers,
                myLocationButtonEnabled: false,
                myLocationEnabled: false,
                zoomControlsEnabled: false,
                mapToolbarEnabled: false,
                compassEnabled: false,
                padding:
                    const EdgeInsets.only(bottom: MapHero.attributionPadding),
                onMapCreated: (controller) {
                  _mapController = controller;
                  if (_userLocation case final location?) {
                    controller.animateCamera(
                        CameraUpdate.newLatLngZoom(location, 14));
                  }
                },
              ),
              controls: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      child: MapSurface(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          child: Row(children: [
                            const OnRaastaLogo(size: 32),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                        _userLocation == null
                                            ? 'Location'
                                            : 'Current location',
                                        style: theme.textTheme.titleMedium),
                                    Text(locationStatus,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall),
                                    if (_locationLoading)
                                      const LinearProgressIndicator(
                                          semanticsLabel: 'Checking location'),
                                  ]),
                            ),
                          ]),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    const NotificationBell(),
                  ]),
                  const SizedBox(height: 10),
                  Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        MapSurface(
                          child: IconButton(
                            constraints: const BoxConstraints(
                                minWidth: 48, minHeight: 48),
                            tooltip: 'Refresh location and recenter',
                            onPressed: _locationLoading ? null : _recenter,
                            icon: const Icon(Icons.my_location_rounded),
                          ),
                        ),
                        SosButton(onPressed: () => context.push('/safety')),
                      ]),
                ],
              ),
            ),
            ListenableBuilder(
              listenable: _assignments,
              builder: (context, _) {
                final hasActiveJob = _assignments.bookings.isNotEmpty;
                final assignments = AssignmentPanel(
                  controller: _assignments,
                  onOpen: _openAssignment,
                  margin: EdgeInsets.zero,
                );
                return MapActionSheet(children: [
                  Text('How can we help?',
                      style: theme.textTheme.headlineMedium),
                  if (_driverName case final driverName?)
                    Text('Welcome, $driverName'),
                  const SizedBox(height: 16),
                  DashboardAction(
                    title: 'Request Assistance',
                    description:
                        'Tell us what happened and find a nearby mechanic.',
                    icon: Icons.car_repair_rounded,
                    tone: DashboardActionTone.primary,
                    onTap: () => context.push('/report-breakdown'),
                  ),
                  const SizedBox(height: 18),
                  const SafetyShareIndicator(),
                  if (hasActiveJob) ...[
                    assignments,
                    const SizedBox(height: 18)
                  ],
                  DashboardAction(
                    title: 'Safety',
                    icon: Icons.shield_outlined,
                    tone: DashboardActionTone.orange,
                    onTap: () => context.push('/safety'),
                  ),
                  const SizedBox(height: 12),
                  DashboardAction(
                    title: 'Vehicle tools',
                    icon: Icons.car_repair_outlined,
                    onTap: () => _openVehicleTools(context),
                  ),
                  const SizedBox(height: 18),
                  if (!hasActiveJob) assignments,
                ]);
              },
            ),
          ],
        );
      }),
    );
  }

  Future<void> _openVehicleTools(BuildContext context) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              const SectionHeading('Vehicle tools'),
              const SizedBox(height: 12),
              ActionTile(
                icon: Icons.monitor_heart_outlined,
                title: 'OBD-II diagnostics',
                onTap: () => Navigator.pop(context, '/obd-diagnostics'),
              ),
              const Divider(),
              const SectionHeading('Common breakdowns',
                  description: 'Start with a description you can edit.'),
              for (final (icon, label, prefill) in _QuickServices.services)
                ActionTile(
                  icon: icon,
                  title: label,
                  onTap: () => Navigator.pop(context, prefill),
                ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted || choice == null) return;
    if (choice == '/obd-diagnostics') {
      context.push(choice);
    } else {
      context.push('/report-breakdown', extra: {'prefill': choice});
    }
  }
}

abstract final class _QuickServices {
  static const services = [
    (
      Icons.settings_outlined,
      'Engine help',
      'My engine is not working properly'
    ),
    (
      Icons.battery_charging_full_rounded,
      'Battery jump',
      "My car battery is dead and won't start"
    ),
    (
      Icons.tire_repair_rounded,
      'Flat tyre',
      'I have a flat tyre and need help'
    ),
    (
      Icons.local_gas_station_outlined,
      'Fuel delivery',
      'My car has run out of fuel'
    ),
  ];
}
