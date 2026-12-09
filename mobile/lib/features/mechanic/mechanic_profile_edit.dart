import '../../core/widgets/profile_avatar.dart';
import '../../core/widgets/onraasta_logo.dart';
import '../../core/widgets/screen_section.dart';
import 'package:flutter/material.dart';
import '../../core/validation/account_validation.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../providers/profile_controller.dart';
import '../../services/profile_service.dart';
import '../../models/bid_model.dart';
import '../../core/widgets/onraasta_button.dart';

class MechanicProfileEditScreen extends StatefulWidget {
  const MechanicProfileEditScreen({super.key, this.service});
  final ProfileService? service;

  @override
  State<MechanicProfileEditScreen> createState() =>
      _MechanicProfileEditScreenState();
}

class _MechanicProfileEditScreenState extends State<MechanicProfileEditScreen> {
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final List<String> _allSkills = [...supportedMechanicSkills];
  final Set<String> _selectedSkills = {};
  double _serviceRadius = 15;
  late final ProfileController _profile;
  String? _validation;
  @override
  void initState() {
    super.initState();
    _profile = ProfileController(service: widget.service, mechanic: true)
      ..addListener(_changed);
    _load();
  }

  void _changed() {
    if (_profile.user == null) {
      _nameCtrl.clear();
      _phoneCtrl.clear();
      _addressCtrl.clear();
      _selectedSkills.clear();
      for (final skill in _selectedSkills) {
        if (!_allSkills.contains(skill)) _allSkills.add(skill);
      }
      _serviceRadius = 15;
    }
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    await _profile.load();
    if (!mounted || _profile.error != null || _profile.user == null) return;
    final m = _profile.mechanicProfile!;
    setState(() {
      _nameCtrl.text = _profile.user!['name'] as String? ?? '';
      _phoneCtrl.text = _profile.user!['phone'] as String? ?? '';
      _addressCtrl.text = m['shopAddress'] as String? ?? '';
      _selectedSkills
        ..clear()
        ..addAll((m['skills'] as List? ?? []).whereType<String>());
      _serviceRadius =
          (finiteNumber(m['serviceRadius']) ?? 15).clamp(1, 100).toDouble();
    });
  }

  @override
  void dispose() {
    _profile.removeListener(_changed);
    _profile.dispose();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_profile.saving || _profile.loading) return;
    if (nameError(_nameCtrl.text) != null || _addressCtrl.text.length > 500) {
      setState(() => _validation =
          'Check name (2?100 characters) and address (up to 500).');
      return;
    }
    if (_selectedSkills.any((s) => !supportedMechanicSkills.contains(s))) {
      setState(() => _validation =
          'Remove unsupported legacy skills and choose the supported skills below.');
      return;
    }
    setState(() => _validation = null);
    final ok = await _profile.save('PATCH', '/mechanics/profile', {
      'name': _nameCtrl.text.trim(),
      'shopAddress': _addressCtrl.text.trim(),
      'skills': _selectedSkills.toList(),
      'serviceRadius': _serviceRadius,
    });
    if (!mounted || !ok) return;
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Profile saved. Skill changes require approval before going online.')));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // ── Top bar ────────────────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => context.pop(),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: colors.surfaceContainer,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: colors.outlineVariant),
                      ),
                      child: Icon(Icons.arrow_back, color: colors.onSurface),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('Edit Profile',
                        style: GoogleFonts.syne(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: colors.onSurface)),
                  ),
                  const OnRaastaLogo(),
                ],
              ),
            ),

            const SizedBox(height: 16),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_profile.loading)
                      const Center(child: CircularProgressIndicator()),
                    if (_profile.error != null)
                      Text(_profile.error!,
                          style: TextStyle(color: colors.error)),
                    if (_profile.user == null || _profile.error != null)
                      TextButton(onPressed: _load, child: const Text('Retry')),
                    if (_validation != null)
                      Text(_validation!, style: TextStyle(color: colors.error)),
                    if (_profile.mechanicProfile != null)
                      Text(
                          _profile.mechanicProfile!['isApproved'] == true
                              ? 'Approved'
                              : ['rejected', 'revoked'].contains(
                                      _profile.mechanicProfile![
                                          'accountApprovalStatus'])
                                  ? 'Approval rejected or revoked - contact support'
                                  : 'Pending approval',
                          style: TextStyle(color: colors.onSurfaceVariant)),
                    ListTile(
                        leading: const Icon(Icons.verified_user_outlined),
                        title: const Text('Documents & Verification'),
                        subtitle: Text(objectMap(_profile
                                    .mechanicProfile?['verification'])['status']
                                as String? ??
                            'Not submitted'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push('/document-upload')),
                    ActionTile(
                        icon: Icons.history_rounded,
                        title: 'Job history',
                        onTap: () => context.push('/mechanic-history')),
                    ActionTile(
                        icon: Icons.payments_outlined,
                        title: 'Earnings',
                        onTap: () => context.push('/mechanic-earnings')),
                    // ── Avatar ────────────────────────────────────────────────
                    Center(
                        child: ProfileAvatar(
                            userId: _profile.user?['_id'] as String?,
                            name: _profile.user?['name'] as String? ?? '',
                            revision:
                                objectMap(_profile.user?['photo'])['fileId'],
                            onChanged: _profile.load)),

                    const SizedBox(height: 24),

                    // ── Basic info ────────────────────────────────────────────
                    SectionCard('Account details', children: [
                      _Field(label: 'Full Name', controller: _nameCtrl),
                      const SizedBox(height: 10),
                      _Field(
                          label: 'Phone',
                          controller: _phoneCtrl,
                          readOnly: true,
                          keyboardType: TextInputType.phone),
                      const SizedBox(height: 10),
                      _Field(
                          label: 'Workshop / Home Address',
                          controller: _addressCtrl,
                          maxLines: 2),
                    ]),
                    const SizedBox(height: 24),

                    // ── Skills ────────────────────────────────────────────────
                    const SectionHeading('Skills',
                        description: 'Choose the services you can provide.'),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _allSkills.map((skill) {
                        final selected = _selectedSkills.contains(skill);
                        return GestureDetector(
                          onTap: () => setState(() {
                            if (selected) {
                              _selectedSkills.remove(skill);
                            } else {
                              _selectedSkills.add(skill);
                            }
                          }),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 8),
                            decoration: BoxDecoration(
                              color: selected
                                  ? colors.primary
                                  : colors.surfaceContainer,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: selected
                                    ? colors.primary
                                    : colors.outlineVariant,
                              ),
                            ),
                            child: Text(
                              skill,
                              style: GoogleFonts.dmSans(
                                fontSize: 13,
                                color: selected
                                    ? colors.onPrimary
                                    : colors.onSurfaceVariant,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),

                    const SizedBox(height: 24),

                    // ── Service radius ────────────────────────────────────────
                    const SectionHeading('Service area',
                        description: 'Set how far you can travel for a job.'),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainer,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: colors.outlineVariant),
                      ),
                      child: Column(
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('Radius',
                                  style: GoogleFonts.dmSans(
                                      fontSize: 13,
                                      color: colors.onSurfaceVariant)),
                              Text(
                                '${_serviceRadius.round()} km',
                                style: GoogleFonts.syne(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: colors.primary),
                              ),
                            ],
                          ),
                          SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              activeTrackColor: colors.primary,
                              inactiveTrackColor: colors.outlineVariant,
                              thumbColor: colors.primary,
                              overlayColor:
                                  colors.primary.withValues(alpha: 0.2),
                            ),
                            child: Slider(
                              value: _serviceRadius,
                              min: 1,
                              max: 100,
                              divisions: 99,
                              onChanged: (v) =>
                                  setState(() => _serviceRadius = v),
                            ),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('1 km',
                                  style: GoogleFonts.dmSans(
                                      fontSize: 11,
                                      color: colors.onSurfaceVariant)),
                              Text('100 km',
                                  style: GoogleFonts.dmSans(
                                      fontSize: 11,
                                      color: colors.onSurfaceVariant)),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 32),

                    OnRaastaButton(
                        label: 'Save Changes',
                        isLoading: _profile.saving,
                        isDisabled: _profile.user == null || _profile.loading,
                        onPressed: _save),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Helpers ───────────────────────────────────────────────────────────────────

class _Field extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final TextInputType keyboardType;
  final int maxLines;
  final bool readOnly;

  const _Field({
    required this.label,
    required this.controller,
    this.keyboardType = TextInputType.text,
    this.maxLines = 1,
    this.readOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: GoogleFonts.dmSans(
                fontSize: 12, color: colors.onSurfaceVariant)),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          readOnly: readOnly,
          keyboardType: keyboardType,
          maxLines: maxLines,
          style: GoogleFonts.dmSans(fontSize: 14, color: colors.onSurface),
          decoration: InputDecoration(
            filled: true,
            fillColor: colors.surfaceContainer,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: colors.outlineVariant),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: colors.outlineVariant),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: colors.primary),
            ),
          ),
        ),
      ],
    );
  }
}
