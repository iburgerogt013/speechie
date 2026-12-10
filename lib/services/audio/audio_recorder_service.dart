import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

/// Cross-platform local audio recorder capturing 16 kHz mono WAV suitable for
/// direct whisper.cpp and sherpa-onnx processing without transcoding.
class LocalAudioRecorderService {
  LocalAudioRecorderService() : _recorder = AudioRecorder();

  final AudioRecorder _recorder;
  final _uuid = const Uuid();
  String? _activePath;

  Future<bool> hasPermission() => _recorder.hasPermission();

  Future<String> startRecording() async {
    final supportDir = await getApplicationSupportDirectory();
    final audioDir = Directory(p.join(supportDir.path, 'recordings'));
    await audioDir.create(recursive: true);

    final filePath = p.join(audioDir.path, 'rec_${_uuid.v4()}.wav');
    _activePath = filePath;

    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
      ),
      path: filePath,
    );
    return filePath;
  }

  Future<void> pause() => _recorder.pause();

  Future<void> resume() => _recorder.resume();

  Future<String?> stop() async {
    final path = await _recorder.stop();
    final result = path ?? _activePath;
    _activePath = null;
    return result;
  }

  Future<void> cancel() async {
    await _recorder.cancel();
    if (_activePath != null) {
      final f = File(_activePath!);
      if (await f.exists()) {
        try {
          await f.delete();
        } catch (_) {}
      }
      _activePath = null;
    }
  }

  Future<void> dispose() => _recorder.dispose();
}
