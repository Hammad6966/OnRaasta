import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../models/bid_model.dart';
import '../../models/booking_arguments.dart';
import '../../providers/assignment_controller.dart';
import '../../providers/job_tracking_publisher.dart';
import '../../core/widgets/job_sharing_banner.dart';
import '../../services/assignment_service.dart';
import '../../services/auth_service.dart';
import '../../services/driver_navigation.dart';
import '../../services/socket_service.dart';
import '../../core/widgets/assignment_state_banner.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/onraasta_button.dart';
import '../../core/widgets/status_badge.dart';
import '../shared/job_contact_actions.dart';

// ── Step config ───────────────────────────────────────────────────────────────

const _stepKeys = ['en_route', 'arrived', 'in_progress', 'completed'];

const _stepMeta = [
  (label: 'En Route', icon: Icons.directions_car_rounded),
  (label: 'Arrived', icon: Icons.location_on_rounded),
  (label: 'In Progress', icon: Icons.build_rounded),
  (label: 'Completed', icon: Icons.check_circle_rounded),
];

// ── Screen ────────────────────────────────────────────────────────────────────

class ActiveJobScreen extends StatefulWidget {
  final AcceptedBooking booking;
  final AssignmentDetailController? controller;
  final JobTrackingPublisher? tracking;

  const ActiveJobScreen(
      {super.key, required this.booking, this.controller, this.tracking});

  @override
  State<ActiveJobScreen> createState() => _ActiveJobScreenState();
}

class _ActiveJobScreenState extends State<ActiveJobScreen>
    with WidgetsBindingObserver {
  late final AssignmentDetailController _assignment;
  AcceptedBooking get _booking => _assignment.booking;
  String get _currentStatus => _booking.job['status'] as String;
  int get _stepIndex => _stepKeys
      .indexOf(_currentStatus == 'disputed' ? 'in_progress' : _currentStatus);
  bool get _isLoading => _assignment.updating;
  bool _navigating = false;
  bool get _canNavigate =>
      _assignment.verified &&
      !_assignment.accessDenied &&
      !_assignment.loading &&
      !_isLoading &&
      ['accepted', 'en_route'].contains(_currentStatus);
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
    if (mounted) {
      final publisher = widget.tracking ?? JobTrackingPublisher.current;
      if (_assignment.verified) {
        publisher?.observeAssignment(_booking);
      } else if (!_assignment.loading) {
        publisher?.stopForJob(_booking.jobId);
      }
      setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _assignment.reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _assignment.removeListener(_changed);
    _assignment.dispose();
    super.dispose();
  }

  Future<void> _updateStatus(String target) => _assignment.updateStatus(target);

  Future<void> _navigateToDriver() async {
    if (_navigating) return;
    setState(() => _navigating = true);
    final auth = AuthService.instance;
    final epoch = auth.epoch;
    final publisher = widget.tracking ?? JobTrackingPublisher.current;
    var continued = false;
    var launched = false;
    bool current() =>
        mounted &&
        auth.epoch == epoch &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    void message(String text) {
      if (!mounted || auth.epoch != epoch) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }

    try {
      await _assignment.reload();
      if (!current()) return;
      if (!_canNavigate) {
        message(_assignment.error ??
            'This assignment no longer allows navigation.');
        return;
      }
      final destination = breakdownCoordinates(_booking.job['location']);
      if (destination == null) {
        message('The saved breakdown location is unavailable.');
        return;
      }
      if (_currentStatus == 'en_route' &&
          !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          publisher != null) {
        try {
          if (await Permission.notification.isGranted &&
              current() &&
              _canNavigate) {
            continued = await publisher.continueWhileNavigating(_booking);
          }
        } catch (_) {
          /* External navigation remains available without background sharing. */
        }
        if (!continued && current()) {
          message(
              'GPS sharing will pause outside OnRaasta. Check GPS and notification permissions to share during navigation.');
        }
      }
      launched = await DriverNavigation.open(destination,
          stillAuthorized: () =>
              current() &&
              _canNavigate &&
              breakdownCoordinates(_booking.job['location']) == destination);
      if (!launched && current()) {
        message(
            'Could not open directions. Check for a maps app or browser and try again.');
      }
    } finally {
      if (continued && !launched) publisher?.stopContinuing();
      if (mounted) setState(() => _navigating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final description =
        _booking.job['description'] as String? ?? 'No description';
    final aiDiagnosis = _booking.job['aiDiagnosis'] as Map<String, dynamic>?;
    final faultClass =
        (aiDiagnosis?['fault_class'] as String? ?? '').replaceAll('_', ' ');
    final totalCost = _booking.bid.totalCost!;
    final earnings = money(totalCost * 0.85);
    final fee = money(totalCost * 0.15);

    if (_assignment.accessDenied) {
      return Scaffold(
          backgroundColor: AppColors.darkBg,
          body:
              SafeArea(child: AssignmentStateBanner(controller: _assignment)));
    }
    return Scaffold(
      backgroundColor: AppColors.darkBg,
      body: Column(
        children: [
          // ── Top bar ──────────────────────────────────────────────────────────
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                      child: Text('Active Job',
                          style: Theme.of(context).textTheme.titleLarge)),
                  const SizedBox(width: 8),
                  StatusBadge(status: _currentStatus),
                ],
              ),
            ),
          ),

          // ── Scrollable content ────────────────────────────────────────────────
          AssignmentStateBanner(controller: _assignment),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        JobSharingBanner(
                            publisher:
                                widget.tracking ?? JobTrackingPublisher.current,
                            jobId: _booking.jobId),
                        if (_assignment.verified)
                          TextButton.icon(
                            onPressed: () =>
                                context.push('/jobs/${_booking.jobId}/files'),
                            icon: const Icon(Icons.attach_file),
                            label: Text(_currentStatus == 'completed'
                                ? 'Photos and receipt'
                                : 'Job photos'),
                          ),
                        if (['accepted', 'en_route'].contains(_currentStatus))
                          FilledButton.icon(
                            onPressed: _navigating || _isLoading
                                ? null
                                : _navigateToDriver,
                            icon: const Icon(Icons.navigation_outlined),
                            label: Text(_navigating
                                ? 'Opening directions…'
                                : 'Navigate to Driver'),
                          ),
                        if (_currentStatus == 'en_route' &&
                            !kIsWeb &&
                            defaultTargetPlatform == TargetPlatform.android)
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 16),
                            child: Text(
                              'Starting navigation can keep sharing your GPS until travel ends.',
                              textAlign: TextAlign.center,
                              style:
                                  TextStyle(color: AppColors.darkTextSecondary),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // ── Progress tracker ──────────────────────────────────────────
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: AppColors.darkSurface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppColors.darkBorder),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: List.generate(_stepMeta.length, (index) {
                          final done = index < _stepIndex;
                          final active = index == _stepIndex;
                          final step = _stepMeta[index];
                          final accent = done
                              ? AppColors.darkSuccess
                              : active
                                  ? AppColors.darkPrimary
                                  : const Color(0xFF1E3A5F);
                          return Expanded(
                            child: Semantics(
                              selected: active,
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 2),
                                child: Column(
                                  children: [
                                    CircleAvatar(
                                      radius: 18,
                                      backgroundColor: accent,
                                      foregroundColor: done || active
                                          ? Colors.white
                                          : AppColors.darkTextSecondary,
                                      child: Icon(
                                        done ? Icons.check_rounded : step.icon,
                                        size: 16,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      step.label,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: done || active
                                            ? Colors.white
                                            : AppColors.darkTextSecondary,
                                        fontWeight: active
                                            ? FontWeight.w700
                                            : FontWeight.w400,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                    ),
                  ),

                  // ── User info card ────────────────────────────────────────────
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: AppColors.darkSurface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppColors.darkBorder),
                      ),
                      child: Row(
                        children: [
                          const CircleAvatar(
                            radius: 24,
                            backgroundColor: Color(0xFF1E3A5F),
                            child: Icon(
                              Icons.person,
                              color: Color(0xFF94A3B8),
                              size: 24,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Customer',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                              Text(
                                textValue(_booking.driver['name']) ??
                                    'Customer name unavailable',
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                          const Spacer(),
                        ],
                      ),
                    ),
                  ),

                  // ── Job details card ──────────────────────────────────────────
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: JobContactActions(
                        booking: _booking,
                        mechanic: true,
                        enabled: _assignment.verified && !_assignment.loading),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(16),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: AppColors.darkSurface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppColors.darkBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Job Details',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            description,
                            style: const TextStyle(
                              fontSize: 14,
                              color: Color(0xFF94A3B8),
                            ),
                          ),
                          if (aiDiagnosis != null && faultClass.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                const Icon(
                                  Icons.psychology,
                                  color: AppColors.darkPrimary,
                                  size: 16,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  faultClass,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: AppColors.darkAccent,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                  // ── Earnings card ─────────────────────────────────────────────
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      margin: const EdgeInsets.only(bottom: 24),
                      decoration: BoxDecoration(
                        color: AppColors.darkSurface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppColors.darkBorder),
                      ),
                      child: Column(
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Expanded(
                                  child: Text(
                                'Your Earnings',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              )),
                              const SizedBox(width: 8),
                              Flexible(
                                  child: Text(
                                earnings,
                                textAlign: TextAlign.end,
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.darkSuccess,
                                ),
                              )),
                            ],
                          ),
                          Text(
                              '${money(_booking.bid.labourCost)} labour + ${money(_booking.bid.partsCost)} parts',
                              style: const TextStyle(
                                  color: AppColors.darkTextSecondary)),
                          Text(_booking.bid.priceLabel,
                              key: const Key('agreed-total'),
                              style:
                                  const TextStyle(color: AppColors.darkAccent)),
                          Text(
                              _booking.bid.eta == null
                                  ? 'ETA unavailable'
                                  : 'Offer ETA: ${_booking.bid.eta} min',
                              style: const TextStyle(
                                  color: AppColors.darkTextSecondary)),
                          const SizedBox(height: 4),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Expanded(
                                  child: Text(
                                'Platform fee (15%)',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF94A3B8),
                                ),
                              )),
                              const SizedBox(width: 8),
                              Flexible(
                                  child: Text(
                                fee,
                                textAlign: TextAlign.end,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.darkError,
                                ),
                              )),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // ── Bottom action button ──────────────────────────────────────────────
          Container(
            decoration: const BoxDecoration(
              color: AppColors.darkSurface,
              border: Border(top: BorderSide(color: AppColors.darkBorder)),
            ),
            padding: const EdgeInsets.all(16),
            child: SafeArea(
              top: false,
              child: _buildActionButton(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton() {
    if (!_assignment.verified || _assignment.loading || _assignment.updating) {
      return OnRaastaButton(
          label: 'Verifying saved job',
          isLoading: _assignment.loading || _assignment.updating,
          isDisabled: true,
          onPressed: null);
    }
    switch (_currentStatus) {
      case 'disputed':
        return OnRaastaButton(
            label: 'View dispute',
            onPressed: () async {
              await context.push('/jobs/${_booking.jobId}/dispute');
              if (mounted) await _assignment.reload();
            });
      case 'accepted':
        return OnRaastaButton(
            label: 'Start travel', onPressed: () => _updateStatus('en_route'));
      case 'en_route':
        return OnRaastaButton(
          label: "I've Arrived →",
          isLoading: _isLoading,
          onPressed: () => _updateStatus('arrived'),
        );
      case 'arrived':
        return OnRaastaButton(
          label: 'Start Repair →',
          isLoading: _isLoading,
          onPressed: () => _updateStatus('in_progress'),
        );
      case 'in_progress':
        return OnRaastaButton(
          label: 'Mark Complete ✓',
          isLoading: _isLoading,
          onPressed: () => _updateStatus('completed'),
        );
      default:
        return OnRaastaButton(
          label: _currentStatus == 'completed'
              ? 'Job Completed'
              : _currentStatus == 'cancelled'
                  ? 'Job Cancelled'
                  : 'Job unavailable',
          isPrimary: false,
          isDisabled: true,
          onPressed: null,
        );
    }
  }
}
