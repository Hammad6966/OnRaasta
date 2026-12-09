import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../core/widgets/screen_section.dart';

import '../../models/bid_model.dart';
import '../../services/api_service.dart';
import '../../services/job_files_service.dart';
import '../../services/profile_service.dart';

class JobFilesScreen extends StatefulWidget {
  const JobFilesScreen({super.key, required this.jobId, this.api});
  final String jobId;
  final ApiService? api;

  @override
  State<JobFilesScreen> createState() => _JobFilesScreenState();
}

class _JobFilesScreenState extends State<JobFilesScreen> {
  late final _api = widget.api ?? ApiService.instance;
  late final _files = JobFilesService(dio: _api.dio);
  late final int _epoch;
  List<JobPhoto>? _photos;
  Map<String, dynamic>? _job;
  bool _busy = false;
  String? _error;
  bool get _current => mounted && _epoch == _api.auth.epoch;

  @override
  void initState() {
    super.initState();
    _epoch = _api.auth.epoch;
    _api.auth.addListener(_sessionChanged);
    _load();
  }

  void _sessionChanged() {
    if (!mounted || _current) return;
    setState(() {
      _photos = null;
      _job = null;
      _busy = false;
      _error = 'Sign in to view these job files.';
    });
  }

  @override
  void dispose() {
    _api.auth.removeListener(_sessionChanged);
    super.dispose();
  }

  Future<void> _run(Future<void> Function() work) async {
    if (!_current || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } catch (error) {
      if (_current) setState(() => _error = profileError(error));
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Future<void> _load() => _run(() async {
        setState(() {
          _photos = null;
          _job = null;
        });
        final response = await _api.dio.get('/jobs/${widget.jobId}');
        final job = objectMap(objectMap(response.data)['data']);
        if (objectId(job['_id']) != widget.jobId) throw const FormatException();
        if (!_current) return;
        setState(() => _job = job);
        final rows = await _files.photos(widget.jobId);
        if (_current) setState(() => _photos = rows);
      });

  Future<void> _preview(JobPhoto photo) => _run(() async {
        final Uint8List bytes = await _files.photo(widget.jobId, photo.id);
        if (!mounted || !_current) return;
        setState(() => _busy = false);
        await showDialog<void>(
            context: context,
            builder: (dialog) => ListenableBuilder(
                  listenable: _api.auth,
                  builder: (_, __) => AlertDialog(
                    title: Text('Photo ${photo.slot + 1}'),
                    content: _current
                        ? InteractiveViewer(
                            child: Image.memory(bytes,
                                fit: BoxFit.contain,
                                semanticLabel: 'Breakdown photo'))
                        : const Text('Sign in to view this photo.'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(dialog),
                          child: const Text('Close'))
                    ],
                  ),
                ));
      });

  Future<void> _delete(JobPhoto photo) async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
              title: const Text('Remove this job photo?'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: const Text('Keep photo')),
                FilledButton(
                    onPressed: () => Navigator.pop(dialog, true),
                    child: const Text('Remove photo')),
              ],
            ));
    if (confirmed != true || !_current) return;
    await _run(() async {
      await _files.remove(widget.jobId, photo.id);
      if (_current) {
        setState(() =>
            _photos = _photos?.where((row) => row.id != photo.id).toList());
      }
    });
  }

  Future<void> _receipt() => _run(() async {
        final bytes = await _files.receipt(widget.jobId);
        if (!mounted || !_current) return;
        final box = context.findRenderObject();
        await _files.shareReceipt(widget.jobId, bytes,
            shareOrigin: box is RenderBox && box.hasSize
                ? box.localToGlobal(Offset.zero) & box.size
                : null);
      });

  @override
  Widget build(BuildContext context) {
    final status = _job?['status'];
    final edits = _api.auth.role == 'user' &&
        ['pending', 'bidding', 'accepted', 'en_route', 'arrived', 'in_progress']
            .contains(status);
    return Scaffold(
      appBar: AppBar(title: const Text('Job photos and receipt'), actions: [
        IconButton(
            onPressed: _busy || !_current ? null : _load,
            tooltip: 'Refresh job files',
            icon: const Icon(Icons.refresh)),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_busy)
          const LinearProgressIndicator(semanticsLabel: 'Loading job files'),
        if (_error != null)
          ScreenNotice(
              icon: Icons.error_outline, message: _error!, error: true),
        if (_job != null) ...[
          if (status == 'completed') ...[
            FilledButton.icon(
                onPressed: _busy ? null : _receipt,
                icon: const Icon(Icons.file_download_outlined),
                label: const Text('Download or share receipt')),
            const SizedBox(height: 6),
            const ScreenNotice(
                icon: Icons.receipt_long_outlined,
                message: 'Service receipt only. Payment status is unverified.'),
            const SizedBox(height: 16),
          ],
          const SectionHeading('Breakdown photos'),
          if (_photos?.isEmpty == true)
            const ScreenNotice(
                icon: Icons.photo_outlined,
                message: 'No current photos for this job.'),
          for (final photo in _photos ?? const <JobPhoto>[])
            Card(
                child: ListTile(
              onTap: _busy ? null : () => _preview(photo),
              leading: const Icon(Icons.photo_outlined),
              title: Text('View photo ${photo.slot + 1}'),
              trailing: edits
                  ? IconButton(
                      onPressed: _busy ? null : () => _delete(photo),
                      tooltip: 'Remove photo ${photo.slot + 1}',
                      icon: const Icon(Icons.delete_outline),
                    )
                  : null,
            )),
        ],
      ]),
    );
  }
}
