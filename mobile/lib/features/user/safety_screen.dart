import 'package:flutter/material.dart';
import '../../core/widgets/screen_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../providers/safety_controller.dart';
import '../../providers/auth_provider.dart';
import '../../services/safety_service.dart';

class SafetyScreen extends ConsumerStatefulWidget {
  const SafetyScreen({super.key, this.jobId});
  final String? jobId;

  @override
  ConsumerState<SafetyScreen> createState() => _SafetyScreenState();
}

class _SafetyScreenState extends ConsumerState<SafetyScreen> {
  int _minutes = 15;
  bool _preparing = false;
  SafetyController get _safety => ref.read(safetyProvider);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _safety.refresh();
    });
  }

  Future<bool> _confirm(String title, String text, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(action)),
          ],
        ),
      ) ??
      false;

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _record() async {
    if (await _confirm(
            'Record an SOS alert?',
            'OnRaasta will record your alert and your current location if GPS is available. '
                'For urgent help, call an emergency service directly.',
            'Record SOS') &&
        mounted) {
      await _safety.record(jobId: widget.jobId);
    }
  }

  Future<void> _startShare() async {
    if (await _confirm(
            'Share your live location?',
            'Anyone with the link can see your latest GPS point for up to $_minutes minutes. '
                'Share it only with people you trust. OnRaasta updates it while the app is in the '
                'foreground. Creating a new link ends the previous one.',
            'Create link') &&
        mounted) {
      await _safety.startShare(_minutes);
    }
  }

  Future<void> _call(String number) async {
    try {
      if (await launchUrl(Uri(scheme: 'tel', path: number),
          mode: LaunchMode.externalApplication)) {
        return;
      }
    } catch (_) {/* The device might not provide a dialer. */}
    _message(
        'Could not open the dialer. Dial $number from another phone if needed.');
  }

  Future<void> _prepare({String? smsNumber, bool shareLink = false}) async {
    if (_preparing) return;
    final auth = ref.read(authProvider);
    final epoch = auth.epoch;
    setState(() => _preparing = true);
    try {
      final point = shareLink ? null : await _safety.locate();
      if (!mounted || auth.epoch != epoch) return;
      if (smsNumber != null) {
        final opened = await launchUrl(emergencySmsUri(smsNumber, point),
            mode: LaunchMode.externalApplication);
        if (!opened) _message('No SMS composer is available.');
        return;
      }
      final link = shareLink ? _safety.link : null;
      if (shareLink && link == null) {
        _message('This link is unavailable. Create a new link to share.');
        return;
      }
      final box = context.findRenderObject();
      final result = await SharePlus.instance.share(ShareParams(
        text: shareLink
            ? 'I am sharing my temporary OnRaasta location: $link'
            : emergencyMessage(point),
        sharePositionOrigin: box is RenderBox && box.hasSize
            ? box.localToGlobal(Offset.zero) & box.size
            : null,
      ));
      if (result.status == ShareResultStatus.unavailable) {
        _message(
            'Could not confirm that the share sheet opened on this device.');
      }
    } catch (_) {
      _message('Could not open the selected communication app.');
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<void> _history() async {
    final auth = ref.read(authProvider);
    final epoch = auth.epoch;
    final history = _safety.service.history();
    await showModalBottomSheet<void>(
        context: context,
        builder: (sheet) => SafeArea(
                child: FutureBuilder<List<SosAlert>>(
              future: history,
              builder: (_, snapshot) {
                if (auth.epoch != epoch) return const SizedBox.shrink();
                if (snapshot.hasError) {
                  return const Padding(
                      padding: EdgeInsets.all(24),
                      child:
                          Text('Could not load SOS history. Close and retry.'));
                }
                if (!snapshot.hasData) {
                  return const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator()));
                }
                final rows = snapshot.data!;
                return ListView(shrinkWrap: true, children: [
                  const ListTile(title: Text('Recent SOS alerts')),
                  if (rows.isEmpty)
                    const ListTile(title: Text('No SOS alerts recorded.')),
                  for (final row in rows)
                    ListTile(
                      title: Text('SOS · ${row.status}'),
                      subtitle: Text(DateFormat.yMMMd()
                          .add_jm()
                          .format(row.createdAt.toLocal())),
                    ),
                ]);
              },
            )));
  }

  @override
  Widget build(BuildContext context) {
    final safety = ref.watch(safetyProvider);
    final alert = safety.alert;
    final share = safety.share;
    return Scaffold(
      appBar: AppBar(title: const Text('Safety'), actions: [
        IconButton(
            tooltip: 'Refresh safety status',
            onPressed: safety.loading ? null : safety.refresh,
            icon: const Icon(Icons.refresh)),
      ]),
      body: RefreshIndicator(
        onRefresh: safety.refresh,
        child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                  'OnRaasta is not a monitored public emergency dispatch service. '
                  'If you need urgent help, use the call options below.'),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton.icon(
                    onPressed: () => _call('1122'),
                    icon: const Icon(Icons.local_hospital_outlined),
                    label: const Text('Punjab Rescue 1122')),
                OutlinedButton.icon(
                    onPressed: () => _call('15'),
                    icon: const Icon(Icons.local_police_outlined),
                    label: const Text('Punjab Police 15')),
              ]),
              const SizedBox(height: 16),
              if (safety.loading ||
                  safety.recording ||
                  safety.changingShare ||
                  _preparing)
                const LinearProgressIndicator(),
              _section('OnRaasta SOS', [
                if (safety.alertMessage != null) Text(safety.alertMessage!),
                if (alert?.active == true) ...[
                  Text(
                      'Active since ${DateFormat.jm().format(alert!.createdAt.toLocal())}'),
                  Text(alert.coordinates == null
                      ? 'Location unavailable.'
                      : 'GPS location included.'),
                  OutlinedButton(
                      onPressed: safety.recording ? null : safety.cancelAlert,
                      child: const Text('Cancel active SOS')),
                ] else
                  FilledButton.icon(
                      onPressed: safety.recording ? null : _record,
                      icon: const Icon(Icons.sos),
                      label: const Text('Record SOS alert')),
                TextButton(
                    onPressed: _history,
                    child: const Text('Recent SOS history')),
              ]),
              _section('Share live location', [
                const Text(
                    'Updates only while OnRaasta is in the foreground. Anyone with the link can see the latest available point.'),
                if (safety.shareMessage != null) Text(safety.shareMessage!),
                if (share != null) ...[
                  Text(
                      'Link active until ${DateFormat.jm().format(share.expiresAt.toLocal())}'),
                  Text(share.lastUpdateAt == null
                      ? 'Location unavailable.'
                      : 'Last update ${DateFormat.jms().format(share.lastUpdateAt!.toLocal())}'),
                  if (!safety.sharingUpdates)
                    TextButton(
                        onPressed:
                            safety.changingShare ? null : safety.resumeSharing,
                        child: const Text('Resume foreground updates')),
                  Wrap(spacing: 8, children: [
                    if (safety.link != null)
                      FilledButton(
                          onPressed: _preparing || safety.changingShare
                              ? null
                              : () => _prepare(shareLink: true),
                          child: const Text('Share link')),
                    OutlinedButton(
                        onPressed:
                            safety.changingShare ? null : safety.revokeShare,
                        child: const Text('Revoke link')),
                  ]),
                ],
                Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      DropdownButton<int>(
                        value: _minutes,
                        onChanged: safety.changingShare
                            ? null
                            : (value) => setState(() => _minutes = value ?? 15),
                        items: [5, 15, 30]
                            .map((value) => DropdownMenuItem(
                                value: value, child: Text('$value minutes')))
                            .toList(),
                      ),
                      TextButton(
                          onPressed: safety.changingShare ? null : _startShare,
                          child: Text(share == null
                              ? 'Create sharing link'
                              : 'Replace link')),
                    ]),
              ]),
              _section('Emergency contacts', [
                if (safety.contactsError != null) Text(safety.contactsError!),
                if (safety.contacts.isEmpty && !safety.loading)
                  const Text('No emergency contacts available.'),
                for (final contact in safety.contacts)
                  if (emergencyContactNumber(contact['phone']?.toString() ?? '')
                      case final number?)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                          contact['name']?.toString() ?? 'Emergency contact'),
                      subtitle:
                          Text(contact['relationship']?.toString() ?? number),
                      trailing: Wrap(children: [
                        IconButton(
                            onPressed: () => _call(number),
                            tooltip: 'Call emergency contact',
                            icon: const Icon(Icons.call_outlined)),
                        IconButton(
                            onPressed: _preparing
                                ? null
                                : () => _prepare(smsNumber: number),
                            tooltip: 'Open SMS composer',
                            icon: const Icon(Icons.sms_outlined)),
                      ]),
                    ),
                TextButton(
                    onPressed: () async {
                      await context.push('/user-profile');
                      if (mounted) _safety.refresh();
                    },
                    child: const Text('Manage contacts')),
                OutlinedButton.icon(
                    onPressed:
                        _preparing ? null : () => _prepare(smsNumber: ''),
                    icon: const Icon(Icons.sms_outlined),
                    label: const Text('Compose SMS')),
                OutlinedButton.icon(
                    onPressed: _preparing ? null : () => _prepare(),
                    icon: const Icon(Icons.share_outlined),
                    label: const Text('Share emergency message')),
                const Text('You choose the app and confirm sending there.'),
              ]),
            ]),
      ),
    );
  }

  Widget _section(String title, List<Widget> children) => Card(
        margin: const EdgeInsets.only(top: 12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SectionHeading(title),
            const SizedBox(height: 8),
            ...children,
          ]),
        ),
      );
}

class SafetyShareIndicator extends StatelessWidget {
  const SafetyShareIndicator({super.key});
  @override
  Widget build(BuildContext context) {
    if (context.getInheritedWidgetOfExactType<UncontrolledProviderScope>() ==
        null) {
      return const SizedBox.shrink();
    }
    return Consumer(builder: (context, ref, _) {
      final active =
          ref.watch(safetyProvider.select((state) => state.share != null));
      return active
          ? ActionChip(
              avatar: const Icon(Icons.location_on_outlined, size: 16),
              label: const Text('Location link active'),
              onPressed: () => context.push('/safety'))
          : const SizedBox.shrink();
    });
  }
}
