import '../../services/auth_service.dart';
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:image_picker/image_picker.dart';
import '../../services/profile_service.dart';

import '../../core/theme/onraasta_map_style.dart';
import '../../core/widgets/breakdown_voice_input.dart';
import '../../core/widgets/onraasta_button.dart';
import '../../core/widgets/onraasta_card.dart';
import '../../core/widgets/screen_section.dart';
import '../../core/theme/onraasta_theme.dart';
import '../../services/ai_service.dart';
import '../../services/android_image_diagnosis.dart';
import '../../services/api_service.dart';
import '../../services/breakdown_speech_service.dart';
import '../../services/job_files_service.dart';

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
      {super.key,
      this.speech,
      this.aiService,
      this.photoPicker,
      this.jobFiles});

  final BreakdownSpeechService? speech;
  final AiService? aiService;
  final Future<File?> Function()? photoPicker;
  final JobFilesService? jobFiles;

  @override
  State<ReportBreakdownScreen> createState() => _ReportBreakdownScreenState();
}

class _ReportBreakdownScreenState extends State<ReportBreakdownScreen> {
  final _descController = TextEditingController();
  final _address = TextEditingController();
  Map<String, dynamic>? _vehicle;
  bool _loadingVehicles = false;

  GoogleMapController? _mapController;
  Position? _userPosition;
  LatLng? _pin;
  String? _gpsMessage;
  bool _gettingGps = false;
  AiDiagnosis? _aiDiagnosis;
  bool _suggestionConfirmed = false;
  bool _diagnosisUnavailable = false;
  String? _manualFault;
  Future<({int min, int max})?>? _selectedEstimate;
  final List<File?> _photos = [null, null, null];
  CancelToken? _photoRequest;
  bool _pickingPhoto = false;
  bool _photoConfirmed = false;
  bool _photoSuggestsFlat = false;
  List<String>? _photoFindings;
  String? _photoError;
  final _devicePhotos = AndroidImageDiagnosis();
  final _photoBoxes = <String, List<LocalTyreFinding>>{};
  bool _modelInstalled = false;
  bool _installingModel = false;
  bool get _useDevicePhotos =>
      widget.aiService == null && AndroidImageDiagnosis.supported;

  bool _isSubmitting = false;
  bool _sending = false;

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
    if (_useDevicePhotos) unawaited(_readModelStatus());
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
    _address.dispose();
    _mapController?.dispose();
    super.dispose();
  }

  // ── Location ─────────────────────────────────────────────────────────────────

  Future<void> _getLocation() async {
    if (_gettingGps || _isSubmitting) return;
    setState(() => _gettingGps = true);
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (!mounted) return;
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        setState(() => _gpsMessage =
            'GPS permission unavailable. Set the pin manually or enable location permission in settings.');
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
          timeLimit: const Duration(seconds: 12));
      if (!mounted) return;
      final point = coordinate(pos.latitude, pos.longitude);
      if (point == null) throw const FormatException();
      final firstFix = _pin == null && !_isSubmitting;
      setState(() {
        _userPosition = pos;
        if (firstFix) _pin = point;
        _gpsMessage = pos.accuracy.isFinite && pos.accuracy > 0
            ? 'Your current location is approximate. Check the pin before submitting.'
            : 'Check that the pin is in the right place before submitting.';
      });
      if (firstFix) _centerOn(point);
    } catch (_) {
      if (mounted) {
        setState(() => _gpsMessage =
            'GPS unavailable. Enable location services, tap the map, or enter coordinates.');
      }
    } finally {
      if (mounted) setState(() => _gettingGps = false);
    }
  }

  void _centerOn(LatLng point) {
    _mapController?.animateCamera(CameraUpdate.newLatLngZoom(point, 15));
  }

  void _setPin(LatLng point, {bool center = false}) {
    if (_isSubmitting || coordinate(point.latitude, point.longitude) == null) {
      return;
    }
    setState(() => _pin = point);
    if (center) _centerOn(point);
  }

  static LatLng? coordinate(double? lat, double? lng) => lat != null &&
          lng != null &&
          lat.isFinite &&
          lng.isFinite &&
          lat.abs() <= 90 &&
          lng.abs() <= 180
      ? LatLng(lat, lng)
      : null;

  Future<void> _enterCoordinates() async {
    final form = GlobalKey<FormState>();
    double? lat, lng;
    final point = await showDialog<LatLng>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Enter breakdown coordinates'),
        scrollable: true,
        content: Form(
            key: form,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final latitude in [true, false])
                TextFormField(
                  decoration: InputDecoration(
                      labelText: latitude ? 'Latitude' : 'Longitude'),
                  initialValue:
                      (latitude ? _pin?.latitude : _pin?.longitude)?.toString(),
                  keyboardType: const TextInputType.numberWithOptions(
                      signed: true, decimal: true),
                  validator: (value) {
                    final number = double.tryParse(value?.trim() ?? '');
                    final maximum = latitude ? 90 : 180;
                    return number == null ||
                            !number.isFinite ||
                            number.abs() > maximum
                        ? 'Enter a number from -$maximum to $maximum.'
                        : null;
                  },
                  onSaved: (value) {
                    if (latitude) {
                      lat = double.tryParse(value!.trim());
                    } else {
                      lng = double.tryParse(value!.trim());
                    }
                  },
                ),
            ])),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () {
                if (!form.currentState!.validate()) return;
                form.currentState!.save();
                Navigator.pop(dialog, coordinate(lat, lng));
              },
              child: const Text('Set pin')),
        ],
      ),
    );
    if (mounted && point != null) _setPin(point, center: true);
  }

  // ── AI Diagnosis ─────────────────────────────────────────────────────────────

  void _onDescChanged() {
    final text = _descController.text.trim();
    if (text == _diagnosisText) return;
    _diagnosisText = text;
    _debounce?.cancel();
    _diagnosisRequest?.cancel();
    if (_aiDiagnosis != null ||
        _diagnosisUnavailable ||
        _diagnosisRequest != null) {
      setState(() {
        _diagnosisRequest = null;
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
    final request = CancelToken();
    setState(() => _diagnosisRequest = request);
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
      if (mounted && identical(_diagnosisRequest, request)) {
        setState(() => _diagnosisRequest = null);
      }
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
      _selectedEstimate = choice == 'unknown'
          ? null
          : (widget.aiService ?? AiService.instance).repairEstimate(choice);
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

  Future<void> _readModelStatus() async {
    try {
      final installed = await _devicePhotos.isInstalled();
      if (mounted) setState(() => _modelInstalled = installed);
    } on PlatformException {
      // Attachments remain usable even when image analysis is unavailable.
    } on MissingPluginException {
      // Platform channel is available only in the Android application.
    }
  }

  Future<void> _importImageModel() async {
    if (_installingModel || _photoRequest != null || _isSubmitting) return;
    setState(() {
      _installingModel = true;
      _photoError = null;
    });
    try {
      final installed = await _devicePhotos.install();
      if (mounted && installed) setState(() => _modelInstalled = true);
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() =>
            _photoError = error.message ?? 'Could not import the image model.');
      }
    } catch (_) {
      if (mounted)
        setState(() => _photoError = 'Could not import the image model.');
    } finally {
      if (mounted) setState(() => _installingModel = false);
    }
  }

  Future<void> _pickPhoto(int index,
      {ImageSource source = ImageSource.gallery}) async {
    if (_isSubmitting || _pickingPhoto) return;
    _pickingPhoto = true;
    try {
      final File? file;
      if (widget.photoPicker case final pick?) {
        file = await pick();
      } else {
        final image = await ImagePicker().pickImage(
          source: source,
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
      _photoBoxes.clear();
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
      _photoBoxes.clear();
      _photoConfirmed = false;
      _photoSuggestsFlat = false;
    });
    try {
      if (_useDevicePhotos) {
        final boxes = <String, List<LocalTyreFinding>>{};
        final findings = <String>[];
        for (final (index, photo) in photos.indexed) {
          final detections = await _devicePhotos.analyze(photo);
          if (!mounted || request.isCancelled) return;
          if (detections.isEmpty) continue;
          boxes[photo.path] = detections;
          final score = (100 * detections.first.confidence).toStringAsFixed(1);
          findings.add('Photo ${index + 1} · Flat tyre · $score% model score');
        }
        setState(() {
          _photoBoxes.addAll(boxes);
          _photoFindings = findings;
          _photoSuggestsFlat = boxes.isNotEmpty;
        });
        return;
      }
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
        sawFlat |= (row['model'] == 'car' && label == 'tire_flat') ||
            (row['model'] == 'pilot' && label == 'flat_tire');
        if (label != 'Good' && findings.length < 6) {
          findings.add('Photo ${index + 1} · ${label.replaceAll('_', ' ')} · '
              '${(score * 100).toStringAsFixed(0)}% model score');
        }
      }
      if (result['source'] == 'flat-tyre-pilot-onnx') {
        final outcomes = result['photo_outcomes'] as List;
        if (outcomes.length != photos.length ||
            outcomes.any((outcome) => !const {
                  'flat_detected',
                  'no_supported_fault',
                  'uncertain'
                }.contains(outcome))) {
          throw const FormatException('Invalid photo outcomes');
        }
        for (final (index, outcome) in outcomes.indexed) {
          if (outcome == 'no_supported_fault') {
            findings.add('Photo ${index + 1} · No supported fault detected. '
                'Use text diagnosis or choose a fault manually.');
          } else if (outcome == 'uncertain') {
            findings.add('Photo ${index + 1} · Could not identify the subject. '
                'Try a clear vehicle or tyre photo, or use text or manual diagnosis.');
          }
        }
      }
      if (!mounted || request.isCancelled) return;
      setState(() {
        _photoFindings = findings;
        _photoSuggestsFlat =
            result['combined_fault_class'] == 'flat_tire' && sawFlat;
      });
    } on PlatformException catch (error) {
      if (mounted && !request.isCancelled) {
        setState(() {
          if (error.code == 'missing_model' || error.code == 'wrong_model') {
            _modelInstalled = false;
          }
          _photoError = error.message ??
              'Photo analysis unavailable. Use text or manual diagnosis.';
        });
      }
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
      if (mounted && epoch == AuthService.instance.epoch && selected != null) {
        setState(() => _vehicle = selected);
      }
    } catch (e) {
      if (mounted && epoch == AuthService.instance.epoch) {
        _showSubmissionError(profileError(e));
      }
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
          behavior: SnackBarBehavior.floating,
          margin: EdgeInsets.fromLTRB(16, 8, 16, 82),
        ),
      );
      return;
    }
    if (description.trim().length > _descriptionLimit) {
      _showSubmissionError(
          'Descriptions can contain up to $_descriptionLimit characters.');
      return;
    }

    final position = _pin;
    if (position == null) {
      _showSubmissionError(
          'Set a breakdown location using GPS, the map, or coordinates.');
      return;
    }
    final address = _address.text.trim();
    if (RegExp(r'[<>\x00-\x1f\x7f]').hasMatch(address)) {
      _showSubmissionError('Use plain text for the address or landmark.');
      return;
    }
    final epoch = AuthService.instance.epoch;
    setState(() => _isSubmitting = true);
    try {
      final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
                title: const Text('Confirm breakdown location'),
                content: Text(address.isEmpty
                    ? 'Use the location you pinned on the map?'
                    : 'Use the pinned location near $address?'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: const Text('Adjust pin')),
                  FilledButton(
                      onPressed: () => Navigator.pop(dialog, true),
                      child: const Text('Confirm and find mechanics')),
                ],
              ));
      if (!mounted ||
          confirmed != true ||
          AuthService.instance.epoch != epoch) {
        return;
      }
      setState(() => _sending = true);
      final token = await AuthService.instance.getAccessToken();
      if (!mounted || AuthService.instance.epoch != epoch) return;

      if (token == null || token.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Session expired. Please login again.')),
        );
        context.go('/login');
        return;
      }

      final response = await ApiService.instance.dio.post('/jobs', data: {
        'description': description,
        'location': {
          'lat': position.latitude,
          'lng': position.longitude,
          if (address.isNotEmpty) 'address': address,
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

      await _attachPhotos(jobId, epoch);
      if (!mounted || AuthService.instance.epoch != epoch) return;
      context.pushReplacement('/mechanics-found', extra: savedJob);
    } on DioException catch (e) {
      if (!mounted) return;
      _showSubmissionError(_submissionErrorMessage(e.response?.data));
    } catch (_) {
      if (!mounted) return;
      _showSubmissionError('Failed to create job. Please try again.');
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _sending = false;
        });
      }
    }
  }

  Future<void> _attachPhotos(String jobId, int epoch) async {
    var pending = [
      for (var slot = 0; slot < _photos.length; slot++)
        if (_photos[slot] != null) slot
    ];
    if (pending.isEmpty) return;
    final service = widget.jobFiles ?? JobFilesService();
    while (
        pending.isNotEmpty && mounted && AuthService.instance.epoch == epoch) {
      final failed = <int>[];
      for (final slot in pending) {
        if (!mounted || AuthService.instance.epoch != epoch) return;
        try {
          await service.upload(jobId, slot, _photos[slot]!);
        } catch (_) {
          failed.add(slot);
        }
      }
      if (failed.isEmpty || !mounted || AuthService.instance.epoch != epoch) {
        return;
      }
      setState(() => _sending = false);
      final retry = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
                title: const Text('Request saved'),
                content: Text(
                    '${failed.length} optional photo(s) could not be confirmed. You can retry or continue to your request.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: const Text('Continue to request')),
                  FilledButton(
                      onPressed: () => Navigator.pop(dialog, true),
                      child: const Text('Retry photos')),
                ],
              ));
      if (retry != true || !mounted || AuthService.instance.epoch != epoch) {
        return;
      }
      setState(() => _sending = true);
      pending = failed;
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
      SnackBar(
        content: Text(message,
            style: TextStyle(color: Theme.of(context).colorScheme.error)),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 82),
      ),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────────

  int _step = 0;

  void _showStep(int step) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    FocusScope.of(context).unfocus();
    setState(() => _step = step);
  }

  @override
  Widget build(BuildContext context) {
    final selected = _pin;
    final mapCenter = selected ?? _islamabadFallback;
    final photoAnalysisLocal = _useDevicePhotos ||
        widget.aiService != null ||
        AiService.instance.imageAnalysisIsLocal;
    final nextPhoto = _photos.indexOf(null);

    final steps = <Widget>[
      SectionCard(
        'Confirm breakdown location',
        description: 'Check the pin so your mechanic knows where to find you.',
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(UiMetrics.radius),
            child: SizedBox(
              height: 224,
              child: GoogleMap(
                style: onRaastaMapStyle(context),
                initialCameraPosition:
                    CameraPosition(target: mapCenter, zoom: 15),
                myLocationEnabled: _userPosition != null,
                myLocationButtonEnabled: false,
                zoomControlsEnabled: false,
                mapToolbarEnabled: false,
                compassEnabled: false,
                onTap: _isSubmitting ? null : _setPin,
                markers: selected != null
                    ? {
                        Marker(
                          markerId: const MarkerId('breakdown'),
                          position: selected,
                          draggable: !_isSubmitting,
                          onDragEnd: _setPin,
                          icon: BitmapDescriptor.defaultMarkerWithHue(
                              BitmapDescriptor.hueAzure),
                          infoWindow:
                              const InfoWindow(title: 'Breakdown location'),
                        ),
                      }
                    : {},
                onMapCreated: (controller) {
                  _mapController = controller;
                  if (_pin != null) _centerOn(_pin!);
                },
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
              onPressed:
                  _loadingVehicles || _isSubmitting ? null : _chooseVehicle,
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
          ScreenNotice(
            icon: selected == null
                ? Icons.place_outlined
                : Icons.check_circle_outline,
            message: selected == null
                ? 'Tap the map to choose your breakdown location.'
                : 'Breakdown location selected. Tap the map or move the pin to edit.',
          ),
          if (_gpsMessage != null) Text(_gpsMessage!),
          Wrap(children: [
            TextButton(
                onPressed: _isSubmitting || _gettingGps ? null : _getLocation,
                child:
                    Text(_gettingGps ? 'Checking GPS…' : 'Retry GPS location')),
            if (_userPosition case final gps?)
              TextButton(
                onPressed: _isSubmitting
                    ? null
                    : () => _setPin(LatLng(gps.latitude, gps.longitude),
                        center: true),
                child: const Text('Use GPS point'),
              ),
            TextButton(
              onPressed: _isSubmitting ? null : _enterCoordinates,
              child: const Text('Enter coordinates'),
            ),
          ]),
          TextField(
            key: const Key('breakdown-address'),
            controller: _address,
            enabled: !_isSubmitting,
            maxLength: 160,
            decoration: const InputDecoration(
                labelText: 'Address or landmark (optional)'),
          ),
        ],
      ),
      SectionCard(
        'Describe the problem',
        description: 'Type a short description or use the microphone.',
        children: [
          BreakdownVoiceInput(
            enabled: !_isSubmitting,
            speech: widget.speech,
            onAccepted: _addTranscription,
            description: TextField(
              controller: _descController,
              enabled: !_isSubmitting,
              maxLines: 4,
              maxLength: _descriptionLimit,
              decoration: const InputDecoration(
                hintText: 'Describe what happened with your vehicle...',
                labelText: 'Description',
              ),
            ),
          ),
        ],
      ),
      SectionCard(
        'Add vehicle photos',
        description: 'Optional. Add up to three photos of the vehicle.',
        children: [
          // Photo slots
          Row(
            children: List.generate(3, (index) {
              final photo = _photos[index];
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: index < 2 ? 8.0 : 0.0),
                  child: SizedBox(
                    height: 92,
                    child: photo != null
                        ? _FilledPhotoSlot(
                            file: photo,
                            findings: _photoBoxes[photo.path] ?? const [],
                            onRemove: () => _changePhoto(index, null),
                            onRetake: !_useDevicePhotos || _isSubmitting
                                ? null
                                : () => _pickPhoto(index,
                                    source: ImageSource.camera),
                            onReplace:
                                _isSubmitting ? null : () => _pickPhoto(index),
                          )
                        : _EmptyPhotoSlot(
                            onTap: () => _pickPhoto(index),
                          ),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 10),
          Text(
              'Photos are visible to you, your assigned mechanic, and authorized Admins for up to 14 days. Photo analysis is separate.',
              style: Theme.of(context).textTheme.bodySmall),
          if (_useDevicePhotos)
            Wrap(
              children: [
                TextButton.icon(
                  onPressed: _isSubmitting || nextPhoto < 0
                      ? null
                      : () => _pickPhoto(nextPhoto, source: ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('Take Photo'),
                ),
                TextButton.icon(
                  onPressed: _isSubmitting || nextPhoto < 0
                      ? null
                      : () => _pickPhoto(nextPhoto),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Select Image'),
                ),
              ],
            ),
          if (_useDevicePhotos && !_modelInstalled)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _isSubmitting || _installingModel
                    ? null
                    : _importImageModel,
                icon: const Icon(Icons.file_open_outlined),
                label: Text(_installingModel
                    ? 'Installing model…'
                    : 'Import image model'),
              ),
            ),
          if (photoAnalysisLocal && (!_useDevicePhotos || _modelInstalled))
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _isSubmitting ||
                        _photoRequest != null ||
                        !_photos.any((photo) => photo != null)
                    ? null
                    : _analyzePhotos,
                child: Text(_photoRequest == null
                    ? (_useDevicePhotos ? 'Analyze Image' : 'Analyze photos')
                    : 'Analyzing photos…'),
              ),
            )
          else if (!photoAnalysisLocal && _photos.any((photo) => photo != null))
            Text(
                'Photo analysis is unavailable on this connection. You can still attach these photos.',
                style: Theme.of(context).textTheme.bodySmall),
          if (_photoRequest != null || _installingModel)
            const LinearProgressIndicator(semanticsLabel: 'Processing photos'),
          if (_photoError case final error?)
            ScreenNotice(
                icon: Icons.image_not_supported_outlined, message: error),
          if (_photoFindings case final findings?) ...[
            if (findings.isEmpty)
              Text(_useDevicePhotos
                  ? 'No supported vehicle fault detected. Please provide a clear vehicle or tyre photograph.'
                  : 'No relevant visible damage detected.'),
            for (final finding in findings) Text(finding),
            if (_photoBoxes.isNotEmpty)
              const Text('Tap a flagged photo to view the detection boxes.'),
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
                            _selectedEstimate =
                                (widget.aiService ?? AiService.instance)
                                    .repairEstimate('flat_tire');
                          }
                        }),
                child: Text(_photoConfirmed
                    ? 'Remove confirmed photo suggestion'
                    : 'Confirm flat tyre suggestion'),
              ),
          ],
        ],
      ),
      SectionCard(
        'Diagnosis and estimate',
        description: 'Choose a fault if you know it, or review a suggestion.',
        children: [
          if (_diagnosisRequest != null && _manualFault == null) ...[
            const LinearProgressIndicator(
                semanticsLabel: 'Checking AI suggestion'),
            const SizedBox(height: 8),
            const Text('Checking for an AI suggestion…'),
          ] else if (_manualFault == null && _aiDiagnosis?.canSuggest == true)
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
          else if (_diagnosisUnavailable || _aiDiagnosis?.canSuggest == false)
            ScreenNotice(
              icon: _diagnosisUnavailable
                  ? Icons.cloud_off_outlined
                  : Icons.help_outline,
              message: _diagnosisUnavailable
                  ? 'AI suggestion unavailable. You can still report the issue.'
                  : 'Could not determine a likely fault. You can choose one manually.',
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: _isSubmitting ? null : _chooseManualFault,
              child: Text(_manualFault == null
                  ? 'Choose a fault manually (optional)'
                  : 'Selected fault: ${_faultLabels[_manualFault]}'),
            ),
          ),
          if ((_manualFault != null || _photoConfirmed) &&
              _selectedEstimate != null)
            FutureBuilder<({int min, int max})?>(
              future: _selectedEstimate,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Text('Loading indicative estimate…');
                }
                final range = snapshot.data;
                return Text(range == null
                    ? 'Indicative estimate unavailable.'
                    : 'Indicative estimate: PKR ${range.min} – ${range.max}. Your mechanic sets the quote.');
              },
            ),
        ],
      ),
      SectionCard(
        'Review your request',
        children: [
          ActionTile(
            icon: Icons.location_on_outlined,
            title: selected == null
                ? 'Select a breakdown location'
                : 'Breakdown location selected',
            subtitle:
                _address.text.trim().isEmpty ? null : _address.text.trim(),
            onTap: _isSubmitting ? null : () => _showStep(0),
          ),
          ActionTile(
            icon: Icons.edit_outlined,
            title: 'Problem description',
            subtitle: _descController.text.trim().isEmpty
                ? 'Add a description'
                : _descController.text.trim(),
            onTap: _isSubmitting ? null : () => _showStep(1),
          ),
          ActionTile(
            icon: Icons.photo_library_outlined,
            title:
                'Photos added: ${_photos.where((photo) => photo != null).length}',
            onTap: _isSubmitting ? null : () => _showStep(2),
          ),
          ActionTile(
            icon: Icons.medical_information_outlined,
            title: 'Fault and estimate',
            subtitle: _faultLabels[_manualFault ??
                    (_photoConfirmed
                        ? 'flat_tire'
                        : _suggestionConfirmed
                            ? _aiDiagnosis?.faultClass
                            : null)] ??
                'No fault selected',
            onTap: _isSubmitting ? null : () => _showStep(3),
          ),
          const SizedBox(height: 16),
          OnRaastaButton(
            label: 'Find Mechanics →',
            isLoading: _sending,
            onPressed: _handleFindMechanics,
          ),
        ],
      ),
    ];
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Report breakdown')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: UiMetrics.pageWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Step ${_step + 1} of ${steps.length}',
                          style: theme.textTheme.labelLarge),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: (_step + 1) / steps.length,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  // Keep text, voice, photos and the map mounted between steps.
                  child: IndexedStack(
                    index: _step,
                    sizing: StackFit.expand,
                    children: [
                      for (var index = 0; index < steps.length; index++)
                        ExcludeFocus(
                          excluding: index != _step,
                          child: TickerMode(
                            enabled: index == _step,
                            child: SingleChildScrollView(
                              key: PageStorageKey('breakdown-step-$index'),
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                              child: steps[index],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      if (_step > 0)
                        OutlinedButton(
                          onPressed:
                              _isSubmitting ? null : () => _showStep(_step - 1),
                          child: const Text('Back'),
                        ),
                      if (_step < steps.length - 1)
                        FilledButton(
                          onPressed:
                              _isSubmitting ? null : () => _showStep(_step + 1),
                          child: const Text('Continue'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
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
    final theme = Theme.of(context);
    return OnRaastaCard(
      borderColor: theme.colorScheme.primary.withValues(alpha: .45),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const IconTile(Icons.psychology_outlined),
          const SizedBox(width: 10),
          const Expanded(child: SectionHeading('AI suggestion')),
          if (confirmed)
            Icon(Icons.check_circle_outline,
                color: theme.colorScheme.primary, semanticLabel: 'Confirmed'),
        ]),
        const SizedBox(height: 12),
        Text(label, style: theme.textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text('Model score ${(diagnosis.confidence * 100).toStringAsFixed(0)}%',
            style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Text('A mechanic can confirm the cause.',
            style: theme.textTheme.bodySmall),
        const Divider(height: 24),
        Text(
            'Indicative estimate: PKR ${diagnosis.costMin} – ${diagnosis.costMax}. Your mechanic sets the quote.',
            style: theme.textTheme.bodyMedium),
        const SizedBox(height: 4),
        Text('Skill needed: ${diagnosis.skillRequired}',
            style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: onToggle,
          icon: Icon(confirmed ? Icons.undo_rounded : Icons.check_rounded),
          label: Text(
              confirmed ? 'Remove confirmed suggestion' : 'Confirm suggestion'),
        ),
      ]),
    );
  }
}

class _FilledPhotoSlot extends StatelessWidget {
  final File file;
  final VoidCallback onRemove;
  final VoidCallback? onRetake;
  final VoidCallback? onReplace;
  final List<LocalTyreFinding> findings;
  const _FilledPhotoSlot(
      {required this.file,
      required this.onRemove,
      required this.onRetake,
      required this.onReplace,
      required this.findings});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTap: () => showDialog<void>(
                context: context,
                builder: (dialog) => AlertDialog(
                      title: const Text('Photo preview'),
                      content: findings.isEmpty
                          ? Image.file(file,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) =>
                                  const Text('Photo preview unavailable.'))
                          : SizedBox(
                              width: 400,
                              child: AspectRatio(
                                aspectRatio: findings.first.aspectRatio,
                                child: Stack(fit: StackFit.expand, children: [
                                  Image.file(file,
                                      fit: BoxFit.fill,
                                      errorBuilder: (_, __, ___) => const Text(
                                          'Photo preview unavailable.')),
                                  CustomPaint(painter: _TyreBoxes(findings)),
                                ]),
                              ),
                            ),
                      actions: [
                        if (onRetake != null)
                          TextButton(
                              onPressed: () {
                                Navigator.pop(dialog);
                                onRetake!();
                              },
                              child: const Text('Retake')),
                        if (onReplace != null)
                          TextButton(
                              onPressed: () {
                                Navigator.pop(dialog);
                                onReplace!();
                              },
                              child: const Text('Replace')),
                        TextButton(
                            onPressed: () => Navigator.pop(dialog),
                            child: const Text('Close'))
                      ],
                    )),
            child: Image.file(file,
                fit: BoxFit.cover,
                semanticLabel: 'Selected breakdown photo',
                errorBuilder: (_, __, ___) =>
                    const Icon(Icons.broken_image_outlined)),
          ),
          if (findings.isNotEmpty)
            const Positioned(
              left: 6,
              bottom: 6,
              child: CircleAvatar(
                radius: 12,
                child: Icon(Icons.center_focus_strong,
                    size: 15, semanticLabel: 'Flat tyre suggestion'),
              ),
            ),
          Positioned(
            top: 4,
            right: 4,
            child: IconButton.filledTonal(
              onPressed: onRemove,
              tooltip: 'Remove selected photo',
              icon: const Icon(Icons.close, size: 16),
            ),
          ),
        ],
      ),
    );
  }
}

class _TyreBoxes extends CustomPainter {
  const _TyreBoxes(this.findings);

  final List<LocalTyreFinding> findings;

  @override
  void paint(Canvas canvas, Size size) {
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = const Color(0xFFFBBF24);
    for (final finding in findings) {
      final box = finding.box;
      canvas.drawRect(
        Rect.fromLTRB(box.left * size.width, box.top * size.height,
            box.right * size.width, box.bottom * size.height),
        border,
      );
    }
  }

  @override
  bool shouldRepaint(_TyreBoxes oldDelegate) =>
      oldDelegate.findings != findings;
}

class _EmptyPhotoSlot extends StatelessWidget {
  final VoidCallback onTap;
  const _EmptyPhotoSlot({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          border: Border.all(
              color: colors.outlineVariant, style: BorderStyle.solid),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_photo_alternate_outlined,
                color: colors.onSurfaceVariant, size: 24),
            const SizedBox(height: 4),
            Text(
              'Add',
              style: TextStyle(
                color: colors.onSurfaceVariant,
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
