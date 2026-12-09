import '../../models/bid_model.dart';
import '../../core/widgets/assignment_panel.dart';
import '../../models/booking_arguments.dart';
import '../../providers/assignment_controller.dart';
import '../../services/assignment_service.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/home_tab_scaffold.dart';
import '../../core/widgets/onraasta_card.dart';
import '../../core/widgets/map_dashboard.dart';
import '../../core/widgets/onraasta_logo.dart';
import '../../core/widgets/screen_section.dart';
import '../../core/theme/onraasta_theme.dart';
import '../../models/job_request.dart';
export '../../models/job_request.dart' show JobRequest;
import '../../providers/mechanic_presence_controller.dart';
import '../../providers/job_tracking_publisher.dart';
import '../../services/foreground_location.dart';
import '../../services/mechanic_service.dart';
import '../../services/auth_service.dart';
import '../../services/socket_service.dart';
import 'mechanic_earnings_screen.dart';
import 'mechanic_profile_edit.dart';
import '../../services/profile_service.dart';
import '../shared/notifications_screen.dart';

// ── Dark map style ─────────────────────────────────────────────────────────────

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

// ── Job request model ─────────────────────────────────────────────────────────

class MechanicHomeScreen extends StatefulWidget {
  final MechanicPresenceController? presence;
  final AssignmentInboxController? assignments;
  final JobTrackingPublisher? tracking;
  const MechanicHomeScreen(
      {super.key, this.presence, this.assignments, this.tracking});

  @override
  State<MechanicHomeScreen> createState() => _MechanicHomeScreenState();
}

class _MechanicHomeScreenState extends State<MechanicHomeScreen>
    with WidgetsBindingObserver {
  late final MechanicPresenceController _presence;
  late final AssignmentInboxController _assignments;
  bool _openingAssignment = false;
  JobTrackingPublisher? _tracking;
  bool get _isOnline => _presence.online;
  String get _mechanicName => _presence.name;
  List<JobRequest> get _jobs => _presence.jobs;
  GoogleMapController? _mapController;
  LatLng? get _currentLocation => _presence.location == null
      ? null
      : LatLng(_presence.location!.lat, _presence.location!.lng);
  static const LatLng _fallback =
      LatLng(33.6844, 73.0479); // Viewport only, never submitted as GPS.
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _presence = widget.presence ??
        MechanicPresenceController(
            socket: SocketService(),
            gps: DeviceForegroundLocation.shared,
            token: AuthService.instance.getAccessToken,
            profile: MechanicService.instance.profile,
            loadRequests: MechanicService.instance.requests);
    _assignments = widget.assignments ??
        AssignmentInboxController(
            socket: SocketService(),
            loadActive: AssignmentService.instance.recover,
            loadOne: AssignmentService.instance.load,
            onUnavailable: _presence.invalidateOpportunity);
    _assignments.refresh();
    _presence.addListener(_updated);
    _presence.initialize();
    _presence.socket.on('job:status_changed', _completedStatus);
    ProfileService.mechanicChanges.addListener(_profileChanged);
    _tracking = widget.tracking ??
        (widget.presence == null
            ? JobTrackingPublisher(
                socket: SocketService(),
                gps: DeviceForegroundLocation.shared,
                assignments: AssignmentService.instance.active,
                profile: MechanicService.instance.profile,
                token: AuthService.instance.getAccessToken,
                setContinuedTracking:
                    DeviceForegroundLocation.shared.setContinuedTracking)
            : null);
    if (_tracking != null) {
      JobTrackingPublisher.current = _tracking;
      _tracking!.reconcile();
    }
  }

  void _completedStatus(dynamic data) {
    if (objectMap(data)['status'] == 'completed') _presence.initialize();
  }

  void _profileChanged() {
    _presence.initialize();
    _tracking?.reconcile();
  }

  void _updated() {
    if (mounted) setState(() {});
  }

  Future<void> _declineRequest(String jobId) async {
    try {
      await MechanicService.instance.declineRequest(jobId);
      if (mounted) _presence.invalidateOpportunity(jobId);
    } on SocketFailure catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
        if (error.status == 409) _presence.refreshRequests();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _assignments.refresh();
      _presence.initialize();
      _presence.setForeground(true);
      _tracking?.setForeground(true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      _tracking?.setForeground(false);
      _presence.setForeground(false,
          keepTransport: _tracking?.continuingInBackground ?? false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tracking?.dispose();
    _assignments.dispose();
    _presence.removeListener(_updated);
    ProfileService.mechanicChanges.removeListener(_profileChanged);
    _presence.socket.off('job:status_changed', _completedStatus);
    _presence.dispose();
    _mapController?.dispose();
    super.dispose();
  }

  Future<void> _openAssignment(AcceptedBooking booking) async {
    if (_openingAssignment) return;
    _openingAssignment = true;
    try {
      await context.push('/active-job', extra: booking);
    } finally {
      if (mounted) {
        _openingAssignment = false;
        _assignments.refresh();
      }
    }
  }

  Future<void> _toggleOnline() => _presence.toggle();

  Widget _buildMap() {
    final center = _currentLocation ?? _fallback;
    final marker = Marker(
      markerId: const MarkerId('mechanic'),
      position: center,
      icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueOrange),
      infoWindow: const InfoWindow(title: 'You'),
    );

    return GoogleMap(
      initialCameraPosition: CameraPosition(target: center, zoom: 14),
      markers: _currentLocation == null ? {} : {marker},
      myLocationEnabled: false,
      myLocationButtonEnabled: false,
      zoomControlsEnabled: false,
      mapToolbarEnabled: false,
      compassEnabled: false,
      padding: const EdgeInsets.only(bottom: MapHero.attributionPadding),
      style: Theme.of(context).brightness == Brightness.dark
          ? _darkMapStyle
          : null,
      onMapCreated: (controller) {
        _mapController = controller;
        if (_currentLocation case final location?) {
          controller.animateCamera(CameraUpdate.newLatLngZoom(location, 14));
        }
      },
    );
  }

  Widget _buildOnlineBar() {
    final theme = Theme.of(context);
    final tint = _isOnline
        ? (theme.brightness == Brightness.dark
            ? AppColors.darkSuccess
            : AppColors.lightSuccess)
        : theme.colorScheme.onSurfaceVariant;
    final canToggle =
        !_presence.busy && !_presence.loadingProfile && _presence.approved;
    return OnRaastaCard(
      padding: const EdgeInsets.all(18),
      color: theme.colorScheme.secondaryContainer,
      borderColor: Colors.transparent,
      child: Row(children: [
        IconTile(
            _isOnline
                ? Icons.cell_tower_rounded
                : Icons.power_settings_new_rounded,
            tint: tint),
        const SizedBox(width: 12),
        Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_isOnline ? "You're Online" : "You're Offline",
              style: theme.textTheme.titleLarge),
          const SizedBox(height: 3),
          Text(
              _presence.loadingProfile
                  ? 'Checking mechanic profile…'
                  : _isOnline
                      ? 'Receiving job requests'
                      : _presence.approved
                          ? 'Go online to receive jobs'
                          : 'Approval required to go online',
              style: theme.textTheme.bodySmall),
        ])),
        Semantics(
          label: 'Available for requests',
          child: Switch(
              value: _isOnline,
              onChanged: canToggle ? (_) => _toggleOnline() : null),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy =
        _presence.busy || _presence.loadingProfile || _presence.feedLoading;
    return Scaffold(
      body: LayoutBuilder(builder: (context, bounds) {
        return CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: MapHero(
                height: (bounds.maxHeight * .56).clamp(228.0, 500.0).toDouble(),
                map: _buildMap(),
                controls: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: MapSurface(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            child: Row(children: [
                              const OnRaastaLogo(size: 32),
                              const SizedBox(width: 8),
                              Expanded(
                                  child: Text(
                                      _currentLocation == null
                                          ? 'Location unavailable'
                                          : 'Current location',
                                      style: theme.textTheme.titleMedium)),
                            ]),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      const NotificationBell(),
                      const SizedBox(width: 8),
                      MapSurface(
                          child: IconButton(
                        tooltip: 'Sign out',
                        onPressed: () async {
                          await AuthService.instance.logout();
                          if (context.mounted) context.go('/splash');
                        },
                        icon: const Icon(Icons.logout_rounded),
                      )),
                    ]),
              ),
            ),
            SliverToBoxAdapter(
              child: MapActionSheet(children: [
                Semantics(
                    header: true,
                    child: Text(
                        _mechanicName.isEmpty
                            ? 'Mechanic dashboard'
                            : 'Welcome, $_mechanicName',
                        style: theme.textTheme.headlineMedium)),
                const SizedBox(height: 14),
                _buildOnlineBar(),
                const SizedBox(height: 12),
                AssignmentPanel(
                    controller: _assignments,
                    onOpen: _openAssignment,
                    margin: EdgeInsets.zero),
                if (busy)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: LinearProgressIndicator(
                        semanticsLabel: 'Updating mechanic dashboard'),
                  ),
                if ((_presence.error ?? _presence.feedError) case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: ScreenNotice(
                        icon: Icons.error_outline, message: error, error: true),
                  ),
                const SizedBox(height: UiMetrics.section),
                SectionHeading('Incoming requests',
                    action: IconButton(
                      tooltip: _presence.online
                          ? 'Refresh requests'
                          : 'Refresh approval',
                      onPressed: _presence.busy
                          ? null
                          : _presence.online
                              ? _presence.refreshRequests
                              : _presence.initialize,
                      icon: const Icon(Icons.refresh_rounded),
                    )),
              ]),
            ),
            if (_jobs.isEmpty && !busy)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverToBoxAdapter(
                    child:
                        OnRaastaCard(child: _EmptyState(isOnline: _isOnline))),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverList.builder(
                  itemCount: _jobs.length,
                  itemBuilder: (_, index) {
                    final job = _jobs[index];
                    return _JobCard(
                      job: job,
                      onDecline: () => _declineRequest(job.jobId),
                      onView: () => context.push('/new-request-detail',
                          extra: job.toJson()),
                      onActiveJob: () =>
                          context.push('/submit-bid', extra: job.toJson()),
                    );
                  },
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 20)),
          ],
        );
      }),
    );
  }
}

class _JobCard extends StatelessWidget {
  final JobRequest job;
  final VoidCallback onDecline;
  final VoidCallback onView;
  final VoidCallback onActiveJob;

  const _JobCard({
    required this.job,
    required this.onDecline,
    required this.onView,
    required this.onActiveJob,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: OnRaastaCard(
        borderColor: job.isNew ? AppColors.lightAccent : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (job.isNew)
                  Chip(
                    label: const Text('New'),
                    backgroundColor: colors.secondaryContainer,
                  ),
                Text(job.timeAgo, style: theme.textTheme.bodySmall),
              ],
            ),
            const SizedBox(height: 8),
            SectionHeading(job.faultLabel ?? 'Job request',
                description: job.distanceLabel,
                action: const IconTile(Icons.directions_car_outlined)),
            const SizedBox(height: 12),
            Text(job.description, style: theme.textTheme.bodyLarge),
            if (job.costMin != null && job.costMax != null) ...[
              const SizedBox(height: 10),
              Text(
                'Estimated cost: PKR ${job.costMin} to ${job.costMax}',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: colors.secondary),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: onView,
              child: const Text('View →'),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton(
                    onPressed: onActiveJob, child: const Text('Submit Bid')),
                TextButton(onPressed: onDecline, child: const Text('Decline')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final bool isOnline;
  const _EmptyState({required this.isOnline});

  @override
  Widget build(BuildContext context) => SectionEmptyState(
        icon: Icons.inbox_outlined,
        title: isOnline ? 'No new requests nearby' : 'You are offline',
        message: isOnline
            ? 'New jobs will appear here when users need help.'
            : 'Go online to start receiving job requests.',
      );
}

class MechanicHomeWrapper extends StatelessWidget {
  const MechanicHomeWrapper({super.key});

  static const _pages = <Widget>[
    MechanicHomeScreen(),
    MechanicEarningsScreen(),
    MechanicProfileEditScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return HomeTabScaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      pages: _pages,
      navigationColor: theme.colorScheme.surface,
      selectedColor: theme.colorScheme.primary,
      unselectedColor: theme.colorScheme.onSurfaceVariant,
      items: const [
        BottomNavigationBarItem(
          icon: Icon(Icons.home_rounded),
          label: 'Home',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.payments_rounded),
          label: 'Earnings',
        ),
        BottomNavigationBarItem(
          icon: Icon(Icons.person_rounded),
          label: 'Profile',
        ),
      ],
    );
  }
}
