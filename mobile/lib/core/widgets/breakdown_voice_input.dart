import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/breakdown_speech_service.dart';

class BreakdownVoiceInput extends StatefulWidget {
  const BreakdownVoiceInput({
    super.key,
    required this.description,
    required this.onAccepted,
    required this.enabled,
    this.speech,
  });

  final Widget description;
  final bool Function(String) onAccepted;
  final bool enabled;
  final BreakdownSpeechService? speech;

  @override
  State<BreakdownVoiceInput> createState() => _BreakdownVoiceInputState();
}

class _BreakdownVoiceInputState extends State<BreakdownVoiceInput>
    with WidgetsBindingObserver {
  late final BreakdownSpeechService _speech =
      widget.speech ?? NativeBreakdownSpeech.instance;
  bool _open = false, _preparing = false, _running = false, _listening = false;
  bool _finishing = false, _final = false;
  int _generation = 0;
  String _draft = '';
  String? _locale;
  List<SpeechLanguage> _languages = [];
  SpeechProblem? _problem;
  String? _hint;
  Timer? _timer;
  Future<void> _cleanup = Future.value();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_running && ModalRoute.isCurrentOf(context) == false) {
      _discard(rebuild: false);
    }
  }

  @override
  void didUpdateWidget(covariant BreakdownVoiceInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_open && !widget.enabled) _discard(rebuild: false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_open) return;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.inactive && _running) {
      _discard();
    }
  }

  bool _current(int generation) =>
      mounted && _open && widget.enabled && _generation == generation;

  Future<void> _prepare() async {
    final generation = ++_generation;
    setState(() {
      _open = _preparing = true;
      _problem = null;
      _hint = null;
    });
    try {
      await _cleanup;
      if (!_current(generation)) return;
      final available = await _speech.prepare();
      if (!_current(generation)) return;
      // Reuse the user's choice only if the device still offers that locale.
      setState(() {
        _languages = available;
        if (!available.any((entry) => entry.id == _locale)) {
          _locale = available.isEmpty ? null : available.first.id;
        }
        if (available.isEmpty) _problem = SpeechProblem.language;
      });
    } catch (error) {
      if (_current(generation)) {
        setState(() {
          _languages = [];
          _problem = error is SpeechProblem ? error : SpeechProblem.unavailable;
        });
      }
    } finally {
      if (_current(generation)) setState(() => _preparing = false);
    }
  }

  Future<void> _start() async {
    final locale = _locale;
    if (_running || _preparing || locale == null || !_open) return;
    final generation = ++_generation;
    setState(() {
      _running = true;
      _final = false;
      _draft = '';
      _problem = null;
      _hint = null;
    });
    await _cleanup;
    if (!_current(generation)) return;
    _timer = Timer(const Duration(seconds: 25), () => _stop(timedOut: true));
    try {
      await _speech.listen(
        locale: locale,
        onText: (words, isFinal) {
          if (!_current(generation) || !_running) return;
          setState(() {
            if (words.trim().isNotEmpty) _draft = words.trim();
            _final = _final || isFinal;
          });
          if (_finishing && _final) _review();
        },
        onListening: () {
          if (_current(generation) && _running && !_finishing) {
            setState(() => _listening = true);
          }
        },
        onDone: () {
          if (_current(generation) && _running) _waitForFinal();
        },
        onError: (error) {
          if (_current(generation) && _running) _failed(error);
        },
      );
    } catch (error) {
      if (_current(generation) && _running) {
        _failed(error is SpeechProblem ? error : SpeechProblem.failed);
      }
    }
  }

  void _failed(SpeechProblem problem) {
    _review(problem: problem);
    if (problem == SpeechProblem.denied || problem == SpeechProblem.blocked) {
      setState(() => _languages = []);
    }
    if (problem == SpeechProblem.language) {
      final english =
          _languages.where((language) => language.label == 'English');
      if (english.isNotEmpty && _locale != english.first.id) {
        setState(() {
          _locale = english.first.id;
          _hint = 'English selected. Tap Start listening to try it.';
        });
      }
    }
  }

  Future<void> _stop({bool timedOut = false}) async {
    if (!_running || _finishing) return;
    final generation = _generation;
    _waitForFinal(timedOut: timedOut);
    try {
      await _speech.stop();
    } catch (_) {
      if (_current(generation) && _running) _failed(SpeechProblem.failed);
    }
  }

  void _waitForFinal({bool timedOut = false}) {
    if (timedOut && _draft.isNotEmpty) {
      _hint = 'Listening time ended. Review the captured text below.';
    }
    if (_final) {
      _review();
      return;
    }
    if (_finishing) return;
    setState(() => _finishing = true);
    _timer?.cancel();
    // Android may deliver its final words shortly after reporting that it stopped.
    _timer = Timer(const Duration(milliseconds: 900), _review);
  }

  void _review({SpeechProblem? problem}) {
    _timer?.cancel();
    ++_generation;
    _cleanup = _release();
    setState(() {
      _running = _listening = _finishing = false;
      _problem = problem ?? (_draft.isEmpty ? SpeechProblem.timeout : null);
      if (_draft.isNotEmpty && !_final) {
        _hint ??= 'Review the captured words before adding them.';
      }
    });
  }

  Future<void> _release() async {
    try {
      await _speech.cancel();
    } catch (_) {
      // Closing the preview always invalidates native callbacks.
    }
  }

  void _discard({bool rebuild = true}) {
    ++_generation;
    _timer?.cancel();
    if (_running || _preparing) _cleanup = _release();
    _open = _preparing = _running = _listening = _finishing = _final = false;
    _draft = '';
    _problem = null;
    _hint = null;
    if (rebuild && mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _discard(rebuild: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: widget.description),
              IconButton(
                tooltip: _running ? 'Stop listening' : 'Voice input',
                onPressed: !widget.enabled || _preparing || _finishing
                    ? null
                    : _running
                        ? _stop
                        : _open
                            ? _discard
                            : _prepare,
                icon: Icon(_running ? Icons.stop_circle_outlined : Icons.mic),
                color: _listening
                    ? Theme.of(context).colorScheme.error
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ],
          ),
          if (_open) ...[
            Divider(color: Theme.of(context).colorScheme.outlineVariant),
            if (_languages.isNotEmpty)
              DropdownButton<String>(
                hint: const Text('Speech language'),
                value: _languages.any((item) => item.id == _locale)
                    ? _locale
                    : null,
                dropdownColor: Theme.of(context).colorScheme.surfaceContainer,
                style:
                    TextStyle(color: Theme.of(context).colorScheme.onSurface),
                items: [
                  for (final language in _languages)
                    DropdownMenuItem(
                        value: language.id, child: Text(language.label)),
                ],
                onChanged: _running || _preparing
                    ? null
                    : (value) {
                        setState(() {
                          _locale = value;
                          _problem = null;
                          _hint = null;
                        });
                      },
              ),
            if (_languages.length == 1 && _languages.single.label == 'English')
              Text('Urdu is unavailable through this device’s speech service.',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
            if (_preparing || _running)
              Semantics(
                liveRegion: true,
                child: Text(
                  _preparing
                      ? 'Checking speech recognition…'
                      : _finishing
                          ? 'Finishing transcription…'
                          : _listening
                              ? 'Listening…'
                              : 'Starting microphone…',
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
            if (_problem case final problem?)
              Semantics(
                liveRegion: true,
                child: Text(problem.message,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
            if (_hint case final hint?)
              Text(hint,
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
            if (_draft.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_draft,
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurface)),
              ),
            Wrap(
              spacing: 8,
              children: [
                if (_running && !_finishing)
                  TextButton(
                      onPressed: _stop, child: const Text('Stop listening')),
                if (!_running && !_preparing && _languages.isNotEmpty)
                  TextButton(
                      onPressed: _start,
                      child: Text(
                          _draft.isEmpty ? 'Start listening' : 'Listen again')),
                if (!_running && !_preparing && _languages.isEmpty)
                  TextButton(
                      onPressed: _prepare,
                      child: const Text('Retry voice input')),
                if (_problem == SpeechProblem.blocked)
                  TextButton(
                      onPressed: _speech.openSettings,
                      child: const Text('Open Settings')),
                if (!_running && _draft.isNotEmpty)
                  TextButton(
                    onPressed: () {
                      if (widget.onAccepted(_draft)) _discard();
                    },
                    child: const Text('Add to description'),
                  ),
                TextButton(
                    onPressed: _discard,
                    child: const Text('Cancel voice input')),
              ],
            ),
          ],
        ],
      );
}
