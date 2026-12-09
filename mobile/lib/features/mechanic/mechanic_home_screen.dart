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

    return ClipRRect(
      borderRadius: BorderRadius.circular(UiMetrics.radius),
      child: SizedBox(
        height: 190,
        child: GoogleMap(
          initialCameraPosition: CameraPosition(target: center, zoom: 14),
          markers: _currentLocation == null ? {} : {marker},
          myLocationEnabled: false,
          myLocationButtonEnabled: false,
          zoomControlsEnabled: false,
          mapToolbarEnabled: false,
          compassEnabled: false,
          style: Theme.of(context).brightness == Brightness.dark
              ? _darkMapStyle
              : null,
          onMapCreated: (controller) {
            _mapController = controller;
            if (_currentLocation case final location?) {
              controller
                  .animateCamera(CameraUpdate.newLatLngZoom(location, 14));
            }
          },
        ),
      ),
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
              style: theme.textTheme.titleMedium),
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
      body: SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: UiMetrics.pageWidth),
            child: CustomScrollView(slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                sliver: SliverToBoxAdapter(
                    child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      const OnRaastaLogo(),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Text.rich(
                              TextSpan(text: 'On', children: [
                                TextSpan(
                                    text: 'Raasta',
                                    style: TextStyle(
                                        color: theme.colorScheme.secondary)),
                              ]),
                              style: theme.textTheme.titleLarge)),
                      const NotificationBell(),
                      IconButton(
                        tooltip: 'Sign out',
                        onPressed: () async {
                          await AuthService.instance.logout();
                          if (context.mounted) context.go('/splash');
                        },
                        icon: const Icon(Icons.logout_rounded),
                      ),
                    ]),
                    const SizedBox(height: UiMetrics.section),
                    Semantics(
                        header: true,
                        child: Text(
                            _mechanicName.isEmpty
                                ? 'Mechanic dashboard'
                                : 'Welcome, $_mechanicName',
                            style: theme.textTheme.headlineMedium)),
                    if (_presence.completedJobs case final count?)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('$count completed jobs',
                            style: theme.textTheme.bodySmall),
                      ),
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
                    if ((_presence.error ?? _presence.feedError)
                        case final error?)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: ScreenNotice(
                            icon: Icons.error_outline,
                            message: error,
                            error: true),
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
                  ],
                )),
              ),
              if (_jobs.isEmpty && !busy)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverToBoxAdapter(
                      child: OnRaastaCard(
                          child: _EmptyState(isOnline: _isOnline))),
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
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 22, 16, 24),
                sliver: SliverToBoxAdapter(
                    child: OnRaastaCard(
                        child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SectionHeading('Service area map',
                        description: _currentLocation == null
                            ? 'Current location unavailable'
                            : 'Shows your current location'),
                    const SizedBox(height: 10),
                    _buildMap(),
                  ],
                ))),
              ),
            ]),
          ),
        ),
      ),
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
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          margin: const EdgeInsets.only(bottom: 10, top: 6),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.darkSurface,
            border: Border.all(
              color: job.isNew ? AppColors.darkAccent : AppColors.darkBorder,
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Header ──────────────────────────────────────────────────────
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          job.faultLabel?.toUpperCase() ?? 'Job Request',
                          style: const TextStyle(
                            color: Colors.white,
                            fontFamily: 'Syne',
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            const Icon(Icons.location_on_rounded,
                                color: AppColors.darkAccent, size: 12),
                            const SizedBox(width: 3),
                            Text(
                              job.distanceLabel,
                              style: const TextStyle(
                                color: AppColors.darkAccent,
                                fontFamily: 'DM Sans',
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Text(
                    job.timeAgo,
                    style: const TextStyle(
                      color: AppColors.darkTextSecondary,
                      fontFamily: 'DM Sans',
                      fontSize: 11,
                    ),
                  ),
                ],
              ),

              // ── Body ────────────────────────────────────────────────────────
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0x1A2563EB),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Center(
                      child: Text('🚗', style: TextStyle(fontSize: 18)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          job.description,
                          style: const TextStyle(
                            color: Colors.white,
                            fontFamily: 'DM Sans',
                            fontSize: 13,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (job.faultLabel != null) ...[
                          const SizedBox(height: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: AppColors.darkAccent.withOpacity(0.08),
                              border: Border.all(
                                  color: AppColors.darkAccent.withOpacity(0.2)),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text('🤖',
                                    style: TextStyle(fontSize: 12)),
                                const SizedBox(width: 6),
                                Text(
                                  'AI: ${job.faultLabel}',
                                  style: const TextStyle(
                                    color: AppColors.darkAccent,
                                    fontFamily: 'DM Sans',
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),

              // ── Footer ──────────────────────────────────────────────────────
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.only(top: 10),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: AppColors.darkBorder)),
                ),
                child: Row(
                  children: [
                    // Cost pill
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.darkAccent.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        'Est. PKR ${job.costMin ?? '?'}–${job.costMax ?? '?'}',
                        style: const TextStyle(
                          color: AppColors.darkAccent,
                          fontFamily: 'DM Sans',
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const Spacer(),
                    // Decline
                    _SmallButton(
                      label: 'Decline',
                      isPrimary: false,
                      onTap: onDecline,
                    ),
                    const SizedBox(width: 8),
                    // View
                    _SmallButton(
                      label: 'View →',
                      isPrimary: true,
                      onTap: onView,
                    ),
                    const SizedBox(width: 8),
                    _SmallButton(
                      label: 'Submit Bid',
                      isPrimary: false,
                      onTap: onActiveJob,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // NEW badge
        if (job.isNew)
          Positioned(
            top: -2,
            right: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.darkAccent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: AppColors.darkError,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Text(
                    'NEW',
                    style: TextStyle(
                      color: Colors.white,
                      fontFamily: 'Syne',
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

// ── Small button ──────────────────────────────────────────────────────────────

class _SmallButton extends StatelessWidget {
  final String label;
  final bool isPrimary;
  final VoidCallback onTap;

  const _SmallButton({
    required this.label,
    required this.isPrimary,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isPrimary ? AppColors.darkPrimary : Colors.transparent,
          border: isPrimary ? null : Border.all(color: AppColors.darkBorder),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isPrimary ? Colors.white : AppColors.darkTextSecondary,
            fontFamily: 'DM Sans',
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

// ── Empty state ───────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  final bool isOnline;
  const _EmptyState({required this.isOnline});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.inbox_rounded, color: AppColors.darkBorder, size: 56),
            const SizedBox(height: 16),
            Text(
              isOnline ? 'No new requests nearby' : 'You are offline',
              style: const TextStyle(
                color: Colors.white,
                fontFamily: 'Syne',
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isOnline
                  ? 'New jobs will appear here when users need help'
                  : 'Go online to start receiving job requests',
              style: const TextStyle(
                color: AppColors.darkTextSecondary,
                fontFamily: 'DM Sans',
                fontSize: 13,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

// ── Mechanic home wrapper (bottom nav shell) ──────────────────────────────────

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
