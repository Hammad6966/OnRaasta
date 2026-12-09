import 'package:flutter/material.dart';
import '../../core/widgets/screen_section.dart';

import '../../models/bid_model.dart';
import '../../models/history_models.dart';
import '../../services/api_service.dart';
import '../../services/profile_service.dart';
import '../../services/socket_service.dart';

class JobDisputeScreen extends StatefulWidget {
  const JobDisputeScreen(
      {super.key, required this.jobId, this.api, this.socket});
  final String jobId;
  final ApiService? api;
  final PresenceSocket? socket;

  @override
  State<JobDisputeScreen> createState() => _JobDisputeScreenState();
}

class _JobDisputeScreenState extends State<JobDisputeScreen>
    with WidgetsBindingObserver {
  late final ApiService _api = widget.api ?? ApiService.instance;
  late final PresenceSocket _socket = widget.socket ?? SocketService();
  late final int _epoch;
  final _form = GlobalKey<FormState>();
  final _reason = TextEditingController();
  final _description = TextEditingController();
  Map<String, dynamic>? _dispute;
  bool _canRaise = false, _loading = true, _submitting = false;
  String? _error;
  int _read = 0;
  bool get _current => mounted && _epoch == _api.auth.epoch;

  @override
  void initState() {
    super.initState();
    _epoch = _api.auth.epoch;
    _api.auth.addListener(_sessionChanged);
    WidgetsBinding.instance.addObserver(this);
    _socket.on('notification:new', _notification);
    _socket.on('connect', _reconnected);
    _reload();
  }

  void _sessionChanged() {
    if (!mounted || _current) return;
    setState(() {
      _dispute = null;
      _canRaise = false;
      _loading = false;
      _submitting = false;
      _error = 'Sign in to view this job dispute.';
    });
    _reason.clear();
    _description.clear();
  }

  void _notification(dynamic raw) {
    final event = objectMap(raw);
    if (event['jobId'] == widget.jobId &&
        event['type'] is String &&
        (event['type'] as String).startsWith('dispute_')) {
      _reload();
    }
  }

  void _reconnected(dynamic _) => _reload();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reload();
  }

  @override
  void dispose() {
    _socket.off('notification:new', _notification);
    _socket.off('connect', _reconnected);
    WidgetsBinding.instance.removeObserver(this);
    _api.auth.removeListener(_sessionChanged);
    _reason.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _reload({bool clearError = true}) async {
    if (!_current || _submitting) return;
    final read = ++_read;
    if (clearError) {
      setState(() {
        _error = null;
        _loading = _dispute == null && !_canRaise;
      });
    }
    try {
      final response = await _api.dio.get('/disputes/job/${widget.jobId}');
      if (!_current || read != _read) return;
      final data = objectMap(objectMap(response.data)['data']);
      if (data['canRaise'] is! bool) throw const FormatException();
      setState(() {
        _dispute = data['dispute'] == null ? null : objectMap(data['dispute']);
        _canRaise = data['canRaise'] == true;
        if (_dispute != null) _error = null;
      });
    } catch (error) {
      if (_current && read == _read) {
        setState(() {
          _dispute = null;
          _canRaise = false;
          _error = profileError(error);
        });
      }
    } finally {
      if (_current && read == _read) setState(() => _loading = false);
    }
  }

  Future<void> _submit() async {
    if (!_current ||
        !_canRaise ||
        _submitting ||
        !_form.currentState!.validate()) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Submit this dispute?'),
        content: const Text(
            'Job completion pauses until an OnRaasta administrator makes a decision.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Go back')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Submit')),
        ],
      ),
    );
    if (confirmed != true || !_current || !_canRaise || _submitting) return;
    ++_read;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final response = await _api.dio.post('/disputes', data: {
        'jobId': widget.jobId,
        'reason': _reason.text.trim(),
        'description': _description.text.trim(),
      });
      if (!_current) return;
      setState(() {
        _dispute = objectMap(objectMap(response.data)['data']);
        _canRaise = false;
      });
    } catch (error) {
      if (_current) setState(() => _error = profileError(error));
    } finally {
      if (_current) {
        setState(() => _submitting = false);
        // The server may have committed even when the response was interrupted.
        await _reload(clearError: false);
      }
    }
  }

  String? _validate(String? value) {
    if (value == null || value.trim().length < 3) {
      return 'Enter at least 3 characters.';
    }
    if (RegExp('[<>]').hasMatch(value)) return 'Enter plain text.';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final dispute = _dispute;
    final status = switch (dispute?['status']) {
      'open' => 'Open',
      'under_review' => 'Under review',
      'resolved' => 'Resolved',
      _ => 'Status unavailable',
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Job dispute'), actions: [
        IconButton(
          onPressed: _loading || _submitting ? null : _reload,
          tooltip: 'Refresh dispute',
          icon: const Icon(Icons.refresh),
        ),
      ]),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (_loading)
              const LinearProgressIndicator(semanticsLabel: 'Loading dispute'),
            if (_error != null) ...[
              ScreenNotice(
                  icon: Icons.error_outline, message: _error!, error: true),
              if (_current && !_submitting)
                TextButton(
                    onPressed: _reload, child: const Text('Refresh and retry')),
            ],
            if (dispute != null) ...[
              SectionHeading(status,
                  description: 'Filed ${historyDate(dispute['createdAt'])}',
                  action: const IconTile(Icons.gavel_outlined)),
              const SizedBox(height: 12),
              Text(dispute['reason'] as String? ?? '',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(dispute['description'] as String? ?? ''),
              if (dispute['status'] == 'resolved') ...[
                const Divider(),
                Text(dispute['decision'] == 'mechanic'
                    ? 'Resolved in favour of the Mechanic. Job completed.'
                    : 'Resolved in favour of the Driver. Job cancelled.'),
                Text(dispute['explanation'] as String? ??
                    'Explanation unavailable.'),
                Text('Resolved ${historyDate(dispute['resolvedAt'])}'),
                const Text(
                    'OnRaasta does not record payment or refund execution.'),
              ],
            ] else if (_canRaise) ...[
              const Text(
                  'Describe the issue for OnRaasta’s administrator to review.'),
              const SizedBox(height: 16),
              Form(
                key: _form,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                          controller: _reason,
                          enabled: !_submitting,
                          maxLength: 120,
                          decoration: const InputDecoration(
                              labelText: 'Dispute reason'),
                          validator: _validate),
                      TextFormField(
                          controller: _description,
                          enabled: !_submitting,
                          maxLines: 5,
                          maxLength: 2000,
                          decoration: const InputDecoration(
                              labelText: 'Dispute description'),
                          validator: _validate),
                      FilledButton(
                          onPressed: _submitting ? null : _submit,
                          child: Text(
                              _submitting ? 'Submitting…' : 'Raise dispute')),
                    ]),
              ),
            ] else if (!_loading && _error == null)
              const ScreenNotice(
                  icon: Icons.gavel_outlined,
                  message: 'No dispute has been filed for this job.'),
          ],
        ),
      ),
    );
  }
}
