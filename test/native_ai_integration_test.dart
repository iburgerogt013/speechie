import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:speechie/ffi/speechie_core_bindings.dart';

String _aiLibraryPath() {
  final root = Directory.current.path;
  if (Platform.isLinux) {
    return '$root/build/speechie_core_ai/libspeechie_core.so';
  }
  if (Platform.isMacOS) {
    return '$root/build/speechie_core_ai/libspeechie_core.dylib';
  }
  if (Platform.isWindows) {
    return '$root\\build\\speechie_core_ai\\speechie_core.dll';
  }
  return '$root/build/speechie_core_ai/libspeechie_core.so';
}

String? _findFirstExisting(List<String> paths) {
  for (final path in paths) {
    if (File(path).existsSync()) {
      return path;
    }
  }
  return null;
}

void main() {
  group('Native AI Engine FFI Integration', () {
    test('reports capabilities, resamples audio, and handles missing model paths gracefully', () {
      final aiLib = _aiLibraryPath();
      final bridge = File(aiLib).existsSync()
          ? SpeechieCoreBridge.tryLoad(explicitPath: aiLib)
          : SpeechieCoreBridge.tryLoad();

      if (!bridge.isAvailable) {
        // CI without prebuilt native library: pass gracefully.
        return;
      }

      final caps = bridge.getCapabilities();
      expect(caps.libraryLoaded, isTrue);
      expect(caps.version, isNotEmpty);

      // Verify native resampling via FFI.
      const inputRate = 48000;
      final input = Float32List(inputRate);
      for (var i = 0; i < input.length; i++) {
        input[i] = math.sin(2 * math.pi * 440.0 * i / inputRate) * 0.5;
      }
      final resampled = bridge.resampleMonoF32(
        input,
        inputRate: inputRate,
        targetRate: 16000,
      );
      expect(resampled, isNotNull);
      expect(resampled!.sampleRate, 16000);
      expect(resampled.sampleCount, 16000);
      expect(resampled.durationMs, 1000);

      // Verify clean status codes when invalid model paths are passed.
      final badWhisper = bridge.whisperInit('/nonexistent_whisper.bin', useGpu: false);
      expect(badWhisper, isNull);
      expect(
        bridge.lastStatus,
        caps.whisperEnabled
            ? SpeechieStatus.modelLoad
            : SpeechieStatus.backendNotBuilt,
      );

      final badDiarizer = bridge.diarizerInit(
        segmentationModelPath: '/nonexistent_seg.onnx',
        embeddingModelPath: '/nonexistent_emb.onnx',
      );
      expect(badDiarizer, isNull);
      expect(
        bridge.lastStatus,
        caps.sherpaEnabled
            ? SpeechieStatus.modelLoad
            : SpeechieStatus.backendNotBuilt,
      );

      final badLlm = bridge.llmInit('/nonexistent_llm.gguf', nCtx: 512, nGpuLayers: 0);
      expect(badLlm, isNull);
      expect(
        bridge.lastStatus,
        caps.llamaEnabled
            ? SpeechieStatus.modelLoad
            : SpeechieStatus.backendNotBuilt,
      );
    });

    test('runs real whisper.cpp transcription via libspeechie_core when AI build and test models exist', () {
      final aiLib = _aiLibraryPath();
      if (!File(aiLib).existsSync()) {
        return;
      }

      final modelsDir = '${Directory.current.path}/build/test_models';
      final whisperModel = _findFirstExisting([
        '$modelsDir/ggml-tiny-q5_1.bin',
        '$modelsDir/ggml-tiny.bin',
      ]);
      final wavPath = _findFirstExisting([
        '$modelsDir/jfk.wav',
      ]);
      if (whisperModel == null || wavPath == null) {
        // Test models not downloaded in CI: pass gracefully.
        return;
      }

      final bridge = SpeechieCoreBridge.tryLoad(explicitPath: aiLib);
      expect(bridge.isAvailable, isTrue);

      final caps = bridge.getCapabilities();
      expect(caps.whisperEnabled, isTrue);

      // High-level end-to-end helper: WAV decode -> whisper.cpp -> structured transcript
      final progressValues = <double>[];
      final transcript = bridge.transcribeWavFile(
        wavPath: wavPath,
        whisperModelPath: whisperModel,
        languageHint: 'en',
        useGpu: false,
        nThreads: 2,
        onProgress: (p) {
          progressValues.add(p);
          return true;
        },
      );

      expect(transcript, isNotNull);
      expect(transcript!.detectedLanguage, 'en');
      expect(transcript.durationMs, greaterThan(5000));
      expect(transcript.segments, isNotEmpty);

      final lower = transcript.fullText.toLowerCase();
      expect(
        lower.contains('country') || lower.contains('americans'),
        isTrue,
        reason: 'Unexpected Whisper output: "${transcript.fullText}"',
      );

      // Also verify low-level decodeWavFile + whisperInit/whisperTranscribe/whisperFree
      final decoded = bridge.decodeWavFile(wavPath);
      expect(decoded, isNotNull);
      expect(decoded!.sampleRate, 16000);
      expect(decoded.samples, isNotEmpty);

      final ctx = bridge.whisperInit(whisperModel, useGpu: false);
      expect(ctx, isNotNull);
      try {
        final raw = bridge.whisperTranscribe(
          ctx!,
          decoded.samples,
          languageHint: 'en',
          nThreads: 2,
        );
        expect(raw, isNotNull);
        expect(raw!.segments, isNotEmpty);
        expect(raw.fullText, isNotEmpty);
      } finally {
        bridge.whisperFree(ctx!);
        expect(ctx.isDisposed, isTrue);
      }
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('runs real llama.cpp generation with streaming callback and cancellation via libspeechie_core', () {
      final aiLib = _aiLibraryPath();
      if (!File(aiLib).existsSync()) {
        return;
      }

      final modelsDir = '${Directory.current.path}/build/test_models';
      final llmModel = _findFirstExisting([
        '$modelsDir/SmolLM2-135M-Instruct-Q4_K_M.gguf',
        '$modelsDir/qwen2.5-0.5b-instruct-q4_k_m.gguf',
        '$modelsDir/Qwen2.5-0.5B-Instruct-Q4_K_M.gguf',
      ]);
      if (llmModel == null) {
        // Test models not downloaded in CI: pass gracefully.
        return;
      }

      final bridge = SpeechieCoreBridge.tryLoad(explicitPath: aiLib);
      expect(bridge.isAvailable, isTrue);

      final caps = bridge.getCapabilities();
      expect(caps.llamaEnabled, isTrue);

      // High-level helper with token streaming
      final streamedTokens = <String>[];
      final summary = bridge.generateSummaryText(
        modelPath: llmModel,
        systemPrompt: 'You are a concise assistant. Answer in one short sentence.',
        userPrompt:
            'Summarize this note: Team agreed to ship Speechie local transcription on Friday.',
        nCtx: 1024,
        nGpuLayers: 0,
        maxTokens: 40,
        temperature: 0.0,
        onToken: (tok) {
          streamedTokens.add(tok);
          return true;
        },
      );

      expect(summary, isNotNull);
      expect(summary!.trim(), isNotEmpty);
      expect(streamedTokens, isNotEmpty);
      expect(streamedTokens.join(), summary);

      // Low-level llmInit + cancellation after 3 tokens + llmFree
      final ctx = bridge.llmInit(llmModel, nCtx: 1024, nGpuLayers: 0);
      expect(ctx, isNotNull);
      try {
        var count = 0;
        final partial = bridge.llmGenerate(
          ctx!,
          systemPrompt: 'Write a detailed paragraph.',
          userPrompt: 'Explain why privacy matters in local audio apps.',
          maxTokens: 64,
          temperature: 0.0,
          onToken: (_) {
            count++;
            return count < 3;
          },
        );
        expect(partial, isNotNull);
        expect(count, lessThanOrEqualTo(3));
        expect(
          bridge.lastStatus,
          anyOf(SpeechieStatus.cancelled, SpeechieStatus.ok),
        );
      } finally {
        bridge.llmFree(ctx!);
        expect(ctx.isDisposed, isTrue);
      }
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
