import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../app/widgets/modern_ui.dart';
import '../../domain/models/recording.dart';
import '../../domain/services/speaker_name_sync.dart';
import '../../l10n/app_localizations.dart';
import '../../services/audio/audio_recorder_service.dart';
import '../../services/audio/desktop_loopback_service.dart';
import '../../services/pipeline/live_transcription_service.dart';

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
  bool _includeMicWithSystem = true;
  bool _diarizationEnabled = true;
  bool _isRecording = false;
  bool _isPaused = false;
  bool _isProcessing = false;
  int _elapsedMs = 0;
  int _waveTick = 0;
  Timer? _timer;
  String? _errorMessage;

  DesktopAudioCapabilities? _desktopCaps;
  LiveTranscriptionService? _liveService;
  StreamSubscription<List<LiveTranscriptSegment>>? _liveSub;
  List<LiveTranscriptSegment> _liveSegments = const [];

  bool get _isDesktop =>
      Platform.isLinux || Platform.isMacOS || Platform.isWindows;

  @override
  void initState() {
    super.initState();
    if (_isDesktop) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _probeDesktopAudio());
    }
  }

  Future<void> _probeDesktopAudio() async {
    final caps =
        await ref.read(desktopLoopbackServiceProvider).probeCapabilities();
    if (mounted) {
      setState(() => _desktopCaps = caps);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _liveSub?.cancel();
    _liveService?.dispose();
    _titleController.dispose();
    _recorder.dispose();
    super.dispose();
  }

  Future<void> _startLivePreviewIfEnabled(String growingWavPath) async {
    final settings = ref.read(appSettingsProvider);
    if (!settings.liveTranscription) return;

    final installed =
        await ref.read(recordingRepositoryProvider).listInstalledModelPaths();
    final pipeline = ref.read(aiPipelineProvider);

    await _liveSub?.cancel();
    await _liveService?.dispose();

    final service = LiveTranscriptionService(
      transcriber: (chunk) => pipeline.transcribeLiveChunk(
        chunk,
        installedModelPaths: installed,
        useGpu: settings.gpuAcceleration,
      ),
    );
    _liveService = service;
    _liveSub = service.segmentsStream.listen((segs) {
      if (mounted) {
        setState(() => _liveSegments = segs);
      }
    });
    await service.start(growingWavPath);
  }

  Future<void> _startRecording() async {
    setState(() {
      _errorMessage = null;
      _liveSegments = const [];
    });

    final androidPlatform = ref.read(androidPlatformServiceProvider);
    final desktopLoopback = ref.read(desktopLoopbackServiceProvider);
    final title = _titleController.text.trim().isNotEmpty
        ? _titleController.text.trim()
        : 'Speechie Opname';

    try {
      String? activeWavPath;
      if (_isDesktop && _source == RecordingSource.desktopSystemAudio) {
        await desktopLoopback.startCapture(
          includeMicrophone: _includeMicWithSystem,
        );
        activeWavPath = desktopLoopback.activeLiveAudioPath;
      } else {
        final permitted = await _recorder.hasPermission();
        if (!permitted) {
          setState(() => _errorMessage = 'Geen microfoontoestemming verleend.');
          return;
        }
        if (androidPlatform.isSupported) {
          await androidPlatform.startForegroundRecording(title: title);
        }
        activeWavPath = await _recorder.startRecording();
      }

      setState(() {
        _isRecording = true;
        _isPaused = false;
        _elapsedMs = 0;
        _waveTick = 0;
      });

      if (activeWavPath != null) {
        await _startLivePreviewIfEnabled(activeWavPath);
      }

      _timer?.cancel();
      _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!_isPaused && mounted) {
          setState(() {
            _elapsedMs += 250;
            _waveTick++;
          });
          if (androidPlatform.isSupported && _elapsedMs % 1000 == 0) {
            androidPlatform.updateForegroundRecording(
              title: title,
              elapsedMs: _elapsedMs,
              isPaused: _isPaused,
            );
          }
        }
      });
    } catch (e) {
      if (androidPlatform.isSupported) {
        await androidPlatform.stopForegroundRecording();
      }
      setState(() => _errorMessage = '$e');
    }
  }

  Future<void> _togglePause() async {
    final androidPlatform = ref.read(androidPlatformServiceProvider);
    if (_source == RecordingSource.desktopSystemAudio) {
      return;
    }

    if (_isPaused) {
      await _recorder.resume();
      _liveService?.resume();
      setState(() => _isPaused = false);
    } else {
      await _recorder.pause();
      _liveService?.pause();
      setState(() => _isPaused = true);
    }

    if (androidPlatform.isSupported) {
      await androidPlatform.updateForegroundRecording(
        elapsedMs: _elapsedMs,
        isPaused: _isPaused,
      );
    }
  }

  Future<void> _stopAndProcess() async {
    _timer?.cancel();
    setState(() {
      _isRecording = false;
      _isPaused = false;
      _isProcessing = true;
    });

    final androidPlatform = ref.read(androidPlatformServiceProvider);
    final desktopLoopback = ref.read(desktopLoopbackServiceProvider);

    try {
      if (_liveService != null) {
        await _liveService!.stop(flushRemaining: false);
        await _liveSub?.cancel();
        await _liveService!.dispose();
        _liveService = null;
        _liveSub = null;
      }

      String? path;
      if (_isDesktop && _source == RecordingSource.desktopSystemAudio) {
        path = await desktopLoopback.stopCapture();
      } else {
        path = await _recorder.stop();
        if (androidPlatform.isSupported) {
          await androidPlatform.stopForegroundRecording();
        }
      }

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
      if (androidPlatform.isSupported) {
        await androidPlatform.stopForegroundRecording();
      }
      setState(() {
        _isProcessing = false;
        _errorMessage = '$e';
      });
    }
  }

  Future<void> _cancelRecording() async {
    _timer?.cancel();
    await _liveSub?.cancel();
    await _liveService?.dispose();
    _liveService = null;
    _liveSub = null;

    final androidPlatform = ref.read(androidPlatformServiceProvider);
    final desktopLoopback = ref.read(desktopLoopbackServiceProvider);

    if (_isDesktop && _source == RecordingSource.desktopSystemAudio) {
      await desktopLoopback.cancelCapture();
    } else {
      await _recorder.cancel();
      if (androidPlatform.isSupported) {
        await androidPlatform.stopForegroundRecording();
      }
    }

    setState(() {
      _isRecording = false;
      _isPaused = false;
      _elapsedMs = 0;
      _liveSegments = const [];
    });
  }

  Future<void> _importFile() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const [
        'wav',
        'mp3',
        'm4a',
        'ogg',
        'flac',
        'mp4',
        'webm',
        'opus',
        'aac',
      ],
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
    final settings = ref.read(appSettingsProvider);
    final installed = await repo.listInstalledModelPaths();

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
      installedModelPaths: installed,
      useGpu: settings.gpuAcceleration,
    );

    await repo.saveFullRecording(
      recording: result.recording,
      speakers: result.speakers,
      segments: result.segments,
    );
    ref.read(dataRevisionProvider.notifier).bump();

    if (mounted) {
      setState(() {
        _isProcessing = false;
        _liveSegments = const [];
      });
      _titleController.clear();
      widget.onRecordingCreated(result.recording.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final c = SpeechieColors.of(context);
    final theme = Theme.of(context);
    final settings = ref.watch(appSettingsProvider);

    final statusColor = _isProcessing
        ? c.accent
        : _isRecording
            ? (_isPaused ? c.warning : c.danger)
            : c.success;
    final statusBg = _isProcessing
        ? c.accentSoft
        : _isRecording
            ? (_isPaused ? c.warningSoft : c.dangerSoft)
            : c.successSoft;
    final statusLabel = _isProcessing
        ? l10n.statusProcessing
        : _isRecording
            ? (_isPaused ? l10n.recordingPaused : l10n.recordingInProgress)
            : l10n.recordingReady;

    return Scaffold(
      backgroundColor: c.canvas,
      body: Column(
        children: [
          SpeechiePageHeader(
            title: l10n.navRecord,
            subtitle: 'Neem spraak of systeemgeluid op — 100% lokaal verwerkt',
            trailing: SpeechiePill(
              label: 'Lokaal',
              dotColor: c.success,
              foregroundColor: c.success,
              backgroundColor: c.successSoft,
              borderColor: c.success.withValues(alpha: 0.25),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Hero Studio Card
                      SpeechieSurface(
                        elevated: true,
                        radius: 18,
                        borderColor: _isRecording && !_isPaused
                            ? c.danger.withValues(alpha: 0.45)
                            : c.border,
                        padding: const EdgeInsets.fromLTRB(28, 28, 28, 26),
                        child: Column(
                          children: [
                            SpeechiePill(
                              label: statusLabel,
                              dotColor: statusColor,
                              foregroundColor: statusColor,
                              backgroundColor: statusBg,
                              borderColor: statusColor.withValues(alpha: 0.28),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              SpeakerNameSyncService.formatTimestamp(_elapsedMs),
                              style: TextStyle(
                                fontSize: 52,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -1.5,
                                color: c.inkPrimary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            const SizedBox(height: 14),
                            _AudioWaveformVisualizer(
                              active: _isRecording && !_isPaused,
                              paused: _isPaused,
                              tick: _waveTick,
                            ),
                            const SizedBox(height: 24),
                            if (_isProcessing)
                              Column(
                                children: [
                                  const SizedBox(
                                    width: 28,
                                    height: 28,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.6,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    'Audio transcriberen op dit apparaat…',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              )
                            else if (!_isRecording)
                              FilledButton.icon(
                                onPressed: _startRecording,
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 28,
                                    vertical: 15,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                                icon: const Icon(Icons.mic_rounded, size: 20),
                                label: Text(l10n.actionRecord),
                              )
                            else
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                alignment: WrapAlignment.center,
                                children: [
                                  if (_source == RecordingSource.microphone)
                                    OutlinedButton.icon(
                                      onPressed: _togglePause,
                                      icon: Icon(
                                        _isPaused
                                            ? Icons.play_arrow_rounded
                                            : Icons.pause_rounded,
                                        size: 18,
                                      ),
                                      label: Text(
                                        _isPaused ? 'Hervatten' : 'Pauzeren',
                                      ),
                                    ),
                                  FilledButton.icon(
                                    onPressed: _stopAndProcess,
                                    style: FilledButton.styleFrom(
                                      backgroundColor: c.danger,
                                      foregroundColor: Colors.white,
                                    ),
                                    icon: const Icon(Icons.stop_rounded, size: 18),
                                    label: Text(l10n.stopAndProcess),
                                  ),
                                  TextButton(
                                    onPressed: _cancelRecording,
                                    child: Text(l10n.cancel),
                                  ),
                                ],
                              ),
                            if (_isRecording && settings.liveTranscription) ...[
                              const SizedBox(height: 22),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: c.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: c.border),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(
                                          Icons.subtitles_outlined,
                                          size: 15,
                                          color: c.accent,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          'Live-preview (eindpas met sprekerherkenning na stoppen)',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                            color: c.inkSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      _liveSegments.isEmpty
                                          ? 'Luisteren…'
                                          : _liveSegments
                                              .map((s) => s.text)
                                              .join(' '),
                                      style: theme.textTheme.bodyMedium,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            if (_errorMessage != null) ...[
                              const SizedBox(height: 14),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: c.dangerSoft,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: c.danger.withValues(alpha: 0.3),
                                  ),
                                ),
                                child: Text(
                                  _errorMessage!,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: c.danger,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),

                      const SizedBox(height: 18),
                      const SpeechieSectionHeader(title: 'Opname-instellingen'),

                      // Options Card
                      SpeechieSurface(
                        radius: 14,
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              controller: _titleController,
                              enabled: !_isProcessing,
                              decoration: const InputDecoration(
                                labelText: 'Titel (optioneel)',
                                hintText: 'Bijv. Weekoverleg of Klantgesprek',
                                prefixIcon: Icon(Icons.title_rounded, size: 18),
                              ),
                            ),
                            if (_isDesktop) ...[
                              const SizedBox(height: 16),
                              Row(
                                children: [
                                  Expanded(
                                    child: _SourceOptionTile(
                                      icon: Icons.mic_none_rounded,
                                      label: l10n.recordSourceMic,
                                      selected:
                                          _source == RecordingSource.microphone,
                                      disabled: _isRecording,
                                      onTap: () => setState(
                                        () =>
                                            _source = RecordingSource.microphone,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _SourceOptionTile(
                                      icon: Icons.desktop_windows_outlined,
                                      label: l10n.recordSourceSystem,
                                      selected: _source ==
                                          RecordingSource.desktopSystemAudio,
                                      disabled: _isRecording,
                                      onTap: () => setState(
                                        () => _source =
                                            RecordingSource.desktopSystemAudio,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (_source ==
                                  RecordingSource.desktopSystemAudio) ...[
                                const SizedBox(height: 10),
                                if (_desktopCaps != null)
                                  Text(
                                    _desktopCaps!.description,
                                    style: theme.textTheme.bodySmall,
                                  ),
                                SwitchListTile(
                                  contentPadding: EdgeInsets.zero,
                                  value: _includeMicWithSystem,
                                  onChanged: _isRecording
                                      ? null
                                      : (v) => setState(
                                            () => _includeMicWithSystem = v,
                                          ),
                                  title: const Text('Ook microfoon meenemen'),
                                  subtitle: Text(
                                    'Mixt jouw eigen stem en het systeemgeluid lokaal samen.',
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                              ],
                            ],
                            const SizedBox(height: 8),
                            Divider(height: 1, color: c.border),
                            SwitchListTile(
                              contentPadding: const EdgeInsets.only(top: 6),
                              value: _diarizationEnabled,
                              onChanged: _isRecording
                                  ? null
                                  : (v) => setState(
                                        () => _diarizationEnabled = v,
                                      ),
                              title: Text(l10n.enableDiarization),
                              subtitle: Text(
                                l10n.enableDiarizationHint,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 14),

                      // Import existing audio card
                      InkWell(
                        onTap: _isProcessing ? null : _importFile,
                        borderRadius: BorderRadius.circular(14),
                        child: SpeechieSurface(
                          radius: 14,
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              SpeechieIconBox(
                                icon: Icons.file_upload_outlined,
                                color: c.accent,
                                backgroundColor: c.accentSoft,
                                size: 40,
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      l10n.actionImport,
                                      style: theme.textTheme.titleMedium,
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'WAV, MP3, M4A, OGG, FLAC, MP4 — blijft 100% op dit apparaat',
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: c.inkMuted,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceOptionTile extends StatelessWidget {
  const _SourceOptionTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.disabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = SpeechieColors.of(context);
    return InkWell(
      onTap: disabled ? null : onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: selected ? c.accentSoft : c.surfaceSubtle,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? c.accent.withValues(alpha: 0.6) : c.border,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: selected ? c.accent : c.inkSecondary),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? c.accent : c.inkPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AudioWaveformVisualizer extends StatelessWidget {
  const _AudioWaveformVisualizer({
    required this.active,
    required this.paused,
    required this.tick,
  });

  final bool active;
  final bool paused;
  final int tick;

  @override
  Widget build(BuildContext context) {
    final c = SpeechieColors.of(context);
    const barCount = 24;
    final barColor = active
        ? c.danger
        : (paused ? c.warning : c.borderStrong);

    return SizedBox(
      height: 36,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: List.generate(barCount, (i) {
          final centerWeight = 1.0 - ((i - (barCount - 1) / 2).abs() / (barCount / 2));
          final double height;
          if (active) {
            final wave = (math.sin(tick * 0.85 + i * 0.55) + 1) * 0.5;
            height = 6 + (26 * (0.25 + 0.75 * wave) * (0.45 + 0.55 * centerWeight));
          } else {
            height = 5 + (10 * centerWeight);
          }

          return AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 3.5,
            height: height,
            margin: const EdgeInsets.symmetric(horizontal: 2.5),
            decoration: BoxDecoration(
              color: barColor.withValues(alpha: active ? 0.85 : 0.45),
              borderRadius: BorderRadius.circular(999),
            ),
          );
        }),
      ),
    );
  }
}
