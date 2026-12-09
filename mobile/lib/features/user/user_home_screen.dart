import '../../core/widgets/assignment_panel.dart';
import '../../models/booking_arguments.dart';
import '../../providers/assignment_controller.dart';
import '../../services/assignment_service.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/onraasta_theme.dart';
import '../../core/widgets/onraasta_card.dart';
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
    final colors = theme.colorScheme;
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
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: UiMetrics.pageWidth),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
              children: [
                Row(children: [
                  const OnRaastaLogo(),
                  const SizedBox(width: 10),
                  Expanded(
                      child: Text.rich(
                          TextSpan(text: 'On', children: [
                            TextSpan(
                                text: 'Raasta',
                                style: TextStyle(color: colors.secondary)),
                          ]),
                          style: theme.textTheme.titleLarge)),
                  const NotificationBell(),
                ]),
                const SizedBox(height: UiMetrics.section),
                Semantics(
                    header: true,
                    child: Text(
                      _driverName == null
                          ? 'Driver home'
                          : 'Welcome, $_driverName',
                      style: theme.textTheme.headlineMedium,
                    )),
                const SizedBox(height: 12),
                Material(
                  color: const Color(0xFF122B54),
                  borderRadius: BorderRadius.circular(UiMetrics.radius),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => context.push('/report-breakdown'),
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Row(children: [
                        const IconTile(Icons.car_crash_outlined,
                            tint: Color(0xFFBDD3FF)),
                        const SizedBox(width: 12),
                        Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Text('Request assistance',
                                  style: theme.textTheme.titleLarge
                                      ?.copyWith(color: Colors.white)),
                              const SizedBox(height: 4),
                              const Text(
                                  'Report a breakdown and find nearby mechanics.',
                                  style: TextStyle(
                                      color: Color(0xFFD5E2FA), height: 1.35)),
                            ])),
                        const SizedBox(width: 6),
                        const Icon(Icons.arrow_forward_rounded,
                            color: Colors.white),
                      ]),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                OnRaastaCard(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      SectionHeading('Emergency help',
                          action: SosButton(
                              onPressed: () => context.push('/safety'))),
                      const SafetyShareIndicator(),
                    ])),
                const SizedBox(height: 12),
                AssignmentPanel(
                    controller: _assignments,
                    onOpen: _openAssignment,
                    margin: EdgeInsets.zero),
                const SizedBox(height: UiMetrics.section),
                const SectionHeading('Quick services'),
                const SizedBox(height: 8),
                const _QuickServices(),
                const SizedBox(height: UiMetrics.section),
                OnRaastaCard(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      SectionHeading('Nearby help',
                          description: locationStatus,
                          action: IconButton(
                            tooltip: 'Refresh location and recenter',
                            onPressed: _locationLoading ? null : _recenter,
                            icon: const Icon(Icons.my_location_rounded),
                          )),
                      if (_locationLoading)
                        const LinearProgressIndicator(
                            semanticsLabel: 'Checking location'),
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          height: 210,
                          child: GoogleMap(
                            initialCameraPosition:
                                CameraPosition(target: mapCenter, zoom: 14),
                            markers: _markers,
                            myLocationButtonEnabled: false,
                            myLocationEnabled: false,
                            zoomControlsEnabled: false,
                            mapToolbarEnabled: false,
                            compassEnabled: false,
                            onMapCreated: (controller) {
                              _mapController = controller;
                              if (_userLocation case final location?) {
                                controller.animateCamera(
                                    CameraUpdate.newLatLngZoom(location, 14));
                              }
                            },
                          ),
                        ),
                      ),
                    ])),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickServices extends StatelessWidget {
  const _QuickServices();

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

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final theme = Theme.of(context);
      final columns = constraints.maxWidth >= 520 ? 4 : 2;
      final width = (constraints.maxWidth - 8 * (columns - 1)) / columns;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (icon, label, prefill) in services)
            SizedBox(
                width: width,
                child: OnRaastaCard(
                  padding: const EdgeInsets.all(10),
                  onTap: () => context
                      .push('/report-breakdown', extra: {'prefill': prefill}),
                  child: Row(children: [
                    Icon(icon, size: 20, color: theme.colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(label, style: theme.textTheme.labelLarge)),
                  ]),
                )),
        ]),
        const SizedBox(height: 8),
        TextButton.icon(
            onPressed: () => context.push('/obd-diagnostics'),
            icon: const Icon(Icons.monitor_heart_outlined),
            label: const Text('OBD-II diagnostics')),
      ]);
    });
  }
}
