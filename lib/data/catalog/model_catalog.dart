import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/models/recording.dart';

/// Curated catalog of permissively licensed (MIT / Apache-2.0) on-device AI
/// models across three hardware-aware profiles.
class ModelCatalog {
  static const List<LocalModelSpec> defaultModels = [
    // --- Whisper ASR ---
    LocalModelSpec(
      id: 'whisper-small-q5_1',
      name: 'Whisper Small (Q5_1)',
      kind: ModelKind.whisperAsr,
      profile: ModelProfileTier.light,
      fileName: 'ggml-small-q5_1.bin',
      sizeBytes: 190 * 1024 * 1024,
      downloadUrl:
          'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin',
      sha256: 'verify-on-import',
      license: 'MIT',
    ),
    LocalModelSpec(
      id: 'whisper-large-v3-turbo-q5_0',
      name: 'Whisper Large v3 Turbo (Q5_0)',
      kind: ModelKind.whisperAsr,
      profile: ModelProfileTier.balanced,
      fileName: 'ggml-large-v3-turbo-q5_0.bin',
      sizeBytes: 574 * 1024 * 1024,
      downloadUrl:
          'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin',
      sha256: 'verify-on-import',
      license: 'MIT',
    ),
    LocalModelSpec(
      id: 'whisper-large-v3-turbo-q8_0',
      name: 'Whisper Large v3 Turbo (Q8_0)',
      kind: ModelKind.whisperAsr,
      profile: ModelProfileTier.highQuality,
      fileName: 'ggml-large-v3-turbo-q8_0.bin',
      sizeBytes: 874 * 1024 * 1024,
      downloadUrl:
          'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q8_0.bin',
      sha256: 'verify-on-import',
      license: 'MIT',
    ),

    // --- Sherpa-ONNX Diarization (shared across all profiles) ---
    LocalModelSpec(
      id: 'sherpa-pyannote-seg-3.0',
      name: 'Pyannote Segmentation 3.0 (ONNX)',
      kind: ModelKind.diarizationSegmentation,
      profile: ModelProfileTier.light,
      fileName: 'pyannote-segmentation-3-0.int8.onnx',
      sizeBytes: 6 * 1024 * 1024,
      downloadUrl:
          'https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-segmentation-models/sherpa-onnx-pyannote-segmentation-3-0.tar.bz2',
      sha256: 'verify-on-import',
      license: 'MIT',
    ),
    LocalModelSpec(
      id: 'sherpa-3dspeaker-embed',
      name: '3D-Speaker Embeddings (ONNX)',
      kind: ModelKind.diarizationEmbedding,
      profile: ModelProfileTier.light,
      fileName: '3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx',
      sizeBytes: 38 * 1024 * 1024,
      downloadUrl:
          'https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx',
      sha256: 'verify-on-import',
      license: 'Apache-2.0',
    ),

    // --- Local LLMs (GGUF) ---
    LocalModelSpec(
      id: 'qwen2.5-1.5b-instruct-q4',
      name: 'Qwen 2.5 1.5B Instruct (Q4_K_M)',
      kind: ModelKind.llmSummarizer,
      profile: ModelProfileTier.light,
      fileName: 'qwen2.5-1.5b-instruct-q4_k_m.gguf',
      sizeBytes: 1020 * 1024 * 1024,
      downloadUrl:
          'https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf',
      sha256: 'verify-on-import',
      license: 'Apache-2.0',
    ),
    LocalModelSpec(
      id: 'qwen2.5-3b-instruct-q4',
      name: 'Qwen 2.5 3B Instruct (Q4_K_M)',
      kind: ModelKind.llmSummarizer,
      profile: ModelProfileTier.balanced,
      fileName: 'qwen2.5-3b-instruct-q4_k_m.gguf',
      sizeBytes: 1930 * 1024 * 1024,
      downloadUrl:
          'https://huggingface.co/Qwen/Qwen2.5-3B-Instruct-GGUF/resolve/main/qwen2.5-3b-instruct-q4_k_m.gguf',
      sha256: 'verify-on-import',
      license: 'Apache-2.0',
    ),
    LocalModelSpec(
      id: 'qwen2.5-7b-instruct-q4',
      name: 'Qwen 2.5 7B Instruct (Q4_K_M)',
      kind: ModelKind.llmSummarizer,
      profile: ModelProfileTier.highQuality,
      fileName: 'qwen2.5-7b-instruct-q4_k_m.gguf',
      sizeBytes: 4680 * 1024 * 1024,
      downloadUrl:
          'https://huggingface.co/Qwen/Qwen2.5-7B-Instruct-GGUF/resolve/main/qwen2.5-7b-instruct-q4_k_m.gguf',
      sha256: 'verify-on-import',
      license: 'Apache-2.0',
    ),
  ];

  static String formatBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    return '${(bytes / (1024 * 1024)).round()} MB';
  }

  static Future<Directory> modelsDirectory() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'models'));
    await dir.create(recursive: true);
    return dir;
  }

  /// Computes SHA-256 checksum of a downloaded or manually imported model file.
  static Future<String> computeFileSha256(String filePath) async {
    final file = File(filePath);
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  /// Explicitly initiated user download of a local AI model file.
  /// This is the ONLY code path in Speechie that performs network requests.
  static Future<({String localPath, String sha256, int sizeBytes})>
      downloadModel(
    LocalModelSpec spec, {
    required void Function(double progress) onProgress,
  }) async {
    final dir = await modelsDirectory();
    final destFile = File(p.join(dir.path, spec.fileName));
    final tempFile = File('${destFile.path}.part');

    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(spec.downloadUrl));
      final response = await client.send(request);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Model download failed (${response.statusCode})',
          uri: Uri.parse(spec.downloadUrl),
        );
      }

      final total = response.contentLength ?? spec.sizeBytes;
      var received = 0;
      final sink = tempFile.openWrite();
      try {
        await for (final chunk in response.stream) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            onProgress((received / total).clamp(0.0, 1.0));
          }
        }
      } finally {
        await sink.close();
      }

      final digest = await computeFileSha256(tempFile.path);
      if (spec.sha256 != 'verify-on-import' &&
          digest.toLowerCase() != spec.sha256.toLowerCase()) {
        await tempFile.delete();
        throw StateError(
          'SHA-256 mismatch for ${spec.fileName}: expected ${spec.sha256}, got $digest',
        );
      }

      if (await destFile.exists()) {
        await destFile.delete();
      }
      await tempFile.rename(destFile.path);
      final stat = await destFile.stat();
      return (localPath: destFile.path, sha256: digest, sizeBytes: stat.size);
    } finally {
      client.close();
    }
  }
}
