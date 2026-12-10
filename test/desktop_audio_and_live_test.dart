import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speechie/services/audio/desktop_loopback_service.dart';
import 'package:speechie/services/pipeline/live_transcription_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Pure-Dart PCM16 WAV codec & mixer', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('speechie_wav_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('buildPcm16WavHeader and encodePcm16Wav produce valid RIFF/WAVE bytes', () {
      final samples = Int16List.fromList([0, 1000, -1000, 32767, -32768]);
      final wav = encodePcm16Wav(samples, sampleRate: 16000, numChannels: 1);

      expect(wav.length, 44 + samples.length * 2);
      // Magic headers "RIFF", "WAVE", "fmt ", "data"
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
      expect(String.fromCharCodes(wav.sublist(12, 16)), 'fmt ');
      expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');

      final view = ByteData.sublistView(wav);
      expect(view.getUint32(4, Endian.little), 36 + samples.length * 2);
      expect(view.getUint32(16, Endian.little), 16); // fmt size
      expect(view.getUint16(20, Endian.little), 1); // PCM
      expect(view.getUint16(22, Endian.little), 1); // mono
      expect(view.getUint32(24, Endian.little), 16000); // sample rate
      expect(view.getUint32(28, Endian.little), 32000); // byte rate
      expect(view.getUint16(32, Endian.little), 2); // block align
      expect(view.getUint16(34, Endian.little), 16); // bits per sample
      expect(view.getUint32(40, Endian.little), samples.length * 2);

      final parsed = parseWavHeader(wav);
      expect(parsed, isNotNull);
      expect(parsed!.sampleRate, 16000);
      expect(parsed.numChannels, 1);
      expect(parsed.bitsPerSample, 16);
      expect(parsed.dataOffset, 44);
      expect(parsed.dataLength, 10);

      final decoded = decodePcm16WavToMono(wav, targetSampleRate: 16000);
      expect(decoded, orderedEquals(samples));
    });

    test('mixPcm16WavFiles mixes mic + system WAVs with exact sample values and clamping', () async {
      final sysSamples = Int16List.fromList([
        1000,
        -2000,
        25000, // + 20000 -> clamps to 32767
        -25000, // + -20000 -> clamps to -32768
        500,
      ]);
      final micSamples = Int16List.fromList([
        2500,
        500,
        20000,
        -20000,
        // Intentionally shorter by 1 sample to verify zero-padding
      ]);

      final sysPath = p.join(tempDir.path, 'system.wav');
      final micPath = p.join(tempDir.path, 'mic.wav');
      final outPath = p.join(tempDir.path, 'mixed.wav');

      await File(sysPath).writeAsBytes(encodePcm16Wav(sysSamples));
      await File(micPath).writeAsBytes(encodePcm16Wav(micSamples));

      final resultPath = await mixPcm16WavFiles(
        primaryPath: sysPath,
        secondaryPath: micPath,
        outputPath: outPath,
        primaryGain: 1.0,
        secondaryGain: 1.0,
        targetSampleRate: 16000,
      );

      expect(resultPath, outPath);
      final outBytes = await File(outPath).readAsBytes();
      final header = parseWavHeader(outBytes);
      expect(header, isNotNull);
      expect(header!.sampleRate, 16000);
      expect(header.numChannels, 1);
      expect(header.bitsPerSample, 16);
      expect(header.dataLength, 10);

      final mixed = decodePcm16WavToMono(outBytes, targetSampleRate: 16000);
      expect(mixed, orderedEquals([3500, -1500, 32767, -32768, 500]));
    });

    test('mixPcm16WavFiles downmixes stereo and resamples differing sample rates', () async {
      // 32 kHz stereo constant signal (L=4000, R=8000 -> mono=6000) for 10ms (320 frames)
      const stereoFrames = 320;
      final stereoInterleaved = Int16List(stereoFrames * 2);
      for (var i = 0; i < stereoFrames; i++) {
        stereoInterleaved[i * 2] = 4000;
        stereoInterleaved[i * 2 + 1] = 8000;
      }
      // 16 kHz mono constant signal (2000) for 10ms (160 frames)
      final mono16k = Int16List.fromList(List<int>.filled(160, 2000));

      final p1 = p.join(tempDir.path, 'stereo32k.wav');
      final p2 = p.join(tempDir.path, 'mono16k.wav');
      final out = p.join(tempDir.path, 'mixed16k.wav');

      await File(p1).writeAsBytes(
        encodePcm16Wav(stereoInterleaved, sampleRate: 32000, numChannels: 2),
      );
      await File(p2).writeAsBytes(
        encodePcm16Wav(mono16k, sampleRate: 16000, numChannels: 1),
      );

      await mixPcm16WavFiles(
        primaryPath: p1,
        secondaryPath: p2,
        outputPath: out,
        primaryGain: 1.0,
        secondaryGain: 1.0,
        targetSampleRate: 16000,
      );

      final mixedBytes = await File(out).readAsBytes();
      final header = parseWavHeader(mixedBytes);
      expect(header, isNotNull);
      expect(header!.sampleRate, 16000);
      expect(header.numChannels, 1);
      expect(header.frameCount, 160);

      final mixedSamples = decodePcm16WavToMono(mixedBytes);
      expect(mixedSamples.first, 8000);
      expect(mixedSamples.last, 8000);
    });

    test('finalizeWavHeaderInPlace repairs streaming placeholder chunk sizes', () async {
      final wav = encodePcm16Wav(Int16List.fromList([100, 200, 300, 400]));
      // Simulate interrupted pw-record / parec leaving 0xFFFFFFFF sizes
      final view = ByteData.sublistView(wav);
      view.setUint32(4, 0xFFFFFFFF, Endian.little);
      view.setUint32(40, 0xFFFFFFFF, Endian.little);

      final path = p.join(tempDir.path, 'streaming.wav');
      await File(path).writeAsBytes(wav);

      await finalizeWavHeaderInPlace(path);

      final repaired = await File(path).readAsBytes();
      final repairedView = ByteData.sublistView(repaired);
      expect(repairedView.getUint32(4, Endian.little), 36 + 8);
      expect(repairedView.getUint32(40, Endian.little), 8);
    });
  });

  group('DesktopLoopbackService capability probing & MethodChannel', () {
    const channel = MethodChannel(kDesktopAudioChannelName);
    final recordedCalls = <MethodCall>[];

    tearDown(() {
      recordedCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('probes PipeWire on Linux when pw-record is available', () async {
      final service = DesktopLoopbackService(
        platformOverride: 'linux',
        processRunner: (exe, args) async {
          if (exe == 'which' && args.first == 'pw-record') {
            return ProcessResult(1, 0, '/usr/bin/pw-record\n', '');
          }
          if (exe == 'pactl' && args.first == 'get-default-sink') {
            return ProcessResult(2, 0, 'alsa_output.pci-0000_00_1f.analog-stereo\n', '');
          }
          return ProcessResult(3, 1, '', '');
        },
      );

      final caps = await service.probeCapabilities();
      expect(caps.isSupported, isTrue);
      expect(caps.backend, DesktopAudioBackend.pipeWire);
      expect(caps.canMixMicrophone, isTrue);
      expect(
        caps.defaultMonitorSource,
        'alsa_output.pci-0000_00_1f.analog-stereo.monitor',
      );
    });

    test('falls back to PulseAudio on Linux when only parec + pactl exist', () async {
      final service = DesktopLoopbackService(
        platformOverride: 'linux',
        processRunner: (exe, args) async {
          if (exe == 'which' && args.first == 'pw-record') {
            return ProcessResult(1, 1, '', '');
          }
          if (exe == 'which' && (args.first == 'parec' || args.first == 'pactl')) {
            return ProcessResult(2, 0, '/usr/bin/${args.first}\n', '');
          }
          if (exe == 'pactl' && args.first == 'get-default-sink') {
            return ProcessResult(3, 0, 'bluez_sink.00_11_22\n', '');
          }
          return ProcessResult(4, 1, '', '');
        },
      );

      final caps = await service.probeCapabilities();
      expect(caps.isSupported, isTrue);
      expect(caps.backend, DesktopAudioBackend.pulseAudio);
      expect(caps.defaultMonitorSource, 'bluez_sink.00_11_22.monitor');
    });

    test('reports unsupported on Linux when neither PipeWire nor PulseAudio exists', () async {
      final service = DesktopLoopbackService(
        platformOverride: 'linux',
        processRunner: (exe, args) async => ProcessResult(1, 1, '', 'not found'),
      );

      final caps = await service.probeCapabilities();
      expect(caps.isSupported, isFalse);
      expect(caps.backend, DesktopAudioBackend.unsupported);
    });

    test('invokes Windows WASAPI MethodChannel for probe, start, and stop', () async {
      final tempDir = await Directory.systemTemp.createTemp('speechie_win_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      String? capturedOutPath;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call);
        switch (call.method) {
          case 'isSystemCaptureSupported':
            return true;
          case 'startSystemCapture':
            final args = Map<String, Object?>.from(call.arguments as Map);
            capturedOutPath = args['outputPath'] as String;
            await File(capturedOutPath!).writeAsBytes(
              encodePcm16Wav(Int16List.fromList([123, 456, 789])),
            );
            return capturedOutPath;
          case 'stopSystemCapture':
            return capturedOutPath;
          default:
            return null;
        }
      });

      final service = DesktopLoopbackService(
        channel: channel,
        platformOverride: 'windows',
        recordingsDirectoryProvider: () async => tempDir,
      );

      final caps = await service.probeCapabilities();
      expect(caps.isSupported, isTrue);
      expect(caps.backend, DesktopAudioBackend.wasapiLoopback);

      final startedPath = await service.startCapture(includeMicrophone: false);
      expect(service.isCapturing, isTrue);
      expect(startedPath, startsWith(tempDir.path));

      final stoppedPath = await service.stopCapture();
      expect(service.isCapturing, isFalse);
      expect(stoppedPath, startedPath);

      expect(
        recordedCalls.map((c) => c.method).toList(),
        [
          'isSystemCaptureSupported', // explicit probeCapabilities()
          'isSystemCaptureSupported', // probe inside startCapture()
          'startSystemCapture',
          'stopSystemCapture',
        ],
      );

      final startArgs = Map<String, Object?>.from(
        recordedCalls[2].arguments as Map,
      );
      expect(startArgs['sampleRate'], 16000);
      expect(startArgs['channels'], 1);
      expect(startArgs['outputPath'], startedPath);
    });

    test('invokes macOS ScreenCaptureKit MethodChannel and AVAssetReader decoder', () async {
      final tempDir = await Directory.systemTemp.createTemp('speechie_mac_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call);
        switch (call.method) {
          case 'isSystemCaptureSupported':
            return true;
          case 'decodeAudioToWav16k':
            final args = Map<String, Object?>.from(call.arguments as Map);
            return args['outputPath'] as String;
          case 'startSystemCapture':
            final args = Map<String, Object?>.from(call.arguments as Map);
            return args['outputPath'] as String;
          case 'cancelSystemCapture':
            return true;
          default:
            return null;
        }
      });

      final service = DesktopLoopbackService(
        channel: channel,
        platformOverride: 'macos',
        recordingsDirectoryProvider: () async => tempDir,
      );

      final caps = await service.probeCapabilities();
      expect(caps.isSupported, isTrue);
      expect(caps.backend, DesktopAudioBackend.screenCaptureKit);
      expect(caps.nativeDecodeSupported, isTrue);

      final decoded = await service.decodeAudioToWav16k(
        inputPath: '/tmp/meeting.m4a',
        outputPath: p.join(tempDir.path, 'decoded.wav'),
      );
      expect(decoded, p.join(tempDir.path, 'decoded.wav'));

      await service.startCapture(includeMicrophone: false);
      expect(service.isCapturing, isTrue);
      await service.cancelCapture();
      expect(service.isCapturing, isFalse);

      expect(
        recordedCalls.map((c) => c.method),
        containsAll(['isSystemCaptureSupported', 'decodeAudioToWav16k', 'startSystemCapture', 'cancelSystemCapture']),
      );
    });

    test('handles MissingPluginException gracefully during probe', () async {
      final service = DesktopLoopbackService(
        channel: channel,
        platformOverride: 'windows',
      );
      final caps = await service.probeCapabilities();
      expect(caps.isSupported, isFalse);
      expect(caps.backend, DesktopAudioBackend.unsupported);
    });
  });

  group('LiveTranscriptionService', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('speechie_live_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Uint8List makeSilentWavSeconds(double seconds, {int sampleRate = 16000}) {
      final sampleCount = (seconds * sampleRate).round();
      final samples = Int16List(sampleCount);
      for (var i = 0; i < sampleCount; i++) {
        samples[i] = (i % 1000) - 500;
      }
      return encodePcm16Wav(samples, sampleRate: sampleRate, numChannels: 1);
    }

    test('extractWavChunkBytes produces valid frame-aligned WAV slices', () {
      final fullWav = makeSilentWavSeconds(5.0); // 160,000 PCM bytes
      // Request 1.0s..3.0s with an intentionally unaligned start byte (32001)
      final chunk = LiveTranscriptionService.extractWavChunkBytes(
        fullWavBytes: fullWav,
        startPcmByteOffset: 32001,
        endPcmByteOffset: 96000,
      );

      expect(chunk, isNotNull);
      final header = parseWavHeader(chunk!);
      expect(header, isNotNull);
      expect(header!.sampleRate, 16000);
      expect(header.numChannels, 1);
      expect(header.bitsPerSample, 16);
      // 32001 aligns down to 32000 -> 64000 bytes = 2000ms
      expect(header.dataLength, 64000);
      expect(header.durationMs, 2000);
    });

    test('deduplicateBoundaryText strips overlapping words case- and punctuation-insensitively', () {
      expect(
        LiveTranscriptionService.deduplicateBoundaryText(
          'Goedemorgen allemaal, welkom bij het',
          'Bij het weekoverleg van vandaag.',
        ),
        'weekoverleg van vandaag.',
      );

      expect(
        LiveTranscriptionService.deduplicateBoundaryText(
          'Laten we de planning doornemen.',
          'doornemen, en actiepunten vastleggen.',
        ),
        'en actiepunten vastleggen.',
      );

      // Full overlap returns empty string
      expect(
        LiveTranscriptionService.deduplicateBoundaryText(
          'Alles blijft lokaal op dit apparaat',
          'op dit apparaat.',
        ),
        '',
      );

      // No overlap preserves incoming text untouched
      expect(
        LiveTranscriptionService.deduplicateBoundaryText(
          'Eerste zin klaar.',
          'Tweede zin begint direct.',
        ),
        'Tweede zin begint direct.',
      );
    });

    test('processes rolling windows with overlap, emits live stream updates, and signals final refinement on stop', () async {
      final wavPath = p.join(tempDir.path, 'growing_meeting.wav');
      final observedChunks = <LiveTranscriptionChunk>[];
      final chunkFileExistedDuringCall = <bool>[];
      final streamSnapshots = <List<LiveTranscriptSegment>>[];
      final stateHistory = <LiveTranscriptionState>[];

      final scriptedOutputs = <List<LiveTranscriptSegment>>[
        const [
          LiveTranscriptSegment(
            startMs: 0,
            endMs: 3800,
            text: 'Goedemorgen allemaal, welkom bij',
          ),
        ],
        const [
          LiveTranscriptSegment(
            startMs: 100,
            endMs: 4200,
            text: 'welkom bij het projectoverleg over de lancering.',
          ),
        ],
        const [
          LiveTranscriptSegment(
            startMs: 0,
            endMs: 1400,
            text: 'de lancering start vrijdag.',
          ),
        ],
      ];

      final service = LiveTranscriptionService(
        pollInterval: const Duration(milliseconds: 4500),
        overlapDuration: const Duration(milliseconds: 500),
        minNewAudioDuration: const Duration(milliseconds: 1000),
        autoStartTimer: false,
        tempDirectory: tempDir,
        transcriber: (chunk) async {
          observedChunks.add(chunk);
          chunkFileExistedDuringCall.add(await File(chunk.chunkWavPath).exists());
          // Verify chunk WAV bytes are always parseable standalone WAV
          final parsed = parseWavHeader(chunk.wavBytes);
          expect(parsed, isNotNull);
          expect(parsed!.sampleRate, 16000);
          return scriptedOutputs[chunk.chunkIndex];
        },
      );

      final segSub = service.segmentsStream.listen(streamSnapshots.add);
      final stateSub = service.stateStream.listen(stateHistory.add);

      await service.start(wavPath);
      expect(service.isRunning, isTrue);

      // Chunk 0: 4.0 seconds recorded
      await File(wavPath).writeAsBytes(makeSilentWavSeconds(4.0));
      expect(await service.processAvailableAudio(), isTrue);

      expect(observedChunks, hasLength(1));
      expect(observedChunks[0].windowStartMs, 0);
      expect(observedChunks[0].windowEndMs, 4000);
      expect(observedChunks[0].overlapMs, 0);
      expect(chunkFileExistedDuringCall[0], isTrue);
      // Temp chunk file should be cleaned up immediately after callback returns
      expect(await File(observedChunks[0].chunkWavPath).exists(), isFalse);

      // Chunk 1: grows to 8.0 seconds -> rolling window starts at 3.5s (0.5s overlap)
      await File(wavPath).writeAsBytes(makeSilentWavSeconds(8.0));
      expect(await service.processAvailableAudio(), isTrue);

      expect(observedChunks, hasLength(2));
      expect(observedChunks[1].windowStartMs, 3500);
      expect(observedChunks[1].windowEndMs, 8000);
      expect(observedChunks[1].overlapMs, 500);

      // Verify pause skips polling without clearing segments
      service.pause();
      expect(service.state, LiveTranscriptionState.paused);
      await File(wavPath).writeAsBytes(makeSilentWavSeconds(9.2));
      expect(await service.processAvailableAudio(), isFalse);

      service.resume();
      expect(service.state, LiveTranscriptionState.running);

      // Stop flushes trailing 1.2s (window 7.5s..9.2s) and signals ready for refinement
      final summary = await service.stop(flushRemaining: true);

      expect(observedChunks, hasLength(3));
      expect(observedChunks[2].windowStartMs, 7500);
      expect(observedChunks[2].windowEndMs, 9200);
      expect(observedChunks[2].overlapMs, 500);

      expect(summary.readyForFinalRefinement, isTrue);
      expect(service.isReadyForFinalRefinement, isTrue);
      expect(summary.audioPath, wavPath);
      expect(summary.processedAudioMs, 9200);
      expect(summary.interimSegments, hasLength(3));
      expect(
        summary.fullInterimText,
        'Goedemorgen allemaal, welkom bij het projectoverleg over de lancering. start vrijdag.',
      );
      expect(summary.interimSegments[1].startMs, 3600); // 3500 + 100
      expect(summary.interimSegments[2].startMs, 7500); // 7500 + 0

      // Allow broadcast stream microtasks to flush
      await Future<void>.delayed(Duration.zero);
      expect(streamSnapshots.length, greaterThanOrEqualTo(4)); // initial [] + 3 updates
      expect(streamSnapshots.last, equals(summary.interimSegments));
      expect(
        stateHistory,
        containsAllInOrder([
          LiveTranscriptionState.running,
          LiveTranscriptionState.paused,
          LiveTranscriptionState.running,
          LiveTranscriptionState.stopping,
          LiveTranscriptionState.readyForRefinement,
        ]),
      );

      await segSub.cancel();
      await stateSub.cancel();
      await service.dispose();
      expect(service.state, LiveTranscriptionState.disposed);
      expect(
        () => service.start(wavPath),
        throwsA(isA<StateError>()),
      );
    });

    test('periodic timer automatically polls growing WAV file and cleans up on dispose', () async {
      final wavPath = p.join(tempDir.path, 'timer_meeting.wav');
      await File(wavPath).writeAsBytes(makeSilentWavSeconds(2.0));

      final completer = Completer<List<LiveTranscriptSegment>>();
      final service = LiveTranscriptionService(
        pollInterval: const Duration(milliseconds: 40),
        overlapDuration: const Duration(milliseconds: 500),
        minNewAudioDuration: const Duration(milliseconds: 500),
        autoStartTimer: true,
        tempDirectory: tempDir,
        transcriber: (chunk) async => const [
          LiveTranscriptSegment(
            startMs: 0,
            endMs: 2000,
            text: 'Automatische live preview werkt.',
          ),
        ],
      );

      final sub = service.segmentsStream.listen((segments) {
        if (segments.isNotEmpty && !completer.isCompleted) {
          completer.complete(segments);
        }
      });

      await service.start(wavPath);
      final received = await completer.future.timeout(const Duration(seconds: 2));
      expect(received, hasLength(1));
      expect(received.first.text, 'Automatische live preview werkt.');

      await sub.cancel();
      await service.dispose();
      expect(service.state, LiveTranscriptionState.disposed);
    });
  });
}
