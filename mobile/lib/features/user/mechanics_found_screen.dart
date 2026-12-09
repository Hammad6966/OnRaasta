import 'dart:async';
import '../../models/recommendation.dart';
import '../../providers/recommendation_controller.dart';
import '../../services/ai_service.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/widgets/screen_section.dart';
import '../../core/widgets/onraasta_button.dart';
import '../../core/widgets/onraasta_card.dart';
import '../../services/auth_service.dart';

import '../../models/bid_model.dart';
import '../../models/booking_arguments.dart';
import '../../providers/job_provider.dart';
import '../../services/bidding_service.dart';
import '../../services/socket_service.dart';

// ── Model ─────────────────────────────────────────────────────────────────────

class MechanicsFoundScreen extends StatefulWidget {
  final Map<String, dynamic> job;

  const MechanicsFoundScreen(
      {super.key, required this.job, this.bidding, this.ai});
  final BiddingService? bidding;
  final AiService? ai;

  @override
  State<MechanicsFoundScreen> createState() => _MechanicsFoundScreenState();
}

class _MechanicsFoundScreenState extends State<MechanicsFoundScreen>
    with WidgetsBindingObserver {
  late final JobBidsController _controller;
  late final RecommendationController _recommendations;
  BiddingService get _bidding => widget.bidding ?? BiddingService.instance;
  List<BidModel> get _bids => _controller.bids;
  int _selectedTab = 0;
  bool _isAccepting = false;
  bool _requestExpired = false;
  Timer? _requestDeadline;
  DateTime? get _expiresAt =>
      DateTime.tryParse(textValue(widget.job['expiresAt']) ?? '');
  static const _tabLabels = ['Recommended', 'Cheapest', 'Fastest', 'Closest'];

  List<BidModel> get _sortedBids =>
      sortedOffers(_bids, _selectedTab, _recommendations.rankings);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _recommendations = RecommendationController(
        jobId: objectId(widget.job['_id']) ?? '',
        load: (widget.ai ?? AiService.instance).recommendations)
      ..addListener(_rankingUpdated);
    _controller = JobBidsController(
        jobId: objectId(widget.job['_id']) ?? '', load: _bidding.loadBids);
    _controller.addListener(_updated);
    SocketService().on('bid:new', _onBid);
    SocketService().on('bid:changed', _onBidChanged);
    SocketService().on('job:status_changed', _onStatus);
    SocketService().on('bid:accepted', _onStatus);
    SocketService().on('connect', _onReconnect);
    _connectSocket();
    _requestExpired = widget.job['closureReason'] == 'request_expired';
    final expiresAt = _expiresAt;
    if (expiresAt != null && !_requestExpired) {
      final delay = expiresAt.difference(DateTime.now());
      _requestDeadline =
          Timer(delay.isNegative ? Duration.zero : delay, _refreshAll);
    }
    _controller.refresh();
  }

  void _updated() {
    _recommendations.updateBids(_controller.bids);
    if (mounted) setState(() {});
  }

  void _rankingUpdated() {
    if (mounted) setState(() {});
  }

  Future<void> _refreshAll() async {
    await _controller.refresh();
    if (mounted && _expiresAt != null && !_requestExpired) {
      try {
        final expired = await _bidding.requestExpired(_controller.jobId);
        if (mounted && expired) setState(() => _requestExpired = true);
      } catch (_) {/* Bid data and retry remain available. */}
    }
    if (mounted && !_requestExpired && _bids.any((b) => b.canAccept)) {
      await _recommendations.refresh();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshAll();
  }

  void _onReconnect(dynamic _) => _refreshAll();
  void _onBid(dynamic data) => _controller.receive(data);
  void _onBidChanged(dynamic value) {
    final data = objectMap(value);
    if (objectId(data['jobId']) != _controller.jobId) return;
    final id = objectId(data['bidId']);
    for (final bid in _bids) {
      if (bid.bidId == id &&
          ['expired', 'withdrawn'].contains(data['status'])) {
        _controller.receive({...data, 'mechanicId': bid.mechanicId});
        break;
      }
    }
    _onStatus(data);
  }

  void _onStatus(dynamic data) {
    if (objectId(objectMap(data)['jobId']) == _controller.jobId) {
      if (objectMap(data)['closureReason'] == 'request_expired' && mounted) {
        setState(() => _requestExpired = true);
      }
      _recommendations.invalidate();
      _refreshAll();
    }
  }

  Future<void> _connectSocket() async {
    final token = await AuthService.instance.getAccessToken();
    if (mounted && token != null && token.isNotEmpty) {
      SocketService().connect(token);
    }
    // R02 joins the authenticated personal room on the server.
  }

  @override
  void dispose() {
    _requestDeadline?.cancel();
    SocketService().off('bid:new', _onBid);
    SocketService().off('bid:changed', _onBidChanged);
    SocketService().off('job:status_changed', _onStatus);
    SocketService().off('bid:accepted', _onStatus);
    SocketService().off('connect', _onReconnect);
    WidgetsBinding.instance.removeObserver(this);
    _recommendations.removeListener(_rankingUpdated);
    _recommendations.dispose();
    _controller.removeListener(_updated);
    _controller.dispose();
    super.dispose();
  }

  Future<void> _viewProfile(BidModel bid) async {
    await context.push('/mechanic-profile',
        extra: BidSelection(job: widget.job, bid: bid));
    if (mounted) _refreshAll();
  }

  Future<void> _acceptBid(BidModel bid) async {
    if (_isAccepting) return;
    setState(() => _isAccepting = true);
    try {
      final booking =
          await _bidding.accept(BidSelection(job: widget.job, bid: bid));
      if (!mounted || booking == null) return;
      await context.push('/live-tracking', extra: booking);
      if (mounted) _controller.refresh();
    } on BidFlowException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.message,
              style: TextStyle(color: Theme.of(context).colorScheme.error))));
      if (e.statusCode == 401) {
        context.go('/login');
      } else {
        _controller.refresh();
      }
    } finally {
      if (mounted) setState(() => _isAccepting = false);
    }
  }

  String _initials(String name) {
    final parts = name.trim().split(' ').where((p) => p.isNotEmpty).toList();
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return parts.isNotEmpty ? parts[0][0].toUpperCase() : '?';
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final sorted = _sortedBids;
    final ranked = {
      for (final rank in _recommendations.rankings) rank.bidId: rank
    };

    return Scaffold(
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Top bar ──────────────────────────────────────────────────────────
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 12, 12),
              child: Row(children: [
                BackButton(onPressed: () => context.pop()),
                Expanded(
                    child: SectionHeading(
                  'Mechanic offers',
                  description:
                      '${_bids.length} bid${_bids.length == 1 ? '' : 's'} received',
                  action: IconButton(
                      tooltip: 'Refresh bids',
                      onPressed: _refreshAll,
                      icon: const Icon(Icons.refresh_rounded)),
                )),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Sort offers',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 6),
                Wrap(spacing: 8, runSpacing: 4, children: [
                  for (var index = 0; index < _tabLabels.length; index++)
                    ChoiceChip(
                      label: Text(_tabLabels[index]),
                      selected: _selectedTab == index,
                      onSelected: (_) => setState(() => _selectedTab = index),
                    ),
                ]),
              ],
            ),
          ),
          if (textValue(widget.job['faultClass'] ??
                  objectMap(widget.job['aiDiagnosis'])['fault_class'])
              case final fault? when fault != 'unknown')
            Chip(label: Text(fault.replaceAll('_', ' '))),

          // ── Bids list / empty state ──────────────────────────────────────────
          if (_requestExpired)
            const Padding(
              padding: EdgeInsets.all(16),
              child:
                  Text('This request expired before a mechanic was assigned.'),
            ),
          if (!_requestExpired && _selectedTab == 0 && _bids.isNotEmpty)
            ExpansionTile(
              title: const Text('How offers are ranked'),
              subtitle: _recommendations.loading
                  ? const Text('Updating recommendations')
                  : _recommendations.error != null
                      ? const Text('Recommendations unavailable')
                      : null,
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_recommendations.error ??
                    'Recommendations compare skills, distance, reviews and price. Other offers are still available below.'),
                if (_recommendations.truncated)
                  const Text('Some offers arrived after the comparison.'),
                if (!_recommendations.loading && _recommendations.error == null)
                  TextButton(
                    onPressed: _recommendations.refresh,
                    child: const Text('Retry Ranking'),
                  ),
              ],
            ),
          if (!_requestExpired &&
              _selectedTab == 0 &&
              _bids.isNotEmpty &&
              _recommendations.error != null)
            TextButton(
                onPressed: _recommendations.refresh,
                child: const Text('Retry Ranking')),
          if (_controller.loading) const LinearProgressIndicator(),
          if (_controller.error != null)
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(_controller.error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error))),
          Expanded(
            child: sorted.isEmpty
                ? _controller.loading
                    ? const Center(child: CircularProgressIndicator())
                    : _EmptyState(onRefresh: _controller.refresh)
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    itemCount: sorted.length,
                    itemBuilder: (context, index) {
                      final bid = sorted[index];
                      final animate =
                          bid.isNew && !MediaQuery.disableAnimationsOf(context);
                      return TweenAnimationBuilder<double>(
                        key: ValueKey(bid.bidId),
                        tween: Tween(begin: animate ? 18 : 0, end: 0),
                        duration: animate
                            ? const Duration(milliseconds: 250)
                            : Duration.zero,
                        curve: Curves.easeOut,
                        builder: (_, offset, child) => Transform.translate(
                            offset: Offset(offset, 0), child: child),
                        child: _BidCard(
                          bid: bid,
                          recommendation: ranked[bid.bidId],
                          explain: _selectedTab == 0,
                          isAccepting: _isAccepting,
                          initials: _initials(bid.mechanicName),
                          onAccept: !_requestExpired && bid.canAccept ||
                                  bid.status == 'accepted'
                              ? () => _acceptBid(bid)
                              : null,
                          onViewProfile: () => _viewProfile(bid),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

// ── Bid card widget ───────────────────────────────────────────────────────────

class _BidCard extends StatelessWidget {
  final BidModel bid;
  final Recommendation? recommendation;
  final bool explain;
  final bool isAccepting;
  final String initials;
  final VoidCallback? onAccept;
  final VoidCallback onViewProfile;

  const _BidCard({
    required this.bid,
    this.recommendation,
    this.explain = false,
    required this.isAccepting,
    required this.initials,
    required this.onAccept,
    required this.onViewProfile,
  });

  @override
  Widget build(BuildContext context) {
    final typography = Theme.of(context).textTheme;
    final visibleSkills =
        (recommendation?.skills ?? bid.skills).take(2).toList();

    final colors = Theme.of(context).colorScheme;
    final verification = bid.cnicVerified
        ? 'Identity verified'
        : bid.cnicStatusLabel != 'Unavailable'
            ? bid.cnicStatusLabel
            : bid.isApproved == true
                ? 'Approved mechanic'
                : 'Verification unavailable';

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: OnRaastaCard(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── Top row: avatar + info + price ─────────────────────────────────
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Avatar
                CircleAvatar(
                  radius: 24,
                  backgroundColor: colors.primaryContainer,
                  child: Text(
                    initials,
                    style: TextStyle(
                      color: colors.onSurface,
                      fontFamily: 'Syne',
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 12),

                // Name + rating + skills
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        bid.mechanicName,
                        style: typography.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 4,
                        children: [
                          Icon(Icons.star_rounded,
                              color: colors.secondary, size: 14),
                          Text(recommendation?.ratingLabel ?? bid.ratingLabel,
                              style: typography.bodySmall),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(verification,
                          style: typography.bodySmall?.copyWith(
                            color: bid.cnicVerified ? colors.secondary : null,
                          )),
                    ],
                  ),
                ),

                if (bid.isNew)
                  Icon(Icons.fiber_new_rounded,
                      color: colors.secondary, semanticLabel: 'New offer'),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Wrap(
                spacing: 16,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(bid.priceLabel, style: typography.headlineSmall),
                  Text(bid.etaLabel, style: typography.bodyMedium),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (bid.estimatedBookingAt case final estimate?)
              Text('Estimated booking time: ${localBookingTime(estimate)}',
                  style: typography.bodyMedium),
            if (recommendation case final match?) ...[
              const SizedBox(height: 8),
              Text(
                  'Within ${match.distanceKm.toStringAsFixed(1)} km in a straight line',
                  style: typography.bodySmall),
              if (explain)
                Text(
                    match.matchedSkills.isEmpty
                        ? 'No matching skills listed'
                        : 'Matching skills: ${match.matchedSkills.join(', ')}',
                    style: typography.bodySmall),
            ],
            if (visibleSkills.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Skills: ${visibleSkills.join(', ')}',
                  style: typography.bodySmall),
            ],
            const SizedBox(height: 16),
            Divider(color: colors.outlineVariant, height: 1),
            const SizedBox(height: 16),

            // ── Action buttons ──────────────────────────────────────────────────
            OnRaastaButton(
              label: bid.status == 'accepted'
                  ? 'View Booking'
                  : bid.status == 'pending'
                      ? 'Select Offer'
                      : bid.status ?? 'Unavailable',
              isLoading: isAccepting,
              onPressed: onAccept,
            ),
            const SizedBox(height: 10),
            OnRaastaButton(
              label: 'View Profile',
              isPrimary: false,
              onPressed: onViewProfile,
            ),
          ],
        ),
      ),
    );
  }
}

// ── Empty state ───────────────────────────────────────────────────────────────

class _EmptyState extends StatelessWidget {
  final VoidCallback onRefresh;
  const _EmptyState({required this.onRefresh});
  @override
  Widget build(BuildContext context) => SectionEmptyState(
        icon: Icons.handyman_outlined,
        title: 'No bids yet',
        message: 'New mechanic offers will appear here.',
        action: OutlinedButton(
          onPressed: onRefresh,
          child: const Text('Refresh bids'),
        ),
      );
}
