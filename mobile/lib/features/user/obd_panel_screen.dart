import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/onraasta_theme.dart';
import '../../core/widgets/onraasta_card.dart';
import '../../core/widgets/screen_section.dart';
import '../../providers/obd_controller.dart';
import '../../services/obd_ble.dart';
import '../../services/obd_protocol.dart';

final _dtcCatalog =
    FutureProvider.autoDispose<Map<String, String>>((ref) async {
  final raw = await rootBundle.loadString('assets/dtc_codes.json');
  return Map<String, String>.from(jsonDecode(raw) as Map);
});

class ObdPanelScreen extends ConsumerStatefulWidget {
  const ObdPanelScreen({super.key});

  @override
  ConsumerState<ObdPanelScreen> createState() => _ObdPanelScreenState();
}

class _ObdPanelScreenState extends ConsumerState<ObdPanelScreen>
    with WidgetsBindingObserver {
  ObdGattProfile _profile = ObdGattProfile.ffe;
  ObdThresholds _thresholds = const ObdThresholds();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(ref.read(obdControllerProvider).disconnect(clearDevices: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _editSettings(bool editProfile) async {
    final settings =
        await showDialog<({ObdGattProfile profile, ObdThresholds thresholds})>(
      context: context,
      builder: (_) => _ObdSettingsDialog(
          profile: _profile, thresholds: _thresholds, editProfile: editProfile),
    );
    if (!mounted || settings == null) return;
    setState(() {
      _profile = settings.profile;
      _thresholds = settings.thresholds;
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(obdControllerProvider);
    final colors = Theme.of(context).colorScheme;
    final status = controller.status;
    final available = {ObdStatus.idle, ObdStatus.error}.contains(status);
    final active = status == ObdStatus.connected;
    final working = {
      ObdStatus.scanning,
      ObdStatus.connecting,
      ObdStatus.disconnecting
    }.contains(status);
    final updated = controller.lastUpdated?.toLocal();
    final catalog =
        controller.codes?.isNotEmpty == true ? ref.watch(_dtcCatalog) : null;

    return Scaffold(
      appBar: AppBar(title: const Text('OBD-II diagnostics')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(UiMetrics.gutter),
          children: [
            if (controller.simulated)
              const Card(
                  child: ListTile(
                leading: Icon(Icons.science_outlined),
                title: Text('SIMULATED — no vehicle connected'),
              )),
            OnRaastaCard(
                color: colors.primaryContainer,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SectionHeading(
                          switch (status) {
                            ObdStatus.idle => 'Disconnected',
                            ObdStatus.scanning => 'Scanning for BLE devices…',
                            ObdStatus.connecting =>
                              'Connecting to ${controller.selected?.name}…',
                            ObdStatus.connected =>
                              '${controller.simulated ? 'Simulated adapter' : 'Adapter connected'}: ${controller.selected?.name}',
                            ObdStatus.disconnecting => 'Disconnecting…',
                            ObdStatus.error => 'Adapter unavailable',
                          },
                          description:
                              'ELM327-compatible BLE adapters only. Readings stay on this device.',
                          action: IconTile(active
                              ? Icons.bluetooth_connected
                              : Icons.bluetooth)),
                      const SizedBox(height: 12),
                      if (working)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: LinearProgressIndicator(
                              semanticsLabel: 'Adapter operation in progress'),
                        ),
                      if (controller.notice case final notice?)
                        Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              notice,
                              style: TextStyle(
                                  color: status == ObdStatus.error
                                      ? colors.error
                                      : null),
                            )),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (available)
                            FilledButton.icon(
                              onPressed: controller.scan,
                              icon: const Icon(Icons.bluetooth_searching),
                              label: const Text('Scan for adapters'),
                            ),
                          if (!available && status != ObdStatus.disconnecting)
                            OutlinedButton(
                              onPressed: () => controller.disconnect(
                                  clearDevices: status == ObdStatus.scanning),
                              child: Text(status == ObdStatus.scanning
                                  ? 'Stop scan'
                                  : 'Disconnect'),
                            ),
                          TextButton.icon(
                            onPressed: status == ObdStatus.connecting ||
                                    status == ObdStatus.disconnecting
                                ? null
                                : () => _editSettings(!active),
                            icon: const Icon(Icons.settings_outlined),
                            label: Text(active
                                ? 'Alert settings'
                                : 'Adapter and alerts'),
                          ),
                        ],
                      ),
                    ])),
            if (available || status == ObdStatus.scanning)
              for (final device in controller.devices)
                Card(
                    child: ListTile(
                  leading: const Icon(Icons.bluetooth),
                  title: Text(device.name),
                  subtitle: Text(device.id),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => controller.connect(device, _profile),
                )),
            const SizedBox(height: UiMetrics.section),
            SectionHeading(
              controller.simulated ? 'Simulated readings' : 'Vehicle readings',
              description: updated == null
                  ? 'Last update unavailable'
                  : 'Last updated ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(updated), alwaysUse24HourFormat: true)}:${updated.second.toString().padLeft(2, '0')}',
            ),
            const SizedBox(height: 10),
            LayoutBuilder(builder: (context, constraints) {
              final twoColumns = constraints.maxWidth >= 320 &&
                  MediaQuery.textScalerOf(context).scale(14) <= 21;
              final width = twoColumns
                  ? (constraints.maxWidth - 12) / 2
                  : constraints.maxWidth;
              return Wrap(spacing: 12, runSpacing: 12, children: [
                for (final signal in ObdSignal.values)
                  SizedBox(
                      width: width,
                      child: OnRaastaCard(
                        padding: const EdgeInsets.all(18),
                        color: signal == ObdSignal.coolant ||
                                signal == ObdSignal.voltage
                            ? colors.secondaryContainer
                            : colors.surface,
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              IconTile(switch (signal) {
                                ObdSignal.rpm => Icons.monitor_heart_outlined,
                                ObdSignal.speed => Icons.speed_outlined,
                                ObdSignal.coolant => Icons.thermostat_outlined,
                                ObdSignal.voltage =>
                                  Icons.battery_charging_full,
                              }),
                              const SizedBox(height: 9),
                              Text(signal.label,
                                  style: Theme.of(context).textTheme.bodySmall),
                              const SizedBox(height: 4),
                              Text(_reading(controller, signal),
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                            ]),
                      )),
              ]);
            }),
            for (final alert in _thresholds.alerts(controller.readings))
              Card(
                  child: ListTile(
                leading: Icon(Icons.warning_amber, color: colors.error),
                title: Text(alert),
              )),
            const SizedBox(height: 16),
            const SectionHeading('Stored trouble codes'),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed:
                    controller.canReadCodes ? controller.readCodes : null,
                child: Text(controller.readingCodes
                    ? 'Reading codes…'
                    : 'Read stored codes'),
              ),
            ),
            if (controller.readingCodes)
              const LinearProgressIndicator(
                  semanticsLabel: 'Reading stored trouble codes')
            else if (controller.codes case final codes?)
              if (codes.isEmpty)
                const Text('The vehicle reported no stored OBD-II codes.')
              else
                for (final code in codes)
                  Card(
                      child: ListTile(
                          title: Text(code),
                          subtitle: Text(
                            catalog?.asData?.value[code] ??
                                (catalog?.isLoading == true
                                    ? 'Looking up code…'
                                    : 'No local description. Consult vehicle-specific diagnostics.'),
                          )))
            else
              Text(controller.codeAttempted
                  ? 'Stored codes unavailable. Check ignition and adapter compatibility, then retry.'
                  : 'Read codes after connecting to the adapter.'),
            const SizedBox(height: 12),
            const Text(
                'Alert settings are indicative and depend on the vehicle and operating conditions. Ask a mechanic to assess readings and codes. The absence of alerts does not establish that the vehicle is safe to drive.'),
          ],
        ),
      ),
    );
  }

  String _reading(ObdController controller, ObdSignal signal) {
    final value = controller.readings[signal];
    if (value == null) {
      return controller.unsupported.contains(signal)
          ? (signal == ObdSignal.voltage
              ? 'Module PID unsupported · adapter voltage unavailable'
              : 'Unsupported by vehicle')
          : 'Unavailable';
    }
    final digits = signal == ObdSignal.voltage ? 2 : (value % 1 == 0 ? 0 : 2);
    final source = signal != ObdSignal.voltage
        ? ''
        : controller.adapterVoltage
            ? ' · Adapter supply'
            : ' · Control module';
    return '${value.toStringAsFixed(digits)} ${signal.unit}$source';
  }
}

class _ObdSettingsDialog extends StatefulWidget {
  const _ObdSettingsDialog({
    required this.profile,
    required this.thresholds,
    required this.editProfile,
  });
  final ObdGattProfile profile;
  final ObdThresholds thresholds;
  final bool editProfile;

  @override
  State<_ObdSettingsDialog> createState() => _ObdSettingsDialogState();
}

class _ObdSettingsDialogState extends State<_ObdSettingsDialog> {
  final _form = GlobalKey<FormState>();
  late final _service = TextEditingController(text: widget.profile.service);
  late final _write = TextEditingController(text: widget.profile.write);
  late final _notify = TextEditingController(text: widget.profile.notify);
  late final _coolant =
      TextEditingController(text: widget.thresholds.highCoolant.toString());
  late final _voltage =
      TextEditingController(text: widget.thresholds.lowVoltage.toString());

  void _preset(ObdGattProfile profile) {
    _service.text = profile.service;
    _write.text = profile.write;
    _notify.text = profile.notify;
  }

  @override
  void dispose() {
    for (final field in [_service, _write, _notify, _coolant, _voltage]) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title:
            Text(widget.editProfile ? 'Adapter and alerts' : 'Alert settings'),
        content: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (widget.editProfile) ...[
                const Text(
                    'Use the UUIDs supplied by your adapter manufacturer.'),
                Wrap(children: [
                  TextButton(
                      onPressed: () => _preset(ObdGattProfile.ffe),
                      child: const Text('FFE UART')),
                  TextButton(
                      onPressed: () => _preset(ObdGattProfile.nordic),
                      child: const Text('Nordic UART')),
                ]),
                _uuidField('Service UUID', _service),
                _uuidField('Write UUID', _write),
                _uuidField('Notify UUID', _notify),
              ],
              _thresholdField('High coolant (°C)', _coolant, 50, 150),
              _thresholdField('Low voltage (V)', _voltage, 5, 32),
            ]),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () {
                if (!_form.currentState!.validate()) return;
                Navigator.pop(context, (
                  profile: ObdGattProfile(_service.text.trim(),
                      _write.text.trim(), _notify.text.trim()),
                  thresholds: ObdThresholds(
                    highCoolant: double.parse(_coolant.text.trim()),
                    lowVoltage: double.parse(_voltage.text.trim()),
                  ),
                ));
              },
              child: const Text('Apply')),
        ],
      );

  Widget _uuidField(String label, TextEditingController controller) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextFormField(
          controller: controller,
          decoration: InputDecoration(labelText: label),
          autocorrect: false,
          validator: (value) {
            final uuid = value?.trim() ?? '';
            return ObdGattProfile(uuid, uuid, uuid).isValid
                ? null
                : 'Enter a valid BLE UUID';
          },
        ),
      );

  Widget _thresholdField(
          String label, TextEditingController controller, int min, int max) =>
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: TextFormField(
          controller: controller,
          decoration: InputDecoration(labelText: label),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          validator: (value) {
            final threshold = double.tryParse(value?.trim() ?? '');
            return threshold != null &&
                    threshold.isFinite &&
                    threshold >= min &&
                    threshold <= max
                ? null
                : 'Enter a value from $min to $max';
          },
        ),
      );
}
