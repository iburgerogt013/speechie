import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/providers.dart';
import '../../domain/models/recording.dart';
import '../../domain/services/speaker_name_sync.dart';
import '../../l10n/app_localizations.dart';
import '../../services/audio/audio_recorder_service.dart';

class RecorderScreen extends ConsumerStatefulWidget {
  const RecorderScreen({super.key, required this.onRecordingCreated});

  final ValueChanged<String> onRecordingCreated;

  @override
  ConsumerState<RecorderScreen> createState() => _RecorderScreenState();
}

class _RecorderScreenState extends ConsumerState<RecorderScreen> {
  final _recorder = LocalAudioRecorderService();
  final _titleController = TextEditingController();

  RecordingSource _source = RecordingSource.microphone;
  bool _diarizationEnabled = true;
  bool _isRecording = false;
  bool _isPaused = false;
  bool _isProcessing = false;
  int _elapsedMs = 0;
  Timer? _timer;
  String? _errorMessage;

  bool get _isDesktop =>
      Platform.isLinux || Platform.isMacOS || Platform.isWindows;

  @override
  void dispose() {
    _timer?.cancel();
    _titleController.dispose();
    _recorder.dispose();
    super.dispose();
  }

  Future<void> _startRecording() async {
    setState(() => _errorMessage = null);
    try {
      final permitted = await _recorder.hasPermission();
      if (!permitted) {
        setState(() => _errorMessage = 'Geen microfoontoestemming verleend.');
        return;
      }
      await _recorder.startRecording();
      setState(() {
        _isRecording = true;
        _isPaused = false;
        _elapsedMs = 0;
      });
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!_isPaused && mounted) {
          setState(() => _elapsedMs += 250);
        }
      });
    } catch (e) {
      setState(() => _errorMessage = '$e');
    }
  }

  Future<void> _togglePause() async {
    if (_isPaused) {
      await _recorder.resume();
      setState(() => _isPaused = false);
    } else {
      await _recorder.pause();
      setState(() => _isPaused = true);
    }
  }

  Future<void> _stopAndProcess() async {
    _timer?.cancel();
    setState(() {
      _isRecording = false;
      _isPaused = false;
      _isProcessing = true;
    });

    try {
      final path = await _recorder.stop();
      if (path == null) {
        setState(() => _isProcessing = false);
        return;
      }
      await _ingestFile(
        path: path,
        source: _source,
        fallbackDurationMs: _elapsedMs,
      );
    } catch (e) {
      setState(() {
        _isProcessing = false;
        _errorMessage = '$e';
      });
    }
  }

  Future<void> _cancelRecording() async {
    _timer?.cancel();
    await _recorder.cancel();
    setState(() {
      _isRecording = false;
      _isPaused = false;
      _elapsedMs = 0;
    });
  }

  Future<void> _importFile() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['wav', 'mp3', 'm4a', 'ogg', 'flac', 'mp4', 'webm'],
    );
    final path = picked.isNotEmpty ? picked.first.path : null;
    if (path == null) return;

    setState(() => _isProcessing = true);
    await _ingestFile(
      path: path,
      source: RecordingSource.importedFile,
      fallbackDurationMs: 0,
    );
  }

  Future<void> _ingestFile({
    required String path,
    required RecordingSource source,
    required int fallbackDurationMs,
  }) async {
    final l10n = AppLocalizations.of(context)!;
    final pipeline = ref.read(aiPipelineProvider);
    final repo = ref.read(recordingRepositoryProvider);

    final now = DateTime.now();
    final defaultTitle = _titleController.text.trim().isNotEmpty
        ? _titleController.text.trim()
        : (source == RecordingSource.importedFile
            ? p.basenameWithoutExtension(path)
            : 'Opname ${now.day}-${now.month} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}');

    final result = await pipeline.processAudioFile(
      filePath: path,
      title: defaultTitle,
      source: source,
      diarizationEnabled: _diarizationEnabled,
      defaultSpeakerPrefix: l10n.speakerDefaultLabel(1).replaceAll(' 1', ''),
      fallbackDurationMs: fallbackDurationMs,
    );

    await repo.saveFullRecording(
      recording: result.recording,
      speakers: result.speakers,
      segments: result.segments,
    );
    ref.read(dataRevisionProvider.notifier).bump();

    if (mounted) {
      setState(() => _isProcessing = false);
      _titleController.clear();
      widget.onRecordingCreated(result.recording.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.navRecord)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      children: [
                        TextField(
                          controller: _titleController,
                          enabled: !_isProcessing,
                          decoration: const InputDecoration(
                            labelText: 'Titel (optioneel)',
                            hintText: 'Bijv. Weekoverleg of Klantgesprek',
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (_isDesktop) ...[
                          SegmentedButton<RecordingSource>(
                            segments: [
                              ButtonSegment(
                                value: RecordingSource.microphone,
                                icon: const Icon(Icons.mic_none),
                                label: Text(l10n.recordSourceMic),
                              ),
                              ButtonSegment(
                                value: RecordingSource.desktopSystemAudio,
                                icon: const Icon(Icons.desktop_windows_outlined),
                                label: Text(l10n.recordSourceSystem),
                              ),
                            ],
                            selected: {_source},
                            onSelectionChanged: _isRecording
                                ? null
                                : (sel) => setState(() => _source = sel.first),
                          ),
                          const SizedBox(height: 16),
                        ],
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _diarizationEnabled,
                          onChanged: _isRecording
                              ? null
                              : (v) => setState(() => _diarizationEnabled = v),
                          title: Text(l10n.enableDiarization),
                          subtitle: Text(
                            l10n.enableDiarizationHint,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        const Divider(height: 28),
                        Text(
                          SpeakerNameSyncService.formatTimestamp(_elapsedMs),
                          style: theme.textTheme.headlineMedium?.copyWith(
                            fontSize: 44,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _isProcessing
                              ? l10n.statusProcessing
                              : _isRecording
                                  ? (_isPaused
                                      ? l10n.recordingPaused
                                      : l10n.recordingInProgress)
                                  : l10n.recordingReady,
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 24),
                        if (_isProcessing)
                          const CircularProgressIndicator()
                        else if (!_isRecording)
                          FilledButton.icon(
                            onPressed: _startRecording,
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 28,
                                vertical: 16,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(30),
                              ),
                            ),
                            icon: const Icon(Icons.mic),
                            label: Text(l10n.actionRecord),
                          )
                        else
                          Wrap(
                            spacing: 12,
                            runSpacing: 10,
                            alignment: WrapAlignment.center,
                            children: [
                              OutlinedButton.icon(
                                onPressed: _togglePause,
                                icon: Icon(
                                  _isPaused ? Icons.play_arrow : Icons.pause,
                                ),
                                label: Text(_isPaused ? 'Hervatten' : 'Pauzeren'),
                              ),
                              FilledButton.icon(
                                onPressed: _stopAndProcess,
                                icon: const Icon(Icons.stop),
                                label: Text(l10n.stopAndProcess),
                              ),
                              TextButton(
                                onPressed: _cancelRecording,
                                child: Text(l10n.cancel),
                              ),
                            ],
                          ),
                        if (_errorMessage != null) ...[
                          const SizedBox(height: 14),
                          Text(
                            _errorMessage!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.error,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: ListTile(
                    leading: Icon(
                      Icons.file_upload_outlined,
                      color: theme.colorScheme.primary,
                    ),
                    title: Text(l10n.actionImport),
                    subtitle: const Text(
                      'WAV, MP3, M4A, OGG, FLAC, MP4 — blijft 100% op dit apparaat',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _isProcessing ? null : _importFile,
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
