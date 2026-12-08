import '../../models/history_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../services/api_service.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_colors.dart';
import '../../models/bid_model.dart';
import '../../providers/opportunity_controller.dart';
import '../../services/assignment_service.dart';
import '../../services/socket_service.dart';
import '../../core/widgets/opportunity_banner.dart';
import '../../core/widgets/onraasta_input.dart';
import 'mechanic_home_screen.dart';

class SubmitBidScreen extends StatefulWidget {
  final Map<String, dynamic> job;

  const SubmitBidScreen({super.key, required this.job});

  @override
  State<SubmitBidScreen> createState() => _SubmitBidScreenState();
}

class _SubmitBidScreenState extends State<SubmitBidScreen> {
  final _formKey = GlobalKey<FormState>();
  final _labourController = TextEditingController();
  final _partsController = TextEditingController();
  final _etaController = TextEditingController();

  bool _isSubmitting = false;
  DateTime? _bookingEstimate;

  late final OpportunityController _opportunity;
  @override
  void initState() {
    super.initState();
    _opportunity = OpportunityController(
        jobId: objectId(widget.job['_id'] ?? widget.job['jobId']) ?? '',
        socket: SocketService(),
        load: AssignmentService.instance.isOpen);
    _opportunity.addListener(_changed);
    _opportunity.refresh();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  // Derived values
  int _labour = 0;
  int _parts = 0;
  int _total = 0;
  int _commission = 0;
  int _earnings = 0;

  @override
  void dispose() {
    _opportunity.removeListener(_changed);
    _opportunity.dispose();
    _labourController.dispose();
    _partsController.dispose();
    _etaController.dispose();
    super.dispose();
  }

  void _recalculate() {
    final l = int.tryParse(_labourController.text) ?? 0;
    final p = int.tryParse(_partsController.text) ?? 0;
    final valid = l >= 0 && l <= 100000000 && p >= 0 && p <= 100000000;
    final t = valid ? l + p : 0;
    setState(() {
      _labour = l;
      _parts = p;
      _total = t;
      _commission = commissionPaisa(t * 100);
      _earnings = t * 100 - _commission;
    });
  }

  Future<void> _submitBid() async {
    if (_isSubmitting ||
        !_opportunity.canBid ||
        !(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() => _isSubmitting = true);
    try {
      await _opportunity.refresh();
      if (!mounted || !_opportunity.canBid) return;
      final booking = _bookingEstimate;
      if (booking != null && !booking.isAfter(DateTime.now())) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Choose a future estimated booking time.')));
        return;
      }
      final jobId = _opportunity.jobId;
      final response = await ApiService.instance.dio.post('/bids', data: {
        'jobId': jobId,
        'labourCost': _labour,
        'partsCost': _parts,
        'totalCost': _total,
        'eta': int.parse(_etaController.text),
        if (booking != null)
          'estimatedBookingAt': booking.toUtc().toIso8601String(),
      });
      final envelope = objectMap(response.data);
      final bid = BidModel.fromJson(envelope['bid']);
      if (envelope['success'] != true ||
          bid.jobId != jobId ||
          bid.status != 'pending' ||
          !bid.hasValidPrice) {
        throw const FormatException();
      }

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bid submitted successfully!'),
          backgroundColor: AppColors.darkSuccess,
          duration: Duration(seconds: 3),
        ),
      );

      context.go('/mechanic-home');
    } on DioException catch (e) {
      if (!mounted) return;
      final status = e.response?.statusCode;
      if (status == 401) {
        context.go('/login');
        return;
      }
      if ([403, 404, 409].contains(status)) _opportunity.close();
      final msg = switch (status) {
        403 =>
          'Bidding is not permitted. Check your approval and reload requests.',
        404 => 'This job is no longer available.',
        409 => 'This job cannot accept another bid. Reload your requests.',
        _ => 'Failed to submit bid. Check your connection and retry.'
      };
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: AppColors.darkError,
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Bid confirmation could not be read. Reload requests before trying again.'),
            backgroundColor: AppColors.darkError));
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _selectBookingEstimate() async {
    final now = DateTime.now();
    final current = _bookingEstimate;
    final base = current != null && current.isAfter(now) ? current : now;
    final date = await showDatePicker(
        context: context,
        initialDate: base,
        firstDate: now,
        lastDate: DateTime(9999, 12, 31));
    if (!mounted || date == null) return;
    final time = await showTimePicker(
        context: context, initialTime: TimeOfDay.fromDateTime(base));
    if (!mounted || time == null) return;
    final estimate =
        DateTime(date.year, date.month, date.day, time.hour, time.minute);
    if (!estimate.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Choose a future estimated booking time.')));
      return;
    }
    setState(() => _bookingEstimate = estimate);
  }

  @override
  Widget build(BuildContext context) {
    final request = JobRequest.fromJson(widget.job);

    return Scaffold(
      backgroundColor: AppColors.darkBg,
      body: SafeArea(
        child: Column(
          children: [
            OpportunityBanner(controller: _opportunity),
            // ── Top bar ──────────────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => context.pop(),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: AppColors.darkSurface,
                        border: Border.all(color: AppColors.darkBorder),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.arrow_back_rounded,
                          color: Colors.white, size: 20),
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Submit Bid',
                          style: TextStyle(
                            color: Colors.white,
                            fontFamily: 'Syne',
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // ── Job summary chip ─────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.darkSurface,
                  border: Border.all(color: AppColors.darkBorder),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.work_outline_rounded,
                        color: AppColors.darkPrimary, size: 16),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        request.description,
                        style: const TextStyle(
                          color: Colors.white,
                          fontFamily: 'DM Sans',
                          fontSize: 13,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      request.distanceLabel,
                      style: const TextStyle(
                        color: AppColors.darkTextSecondary,
                        fontFamily: 'DM Sans',
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── Form ─────────────────────────────────────────────────────────
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Labour cost
                      OnRaastaInput(
                        controller: _labourController,
                        label: 'Labour Cost (PKR)',
                        hint: 'Minimum 500',
                        keyboardType: TextInputType.number,
                        prefixIcon: const Icon(Icons.build_rounded,
                            color: AppColors.darkTextSecondary, size: 18),
                        onChanged: (_) => _recalculate(),
                        validator: (v) {
                          final n = int.tryParse(v ?? '');
                          if (n == null || n < 500) {
                            return 'Minimum labour cost is PKR 500';
                          }
                          if (n > 100000000) {
                            return 'Labour cost exceeds the supported limit';
                          }
                          return null;
                        },
                      ),

                      const SizedBox(height: 16),

                      // Parts cost
                      OnRaastaInput(
                        controller: _partsController,
                        label: 'Parts Cost (PKR)',
                        hint: '0 if no parts needed',
                        keyboardType: TextInputType.number,
                        prefixIcon: const Icon(Icons.settings_rounded,
                            color: AppColors.darkTextSecondary, size: 18),
                        onChanged: (_) => _recalculate(),
                        validator: (v) {
                          final n = int.tryParse(v ?? '');
                          if (v != null &&
                              v.isNotEmpty &&
                              (n == null || n < 0 || n > 100000000)) {
                            return 'Enter a valid amount';
                          }
                          return null;
                        },
                      ),

                      const SizedBox(height: 16),

                      // ETA
                      OnRaastaInput(
                        controller: _etaController,
                        label: 'ETA (minutes)',
                        hint: 'Estimated arrival time',
                        keyboardType: TextInputType.number,
                        prefixIcon: const Icon(Icons.timer_rounded,
                            color: AppColors.darkTextSecondary, size: 18),
                        onChanged: (_) => setState(() {}),
                        validator: (v) {
                          final n = int.tryParse(v ?? '');
                          if (n == null || n < 1 || n > 1440) {
                            return 'Enter an ETA from 1 to 1,440 minutes';
                          }
                          return null;
                        },
                      ),
                      Slider(
                        value: (int.tryParse(_etaController.text) ?? 1)
                            .clamp(1, 1440)
                            .toDouble(),
                        min: 1,
                        max: 1440,
                        divisions: 1439,
                        semanticFormatterCallback: (value) =>
                            '${value.round()} minutes',
                        onChanged: _isSubmitting
                            ? null
                            : (value) => setState(
                                () => _etaController.text = '${value.round()}'),
                      ),
                      TextButton.icon(
                        onPressed:
                            _isSubmitting ? null : _selectBookingEstimate,
                        icon: const Icon(Icons.event_outlined),
                        label: Text(_bookingEstimate == null
                            ? 'Select estimated booking time (ETB)'
                            : 'Estimated booking time: ${localBookingTime(_bookingEstimate!)}'),
                      ),
                      if (_bookingEstimate != null)
                        TextButton(
                            onPressed: _isSubmitting
                                ? null
                                : () => setState(() => _bookingEstimate = null),
                            child: const Text('Clear booking estimate')),

                      const SizedBox(height: 24),

                      // ── Cost breakdown card ──────────────────────────────────
                      if (_total > 0) ...[
                        _CostBreakdown(
                          labour: _labour,
                          parts: _parts,
                          total: _total,
                          commission: _commission,
                          earnings: _earnings,
                        ),
                        const SizedBox(height: 24),
                      ],
                    ],
                  ),
                ),
              ),
            ),

            // ── Submit button ─────────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              decoration: const BoxDecoration(
                color: AppColors.darkSurface,
                border: Border(top: BorderSide(color: AppColors.darkBorder)),
              ),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed:
                      _isSubmitting || !_opportunity.canBid ? null : _submitBid,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.darkPrimary,
                    disabledBackgroundColor:
                        AppColors.darkPrimary.withOpacity(0.5),
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                    elevation: 0,
                  ),
                  child: _isSubmitting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.gavel_rounded,
                                color: Colors.white, size: 20),
                            SizedBox(width: 10),
                            Text(
                              'Submit Bid',
                              style: TextStyle(
                                color: Colors.white,
                                fontFamily: 'DM Sans',
                                fontWeight: FontWeight.w700,
                                fontSize: 16,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Cost breakdown widget ─────────────────────────────────────────────────────

class _CostBreakdown extends StatelessWidget {
  final int labour;
  final int parts;
  final int total;
  final int commission;
  final int earnings;

  const _CostBreakdown({
    required this.labour,
    required this.parts,
    required this.total,
    required this.commission,
    required this.earnings,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.darkSurface,
        border: Border.all(color: AppColors.darkBorder),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.receipt_long_rounded,
                  color: AppColors.darkPrimary, size: 16),
              SizedBox(width: 8),
              Text(
                'Cost Breakdown',
                style: TextStyle(
                  color: AppColors.darkTextSecondary,
                  fontFamily: 'DM Sans',
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4,
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),

          _BreakdownRow(label: 'Labour', value: labour, color: Colors.white),
          const SizedBox(height: 8),
          _BreakdownRow(label: 'Parts', value: parts, color: Colors.white),

          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(color: AppColors.darkBorder, height: 1),
          ),

          _BreakdownRow(
              label: 'Total', value: total, color: Colors.white, bold: true),
          const SizedBox(height: 8),
          _BreakdownRow(
            label: 'Platform Fee (15%)',
            value: commission,
            minorUnits: true,
            color: AppColors.darkError,
          ),

          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(color: AppColors.darkBorder, height: 1),
          ),

          // Earnings highlight
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.darkSuccess.withOpacity(0.1),
              border: Border.all(color: AppColors.darkSuccess.withOpacity(0.3)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Estimated Net',
                  style: TextStyle(
                    color: AppColors.darkSuccess,
                    fontFamily: 'DM Sans',
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  pkr(earnings),
                  style: const TextStyle(
                    color: AppColors.darkSuccess,
                    fontFamily: 'Syne',
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BreakdownRow extends StatelessWidget {
  final String label;
  final int value;
  final bool minorUnits;
  final Color color;
  final bool bold;

  const _BreakdownRow({
    required this.label,
    required this.value,
    required this.color,
    this.bold = false,
    this.minorUnits = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            color: bold ? Colors.white : AppColors.darkTextSecondary,
            fontFamily: 'DM Sans',
            fontSize: bold ? 14 : 13,
            fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
        Text(
          pkr(minorUnits ? value : value * 100),
          style: TextStyle(
            color: color,
            fontFamily: 'DM Sans',
            fontSize: bold ? 14 : 13,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
