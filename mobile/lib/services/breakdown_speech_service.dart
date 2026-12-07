import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart';

enum SpeechProblem implements Exception {
  denied(
      'Allow microphone access to use voice input, or type your description.'),
  blocked(
      'Microphone access is blocked. Enable it in Settings to use voice input.'),
  unavailable(
      'On-device speech recognition is unavailable. Check Android’s speech settings or type your description.'),
  language(
      'This speech language is unavailable on your device. Check your offline language packs.'),
  network(
      'The speech service reported a connection problem. Try again or type your description.'),
  timeout(
      'No speech was recognized. Try a short phrase or type your description.'),
  failed('Speech recognition stopped. Try again or type your description.');

  const SpeechProblem(this.message);
  final String message;
}

typedef SpeechLanguage = ({String id, String label});

List<SpeechLanguage> breakdownSpeechLanguages(Iterable<String> localeIds) {
  const languages = {'en': 'English', 'ur': 'Urdu'};
  String normalized(String id) => id.replaceAll('_', '-').toLowerCase();
  final ids = localeIds.toList();
  return [
    for (final entry in languages.entries)
      if (ids
              .where((id) => normalized(id).split('-').first == entry.key)
              .toList()
          case final available when available.isNotEmpty)
        (
          id: available.firstWhere((id) => normalized(id) == '${entry.key}-pk',
              orElse: () => available.first),
          label: entry.value
        ),
  ];
}

abstract interface class BreakdownSpeechService {
  Future<List<SpeechLanguage>> prepare();
  Future<void> listen({
    required String locale,
    required void Function(String words, bool isFinal) onText,
    required VoidCallback onListening,
    required VoidCallback onDone,
    required ValueChanged<SpeechProblem> onError,
  });
  Future<void> stop();
  Future<void> cancel();
  Future<bool> openSettings();
}

class NativeBreakdownSpeech implements BreakdownSpeechService {
  NativeBreakdownSpeech._();
  static final instance = NativeBreakdownSpeech._();
  static const _channel = MethodChannel('onraasta/speech');
  final SpeechToText _speech = SpeechToText();
  VoidCallback? _listening;
  VoidCallback? _done;
  ValueChanged<SpeechProblem>? _error;
  int _generation = 0;

  Future<bool> _onDeviceAvailable() async =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      await _channel.invokeMethod<bool>('onDeviceAvailable') == true;

  @override
  Future<List<SpeechLanguage>> prepare() async {
    // The plugin may fall back to the default service on Android without an
    // on-device recognizer. Gate voice input before enabling microphone access.
    final generation = ++_generation;
    final available = await _onDeviceAvailable();
    if (generation != _generation) return [];
    if (!available) throw SpeechProblem.unavailable;
    final permission = await Permission.microphone.request();
    if (generation != _generation) return [];
    if (permission.isPermanentlyDenied || permission.isRestricted) {
      throw SpeechProblem.blocked;
    }
    if (!permission.isGranted) throw SpeechProblem.denied;
    final ready = await _speech.initialize(
      options: [SpeechToText.androidNoBluetooth],
      onStatus: (status) {
        if (status == SpeechToText.listeningStatus) _listening?.call();
        if (status == SpeechToText.doneStatus) _done?.call();
      },
      onError: (error) => _error?.call(_problem(error.errorMsg)),
    ).timeout(const Duration(seconds: 5));
    if (generation != _generation) return [];
    if (!ready) throw SpeechProblem.unavailable;
    // The plugin's newer Android locale query reports downloadable packs. On
    // Android 13+ prefer the OS list of installed on-device speech packs.
    final installed = await _channel
        .invokeListMethod<String>('installedLanguages')
        .timeout(const Duration(seconds: 5));
    if (generation != _generation) return [];
    final ids = installed ??
        (await _speech.locales().timeout(const Duration(seconds: 5)))
            .map((locale) => locale.localeId);
    final languages = breakdownSpeechLanguages(ids);
    if (languages.isEmpty) throw SpeechProblem.language;
    return languages;
  }

  static SpeechProblem _problem(String error) => switch (error) {
        'error_permission' ||
        'error_insufficient_permissions' =>
          SpeechProblem.denied,
        'error_speech_timeout' || 'error_no_match' => SpeechProblem.timeout,
        'error_language_not_supported' ||
        'error_language_unavailable' =>
          SpeechProblem.language,
        'error_network' ||
        'error_network_timeout' ||
        'error_server' ||
        'error_server_disconnected' =>
          SpeechProblem.network,
        _ => SpeechProblem.failed,
      };

  @override
  Future<void> listen({
    required String locale,
    required void Function(String words, bool isFinal) onText,
    required VoidCallback onListening,
    required VoidCallback onDone,
    required ValueChanged<SpeechProblem> onError,
  }) async {
    final generation = ++_generation;
    final available = await _onDeviceAvailable();
    if (generation != _generation) return;
    if (!available) throw SpeechProblem.unavailable;
    final permission = await Permission.microphone.status;
    if (generation != _generation) return;
    if (permission.isPermanentlyDenied || permission.isRestricted) {
      throw SpeechProblem.blocked;
    }
    if (!permission.isGranted) throw SpeechProblem.denied;
    _listening = onListening;
    _done = onDone;
    _error = onError;
    await _speech.listen(
      localeId: locale,
      pauseFor: const Duration(seconds: 4),
      onResult: (result) {
        if (generation == _generation) {
          onText(result.recognizedWords, result.finalResult);
        }
      },
      listenOptions: SpeechListenOptions(
        onDevice: true,
        partialResults: true,
        listenMode: ListenMode.dictation,
      ),
    );
  }

  @override
  Future<void> stop() => _speech.stop();

  @override
  Future<void> cancel() async {
    ++_generation;
    _listening = _done = null;
    _error = null;
    await _speech.cancel();
  }

  @override
  Future<bool> openSettings() => openAppSettings();
}
