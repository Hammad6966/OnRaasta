import '../../services/auth_service.dart';
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:image_picker/image_picker.dart';
import '../../services/profile_service.dart';

import '../../core/theme/app_colors.dart';
import '../../core/widgets/breakdown_voice_input.dart';
import '../../core/widgets/onraasta_button.dart';
import '../../services/ai_service.dart';
import '../../services/api_service.dart';
import '../../services/breakdown_speech_service.dart';

const _faultLabels = {
  'flat_tire': 'Flat tyre',
  'dead_battery': 'Dead battery',
  'engine_overheating': 'Engine overheating',
  'oil_leak': 'Oil leak',
  'brake_failure': 'Brake failure',
  'transmission_issue': 'Transmission issue',
  'electrical_fault': 'Electrical fault',
  'fuel_problem': 'Fuel problem',
  'ac_fault': 'AC fault',
  'suspension_issue': 'Suspension issue',
  'coolant_leak': 'Coolant leak',
};

// ── Model ─────────────────────────────────────────────────────────────────────

class AiDiagnosis {
  final String faultClass;
  final double confidence;
  final int costMin;
  final int costMax;
  final String skillRequired;

  const AiDiagnosis({
    required this.faultClass,
    required this.confidence,
    required this.costMin,
    required this.costMax,
    required this.skillRequired,
  });

  factory AiDiagnosis.fromJson(Map<String, dynamic> json) {
    final fault = json['fault_class'] as String;
    final score = (json['confidence'] as num).toDouble();
    final costs = json['cost_range'] as Map;
    final min = costs['min_pkr'] as int;
    final max = costs['max_pkr'] as int;
    final skill = json['skill_required'] as String;
    if ((!_faultLabels.containsKey(fault) && fault != 'unknown') ||
        !score.isFinite ||
        score < 0 ||
        score > 1 ||
        min < 0 ||
        max < min ||
        skill.trim().isEmpty) {
      throw const FormatException('Invalid diagnosis response');
    }
    return AiDiagnosis(
      faultClass: fault,
      confidence: score,
      costMin: min,
      costMax: max,
      skillRequired: skill,
    );
  }

  bool get canSuggest =>
      _faultLabels.containsKey(faultClass) && confidence >= .65;

  Map<String, dynamic> toJson() => {
        'fault_class': faultClass,
        'confidence': confidence,
        'cost_min': costMin,
        'cost_max': costMax,
        'skill_required': skillRequired,
      };
}

// ── Screen ────────────────────────────────────────────────────────────────────

class ReportBreakdownScreen extends StatefulWidget {
  const ReportBreakdownScreen(
      {super.key, this.speech, this.aiService, this.photoPicker});

  final BreakdownSpeechService? speech;
  final AiService? aiService;
  final Future<File?> Function()? photoPicker;

  @override
  State<ReportBreakdownScreen> createState() => _ReportBreakdownScreenState();
}

class _ReportBreakdownScreenState extends State<ReportBreakdownScreen> {
  final _descController = TextEditingController();
  Map<String, dynamic>? _vehicle;
  bool _loadingVehicles = false;

  GoogleMapController? _mapController;
  Position? _userPosition;
  AiDiagnosis? _aiDiagnosis;
  bool _suggestionConfirmed = false;
  bool _diagnosisUnavailable = false;
  String? _manualFault;
  final List<File?> _photos = [null, null, null];
  CancelToken? _photoRequest;
  bool _pickingPhoto = false;
  bool _photoConfirmed = false;
  bool _photoSuggestsFlat = false;
  List<String>? _photoFindings;
  String? _photoError;

  bool _isSubmitting = false;

  Timer? _debounce;
  CancelToken? _diagnosisRequest;
  String _diagnosisText = '';
  static const _descriptionLimit = 2000;

  static const LatLng _islamabadFallback = LatLng(33.6844, 73.0479);

  // ── Lifecycle ────────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    _getLocation();
    _descController.addListener(_onDescChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final extra = GoRouterState.of(context).extra as Map<String, dynamic>?;
      final prefill = extra?['prefill'];
      if (prefill is String) _descController.text = prefill;
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _diagnosisRequest?.cancel();
    _photoRequest?.cancel();
    _descController.removeListener(_onDescChanged);
    _descController.dispose();
    _mapController?.dispose();
    super.dispose();
  }

  // ── Location ─────────────────────────────────────────────────────────────────

  Future<void> _getLocation() async {
    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) return;

    try {
      final pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high);
      if (!mounted) return;
      setState(() => _userPosition = pos);
      _mapController?.animateCamera(
        CameraUpdate.newLatLngZoom(LatLng(pos.latitude, pos.longitude), 15),
      );
    } catch (_) {}
  }

  // ── AI Diagnosis ─────────────────────────────────────────────────────────────

  void _onDescChanged() {
    final text = _descController.text.trim();
    if (text == _diagnosisText) return;
    _diagnosisText = text;
    _debounce?.cancel();
    _diagnosisRequest?.cancel();
    if (_aiDiagnosis != null || _diagnosisUnavailable) {
      setState(() {
        _aiDiagnosis = null;
        _suggestionConfirmed = false;
        _diagnosisUnavailable = false;
      });
    }
    if (text.length > 3 && text.length <= _descriptionLimit) {
      _debounce =
          Timer(const Duration(milliseconds: 800), () => _diagnoseText(text));
    }
  }

  Future<void> _diagnoseText(String text) async {
    if (!mounted || text != _diagnosisText) return;
    final request = _diagnosisRequest = CancelToken();
    bool isCurrent() =>
        mounted && !request.isCancelled && text == _diagnosisText;
    try {
      final data = await (widget.aiService ?? AiService.instance)
          .diagnoseBreakdown(text, cancelToken: request);
      if (isCurrent()) {
        final diagnosis = AiDiagnosis.fromJson(data);
        setState(() => _aiDiagnosis = diagnosis);
      }
    } catch (_) {
      if (isCurrent()) setState(() => _diagnosisUnavailable = true);
    } finally {
      if (identical(_diagnosisRequest, request)) _diagnosisRequest = null;
    }
  }

  Future<void> _chooseManualFault() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Choose a fault category'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'unknown'),
            child: const Text('Not sure / clear selection'),
          ),
          for (final entry in _faultLabels.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, entry.key),
              child: Text(entry.value),
            ),
        ],
      ),
    );
    if (!mounted || choice == null || _isSubmitting) return;
    setState(() {
      _manualFault = choice == 'unknown' ? null : choice;
      _suggestionConfirmed = false;
      _photoConfirmed = false;
    });
  }

  bool _addTranscription(String transcript) {
    final original = _descController.text;
    final separator =
        original.isEmpty || original.trimRight().length < original.length
            ? ''
            : '\n';
    final updated = '$original$separator$transcript';
    if (updated.trim().length > _descriptionLimit) {
      _showSubmissionError(
          'Descriptions can contain up to $_descriptionLimit characters. Shorten your text to add this transcript.');
      return false;
    }
    _descController.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: updated.length),
    );
    return true;
  }

  // ── Photos ───────────────────────────────────────────────────────────────────

  Future<void> _pickPhoto(int index) async {
    if (_isSubmitting || _pickingPhoto) return;
    _pickingPhoto = true;
    try {
      final File? file;
      if (widget.photoPicker case final pick?) {
        file = await pick();
      } else {
        final image = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 2048,
          maxHeight: 2048,
          imageQuality: 85,
          requestFullMetadata: false,
        );
        file = image == null ? null : File(image.path);
      }
      final length = await file?.length();
      if (!mounted || file == null || _isSubmitting) return;
      if (length == null || length < 1 || length > 5 * 1024 * 1024) {
        setState(() => _photoError = 'Choose a photo of at most 5 MiB.');
        return;
      }
      _changePhoto(index, file);
    } catch (_) {
      if (mounted) setState(() => _photoError = 'Could not open that photo.');
    } finally {
      _pickingPhoto = false;
    }
  }

  void _changePhoto(int index, File? photo) {
    if (_isSubmitting) return;
    _photoRequest?.cancel();
    setState(() {
      _photoRequest = null;
      _photos[index] = photo;
      _photoConfirmed = false;
      _photoSuggestsFlat = false;
      _photoFindings = null;
      _photoError = null;
    });
  }

  Future<void> _analyzePhotos() async {
    final photos = _photos.whereType<File>().toList(growable: false);
    if (photos.isEmpty || _photoRequest != null || _isSubmitting) return;
    final request = CancelToken();
    setState(() {
      _photoRequest = request;
      _photoError = null;
      _photoFindings = null;
      _photoConfirmed = false;
      _photoSuggestsFlat = false;
    });
    try {
      final result = await (widget.aiService ?? AiService.instance)
          .diagnosePhotos(photos, cancelToken: request);
      final detections = (result['detections'] as List).cast<Map>();
      final findings = <String>[];
      var sawFlat = false;
      for (final row in detections) {
        final label = row['class'] as String;
        final score = (row['confidence'] as num).toDouble();
        final index = row['image_index'] as int;
        if (!score.isFinite ||
            score < 0 ||
            score > 1 ||
            index < 0 ||
            index >= photos.length) {
          throw const FormatException('Invalid image finding');
        }
        sawFlat |= row['model'] == 'car' && label == 'tire_flat';
        if (label != 'Good' && findings.length < 6) {
          findings.add('Photo ${index + 1} · ${label.replaceAll('_', ' ')} · '
              '${(score * 100).toStringAsFixed(0)}% model score');
        }
      }
      if (!mounted || request.isCancelled) return;
      setState(() {
        _photoFindings = findings;
        _photoSuggestsFlat =
            result['combined_fault_class'] == 'flat_tire' && sawFlat;
      });
    } catch (_) {
      if (mounted && !request.isCancelled) {
        setState(() => _photoError =
            'Photo analysis unavailable. Use JPEG, PNG or WebP, or choose a fault manually.');
      }
    } finally {
      if (mounted && identical(_photoRequest, request)) {
        setState(() => _photoRequest = null);
      }
    }
  }

  Future<void> _chooseVehicle() async {
    if (_loadingVehicles || _isSubmitting) return;
    final epoch = AuthService.instance.epoch;
    setState(() => _loadingVehicles = true);
    try {
      final vehicles = await ProfileService.instance.vehicles();
      if (!mounted || epoch != AuthService.instance.epoch) return;
      final selected = await showModalBottomSheet<Map<String, dynamic>>(
          context: context,
          builder: (c) => SafeArea(
                  child: SingleChildScrollView(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                const ListTile(title: Text('Choose saved vehicle')),
                if (vehicles.isEmpty)
                  const ListTile(
                      title: Text('No saved vehicles. Add one in Profile.')),
                for (final v in vehicles)
                  ListTile(
                      title: Text('${v['make'] ?? ''} ${v['model'] ?? ''}'),
                      subtitle: Text(
                          '${v['plate']}${v['isPrimary'] == true ? ' ? Primary' : ''}'),
                      onTap: () => Navigator.pop(c, v)),
              ]))));
      if (mounted && epoch == AuthService.instance.epoch && selected != null)
        setState(() => _vehicle = selected);
    } catch (e) {
      if (mounted && epoch == AuthService.instance.epoch)
        _showSubmissionError(profileError(e));
    } finally {
      if (mounted) setState(() => _loadingVehicles = false);
    }
  }

  // ── Submit ───────────────────────────────────────────────────────────────────

  Future<void> _handleFindMechanics() async {
    if (_isSubmitting) return;

    final description = _descController.text;
    final selectedFault =
        _manualFault ?? (_photoConfirmed ? 'flat_tire' : null);
    if (description.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please describe the issue'),
          backgroundColor: AppColors.darkError,
        ),
      );
      return;
    }
    if (description.trim().length > _descriptionLimit) {
      _showSubmissionError(
          'Descriptions can contain up to $_descriptionLimit characters.');
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      final token = await AuthService.instance.getAccessToken();
      if (!mounted) return;

      if (token == null || token.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Session expired. Please login again.')),
        );
        context.go('/login');
        return;
      }

      final position = _userPosition;
      if (position == null ||
          !position.latitude.isFinite ||
          !position.longitude.isFinite ||
          position.latitude.abs() > 90 ||
          position.longitude.abs() > 180 ||
          position.latitude == 0 && position.longitude == 0) {
        _showSubmissionError(
            'A current GPS location is required. Enable location services and permission, then retry GPS location.');
        return;
      }
      final response = await ApiService.instance.dio.post('/jobs', data: {
        'description': description,
        'location': {
          'lat': position.latitude,
          'lng': position.longitude,
          'address': 'Current Location',
        },
        'aiDiagnosis': selectedFault == null &&
                _suggestionConfirmed &&
                _descController.text.trim() == description.trim()
            ? _aiDiagnosis?.toJson()
            : null,
        if (selectedFault != null) 'faultClass': selectedFault,
        if (_vehicle != null) 'vehicleId': _vehicle!['_id'],
      });

      if (!mounted) return;
      final body = response.data;
      final status = response.statusCode ?? 0;
      if (status < 200 ||
          status >= 300 ||
          body is! Map ||
          body['success'] != true) {
        _showSubmissionError(_submissionErrorMessage(body));
        return;
      }

      final savedJob = body['data'];
      final jobId = savedJob is Map ? savedJob['_id'] : null;
      if (savedJob is! Map<String, dynamic> ||
          jobId is! String ||
          jobId.trim().isEmpty) {
        _showSubmissionError(
          'The server returned an invalid job. Unable to find mechanics.',
        );
        return;
      }

      context.push('/mechanics-found', extra: savedJob);
    } on DioException catch (e) {
      if (!mounted) return;
      _showSubmissionError(_submissionErrorMessage(e.response?.data));
    } catch (_) {
      if (!mounted) return;
      _showSubmissionError('Failed to create job. Please try again.');
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  String _submissionErrorMessage(dynamic body) {
    final message = body is Map ? body['message'] : null;
    return message is String && message.trim().isNotEmpty
        ? message
        : 'Failed to create job. Please try again.';
  }

  void _showSubmissionError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: AppColors.darkError),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.of(context).size.height;
    final mapCenter = _userPosition != null
        ? LatLng(_userPosition!.latitude, _userPosition!.longitude)
        : _islamabadFallback;

    return Scaffold(
      backgroundColor: AppColors.darkBg,
      body: Column(
        children: [
          // ── Top: Map (40% screen height) ─────────────────────────────────
          SizedBox(
            height: screenHeight * 0.4,
            child: GoogleMap(
              initialCameraPosition:
                  CameraPosition(target: mapCenter, zoom: 15),
              myLocationEnabled: true,
              myLocationButtonEnabled: false,
              zoomControlsEnabled: false,
              mapToolbarEnabled: false,
              compassEnabled: false,
              markers: _userPosition != null
                  ? {
                      Marker(
                        markerId: const MarkerId('user'),
                        position: mapCenter,
                        icon: BitmapDescriptor.defaultMarkerWithHue(
                            BitmapDescriptor.hueAzure),
                        infoWindow: const InfoWindow(title: 'You are here'),
                      ),
                    }
                  : {},
              onMapCreated: (controller) {
                _mapController = controller;
                if (_userPosition != null) {
                  controller
                      .animateCamera(CameraUpdate.newLatLngZoom(mapCenter, 15));
                }
              },
            ),
          ),

          // ── Bottom: Scrollable content ────────────────────────────────────
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 16),

                  // Header row
                  Row(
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
                          child: const Icon(Icons.arrow_back,
                              color: Colors.white, size: 20),
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Text(
                        'Report Breakdown',
                        style: TextStyle(
                          color: Colors.white,
                          fontFamily: 'Syne',
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 16),

                  // Description label
                  const Text(
                    'DESCRIBE THE ISSUE',
                    style: TextStyle(
                      color: AppColors.darkTextSecondary,
                      fontFamily: 'DM Sans',
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.8,
                    ),
                  ),

                  const SizedBox(height: 8),

                  TextButton.icon(
                      onPressed: _loadingVehicles || _isSubmitting
                          ? null
                          : _chooseVehicle,
                      icon: const Icon(Icons.directions_car),
                      label: Text(_loadingVehicles
                          ? 'Loading vehicles...'
                          : _vehicle == null
                              ? 'Choose saved vehicle (optional)'
                              : 'Vehicle: ${_vehicle!['plate']}')),
                  if (_vehicle != null)
                    TextButton(
                        onPressed: _isSubmitting
                            ? null
                            : () => setState(() => _vehicle = null),
                        child: const Text('Clear vehicle selection')),
                  if (_userPosition == null)
                    TextButton(
                        onPressed: _isSubmitting ? null : _getLocation,
                        child: const Text('Retry GPS location')),
                  // Description input + mic
                  Container(
                    decoration: BoxDecoration(
                      color: AppColors.darkSurface,
                      border: Border.all(color: AppColors.darkBorder),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    padding: const EdgeInsets.all(12),
                    child: BreakdownVoiceInput(
                      enabled: !_isSubmitting,
                      speech: widget.speech,
                      onAccepted: _addTranscription,
                      description: TextField(
                        controller: _descController,
                        enabled: !_isSubmitting,
                        maxLines: 4,
                        maxLength: _descriptionLimit,
                        style: const TextStyle(
                          fontFamily: 'DM Sans',
                          fontSize: 14,
                          color: Colors.white,
                          height: 1.5,
                        ),
                        decoration: const InputDecoration(
                          hintText:
                              'Describe what happened with your vehicle...',
                          hintStyle: TextStyle(
                            color: AppColors.darkTextSecondary,
                            fontSize: 14,
                          ),
                          border: InputBorder.none,
                          isDense: true,
                          counterText: '',
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 8),

                  if (_manualFault == null && _aiDiagnosis?.canSuggest == true)
                    _AiDiagnosisChip(
                      diagnosis: _aiDiagnosis!,
                      confirmed: _suggestionConfirmed,
                      onToggle: _isSubmitting
                          ? null
                          : () => setState(() {
                                _suggestionConfirmed = !_suggestionConfirmed;
                                _photoConfirmed = false;
                              }),
                    )
                  else if (_diagnosisUnavailable ||
                      _aiDiagnosis?.canSuggest == false)
                    Text(_diagnosisUnavailable
                        ? 'AI suggestion unavailable. You can still report the issue.'
                        : 'Could not determine a likely fault.'),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: _isSubmitting ? null : _chooseManualFault,
                      child: Text(_manualFault == null
                          ? 'Choose a fault manually (optional)'
                          : 'Selected fault: ${_faultLabels[_manualFault]}'),
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Photos label
                  const Text(
                    'VEHICLE PHOTOS (OPTIONAL)',
                    style: TextStyle(
                      color: AppColors.darkTextSecondary,
                      fontFamily: 'DM Sans',
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.8,
                    ),
                  ),

                  const SizedBox(height: 8),

                  // Photo slots
                  Row(
                    children: List.generate(3, (index) {
                      final photo = _photos[index];
                      return Expanded(
                        child: Padding(
                          padding:
                              EdgeInsets.only(right: index < 2 ? 8.0 : 0.0),
                          child: SizedBox(
                            height: 80,
                            child: photo != null
                                ? _FilledPhotoSlot(
                                    file: photo,
                                    onRemove: () => _changePhoto(index, null),
                                  )
                                : _EmptyPhotoSlot(
                                    onTap: () => _pickPhoto(index),
                                  ),
                          ),
                        ),
                      );
                    }),
                  ),
                  const Text(
                      'Photo analysis is local to the development service. Photos are not attached to the job.'),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: _isSubmitting ||
                              _photoRequest != null ||
                              !_photos.any((photo) => photo != null)
                          ? null
                          : _analyzePhotos,
                      child: Text(_photoRequest == null
                          ? 'Analyze photos'
                          : 'Analyzing photos…'),
                    ),
                  ),
                  if (_photoError case final error?) Text(error),
                  if (_photoFindings case final findings?) ...[
                    if (findings.isEmpty)
                      const Text('No relevant visible damage detected.'),
                    for (final finding in findings) Text(finding),
                    const Text(
                        'Photo findings cover visible damage. They cannot establish whether the vehicle is safe to drive.'),
                    if (_photoSuggestsFlat)
                      TextButton(
                        onPressed: _isSubmitting
                            ? null
                            : () => setState(() {
                                  _photoConfirmed = !_photoConfirmed;
                                  if (_photoConfirmed) {
                                    _suggestionConfirmed = false;
                                    _manualFault = null;
                                  }
                                }),
                        child: Text(_photoConfirmed
                            ? 'Remove confirmed photo suggestion'
                            : 'Confirm flat tyre suggestion'),
                      ),
                  ],

                  const SizedBox(height: 24),

                  // Submit button
                  OnRaastaButton(
                    label: 'Find Mechanics →',
                    isLoading: _isSubmitting,
                    onPressed: _handleFindMechanics,
                  ),

                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── AI Diagnosis chip ─────────────────────────────────────────────────────────

class _AiDiagnosisChip extends StatelessWidget {
  final AiDiagnosis diagnosis;
  final bool confirmed;
  final VoidCallback? onToggle;
  const _AiDiagnosisChip({
    required this.diagnosis,
    required this.confirmed,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final label = _faultLabels[diagnosis.faultClass]!;

    return Container(
      decoration: BoxDecoration(
        color: const Color(0x1A2563EB),
        border: Border.all(color: AppColors.darkPrimary),
        borderRadius: BorderRadius.circular(14),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          const Row(
            children: [
              Icon(Icons.psychology_rounded,
                  color: AppColors.darkPrimary, size: 20),
              SizedBox(width: 8),
              Text(
                'AI suggestion',
                style: TextStyle(
                  color: AppColors.darkPrimary,
                  fontFamily: 'DM Sans',
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Fault class + confidence
          Row(
            children: [
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontFamily: 'Syne',
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text(
                'Model score ${(diagnosis.confidence * 100).toStringAsFixed(0)}%',
                style: const TextStyle(
                  color: AppColors.darkTextSecondary,
                  fontFamily: 'DM Sans',
                  fontSize: 12,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          // Cost range
          Text(
            'Estimated cost: PKR ${diagnosis.costMin} – ${diagnosis.costMax}',
            style: const TextStyle(
              color: AppColors.darkAccent,
              fontFamily: 'DM Sans',
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 2),
          // Skill required
          Text(
            'Skill needed: ${diagnosis.skillRequired}',
            style: const TextStyle(
              color: AppColors.darkTextSecondary,
              fontFamily: 'DM Sans',
              fontSize: 12,
            ),
          ),
          const Text('A mechanic can confirm the cause.'),
          TextButton(
            onPressed: onToggle,
            child: Text(confirmed
                ? 'Remove confirmed suggestion'
                : 'Confirm suggestion'),
          ),
        ],
      ),
    );
  }
}

// ── Photo slots ───────────────────────────────────────────────────────────────

class _FilledPhotoSlot extends StatelessWidget {
  final File file;
  final VoidCallback onRemove;
  const _FilledPhotoSlot({required this.file, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.file(file, fit: BoxFit.cover),
          Positioned(
            top: 4,
            right: 4,
            child: GestureDetector(
              onTap: onRemove,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(Icons.close, color: Colors.white, size: 14),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyPhotoSlot extends StatelessWidget {
  final VoidCallback onTap;
  const _EmptyPhotoSlot({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.darkSurface,
          border:
              Border.all(color: AppColors.darkBorder, style: BorderStyle.solid),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_photo_alternate_outlined,
                color: AppColors.darkTextSecondary, size: 24),
            SizedBox(height: 4),
            Text(
              'Add',
              style: TextStyle(
                color: AppColors.darkTextSecondary,
                fontFamily: 'DM Sans',
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
