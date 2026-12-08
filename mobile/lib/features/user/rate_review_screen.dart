import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../providers/review_form_controller.dart';
import '../../services/review_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/widgets/onraasta_button.dart';
import '../../models/bid_model.dart';
import '../../models/history_models.dart';

class RateReviewScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic> bid;
  final ReviewFormController? controller;

  const RateReviewScreen({super.key, required this.bid, this.controller});

  @override
  ConsumerState<RateReviewScreen> createState() => _RateReviewScreenState();
}

class _RateReviewScreenState extends ConsumerState<RateReviewScreen>
    with SingleTickerProviderStateMixin {
  int _selectedStars = 0;
  final List<String> _selectedTags = [];
  final TextEditingController _commentController = TextEditingController();
  late final ReviewFormController _review;
  bool _confirming = false;
  bool get _isLoading => _review.submitting;

  int _animatingStar = -1;
  late AnimationController _starAnimController;
  late Animation<double> _starScaleAnim;

  static const _tags = ReviewService.tags;

  @override
  void initState() {
    super.initState();
    _review = widget.controller ??
        ReviewFormController(
            jobId: widget.bid['jobId'] as String? ?? '',
            mechanicId: widget.bid['mechanicId'] as String? ?? '',
            bidId: widget.bid['bidId'] as String? ?? '',
            service: ReviewService.instance);
    _review.addListener(_changed);
    _review.reload();
    _commentController.addListener(() => setState(() {}));

    _starAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
    _starScaleAnim = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.3), weight: 50),
      TweenSequenceItem(tween: Tween(begin: 1.3, end: 1.0), weight: 50),
    ]).animate(CurvedAnimation(
      parent: _starAnimController,
      curve: Curves.easeInOut,
    ));
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _review.removeListener(_changed);
    _review.dispose();
    _commentController.dispose();
    _starAnimController.dispose();
    super.dispose();
  }

  String get _ratingLabel {
    switch (_selectedStars) {
      case 1:
        return 'Poor 😞';
      case 2:
        return 'Fair 😐';
      case 3:
        return 'Good 🙂';
      case 4:
        return 'Great 😊';
      case 5:
        return 'Excellent! 🌟';
      default:
        return 'Tap to rate';
    }
  }

  Future<void> _submitReview() async {
    if (_selectedStars == 0) {
      _showSnack('Please select a star rating');
      return;
    }

    if (!_review.canSubmit || _confirming) return;
    _confirming = true;
    final stars = _selectedStars,
        tags = List<String>.of(_selectedTags),
        comment = _commentController.text;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('Submit this review?'),
          content: Text(
              'You rated this completed repair $stars out of 5. You can edit your review before sending it.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('Edit review')),
            FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('Confirm review')),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      final success = await _review.submit(stars, tags, comment);
      if (mounted && !success && _review.error != null) {
        _showSnack(_review.error!);
      }
    } finally {
      _confirming = false;
    }
  }

  void _showSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: GoogleFonts.dmSans()),
        backgroundColor: AppColors.darkSurface,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _onStarTap(int index) {
    setState(() {
      _selectedStars = index + 1;
      _animatingStar = index;
    });
    _starAnimController.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    if (_review.submitted) {
      return Scaffold(
        appBar: AppBar(title: const Text('Review confirmation')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.check_circle_outline, size: 48),
              const SizedBox(height: 16),
              const Text('Review submitted'),
              const Text('Your rating was saved for this repair.'),
              const SizedBox(height: 16),
              FilledButton(
                  onPressed: () => context.go('/user-home'),
                  child: const Text('Done')),
            ]),
          ),
        ),
      );
    }
    final mechanicName = _review.booking?.bid.mechanicName ?? 'Mechanic';
    final booking = _review.booking;
    final completion = _review.verified && booking?.job['status'] == 'completed'
        ? booking
        : null;
    final initials = mechanicName
        .split(' ')
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w[0].toUpperCase())
        .join();

    return Scaffold(
      backgroundColor: AppColors.darkBg,
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(context),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 16),
                    if (_review.loading) const LinearProgressIndicator(),
                    if (_review.alreadyReviewed)
                      const Text('Review submitted',
                          style: TextStyle(color: AppColors.darkSuccess)),
                    if (_review.error != null)
                      Text(_review.error!,
                          style: const TextStyle(color: AppColors.darkError)),
                    if (!_review.verified && !_review.loading)
                      TextButton(
                          onPressed: _review.reload,
                          child: const Text('Retry verification')),
                    _MechanicCard(initials: initials, name: mechanicName),
                    if (completion != null) ...[
                      const SizedBox(height: 12),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Completed service',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium),
                                if (textValue(completion.job['description'])
                                    case final description?)
                                  Text(description),
                                if (completion.job['completedAt'] != null)
                                  Text(
                                      'Completed ${historyDate(completion.job['completedAt'])}'),
                                const Divider(),
                                Text(
                                    'Labour: ${money(completion.bid.labourCost)}'),
                                Text(
                                    'Parts: ${money(completion.bid.partsCost)}'),
                                Text(
                                    'Agreed total: ${money(completion.bid.totalCost)}'),
                                const Text('Payment status unverified'),
                              ]),
                        ),
                      ),
                    ],
                    _StarRow(
                      selectedStars: _selectedStars,
                      animatingStar: _animatingStar,
                      scaleAnim: _starScaleAnim,
                      onTap: _onStarTap,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _ratingLabel,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.dmSans(
                        fontSize: 14,
                        color: const Color(0xFF94A3B8),
                      ),
                    ),
                    const SizedBox(height: 24),
                    const _SectionLabel('WHAT WENT WELL?'),
                    const SizedBox(height: 12),
                    _TagWrap(
                      tags: _tags,
                      selectedTags: _selectedTags,
                      onToggle: (tag) {
                        setState(() {
                          if (_selectedTags.contains(tag)) {
                            _selectedTags.remove(tag);
                          } else if (_selectedTags.length < 3) {
                            _selectedTags.add(tag);
                          }
                        });
                      },
                    ),
                    const SizedBox(height: 24),
                    const _SectionLabel('ADDITIONAL COMMENTS (OPTIONAL)'),
                    const SizedBox(height: 8),
                    _CommentField(controller: _commentController),
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        '${_commentController.text.length}/300',
                        style: GoogleFonts.dmSans(
                          fontSize: 11,
                          color: const Color(0xFF94A3B8),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    OnRaastaButton(
                      label: _isLoading ? 'Submitting...' : 'Submit Review',
                      isLoading: _isLoading,
                      isDisabled: _selectedStars == 0 || !_review.canSubmit,
                      onPressed: _submitReview,
                    ),
                    const SizedBox(height: 12),
                    GestureDetector(
                      onTap: () => context.go('/user-home'),
                      child: Text(
                        'Skip for now',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.dmSans(
                          fontSize: 13,
                          color: const Color(0xFF94A3B8),
                          decoration: TextDecoration.underline,
                          decorationColor: const Color(0xFF94A3B8),
                        ),
                      ),
                    ),
                    const SizedBox(height: 32),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => context.pop(),
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.darkSurface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.darkBorder),
              ),
              child: const Icon(
                Icons.arrow_back,
                color: Colors.white,
                size: 20,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            'Rate Your Experience',
            style: GoogleFonts.syne(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Mechanic card ─────────────────────────────────────────────────────────────

class _MechanicCard extends StatelessWidget {
  final String initials;
  final String name;

  const _MechanicCard({required this.initials, required this.name});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      margin: const EdgeInsets.only(bottom: 24),
      decoration: BoxDecoration(
        color: AppColors.darkSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.darkBorder),
      ),
      child: Column(
        children: [
          CircleAvatar(
            radius: 36,
            backgroundColor: AppColors.darkPrimary,
            child: Text(
              initials,
              style: GoogleFonts.syne(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            name,
            style: GoogleFonts.syne(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'How was your experience?',
            style: GoogleFonts.dmSans(
              fontSize: 14,
              color: const Color(0xFF94A3B8),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Star row ──────────────────────────────────────────────────────────────────

class _StarRow extends StatelessWidget {
  final int selectedStars;
  final int animatingStar;
  final Animation<double> scaleAnim;
  final void Function(int) onTap;

  const _StarRow({
    required this.selectedStars,
    required this.animatingStar,
    required this.scaleAnim,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(5, (i) {
        final filled = i < selectedStars;
        final isAnimating = i == animatingStar;

        Widget star = GestureDetector(
          onTap: () => onTap(i),
          child: Icon(
            filled ? Icons.star_rounded : Icons.star_border_rounded,
            color: filled ? AppColors.darkAccent : const Color(0xFF1E3A5F),
            size: 48,
          ),
        );

        if (isAnimating) {
          star = AnimatedBuilder(
            animation: scaleAnim,
            builder: (_, child) =>
                Transform.scale(scale: scaleAnim.value, child: child),
            child: star,
          );
        }

        return star;
      }),
    );
  }
}

// ── Tag wrap ──────────────────────────────────────────────────────────────────

class _TagWrap extends StatelessWidget {
  final List<String> tags;
  final List<String> selectedTags;
  final void Function(String) onToggle;

  const _TagWrap({
    required this.tags,
    required this.selectedTags,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: tags.map((tag) {
        final selected = selectedTags.contains(tag);
        return GestureDetector(
          onTap: () => onToggle(tag),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? const Color(0x262563EB) : AppColors.darkSurface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: selected ? AppColors.darkPrimary : AppColors.darkBorder,
              ),
            ),
            child: Text(
              tag,
              style: GoogleFonts.dmSans(
                fontSize: 13,
                color:
                    selected ? AppColors.darkPrimary : const Color(0xFF94A3B8),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

// ── Comment field ─────────────────────────────────────────────────────────────

class _CommentField extends StatelessWidget {
  final TextEditingController controller;

  const _CommentField({required this.controller});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.darkSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.darkBorder),
      ),
      child: TextField(
        controller: controller,
        maxLines: 4,
        maxLength: 300,
        style: GoogleFonts.dmSans(fontSize: 14, color: Colors.white),
        decoration: InputDecoration(
          hintText: 'Share your experience...',
          hintStyle: GoogleFonts.dmSans(
            fontSize: 14,
            color: const Color(0xFF94A3B8),
          ),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.all(12),
          counterText: '',
        ),
      ),
    );
  }
}

// ── Section label ─────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  final String text;

  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: GoogleFonts.dmSans(
        fontSize: 11,
        color: const Color(0xFF94A3B8),
        letterSpacing: 0.8,
      ),
    );
  }
}
