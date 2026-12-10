import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speechie/services/platform/android_platform_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel(AndroidPlatformService.methodChannelName);
  const shareEventChannel =
      EventChannel(AndroidPlatformService.shareEventChannelName);
  const standardCodec = StandardMethodCodec();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(methodChannel, null);
    messenger.setMockMessageHandler(shareEventChannel.name, null);
    debugDefaultTargetPlatformOverride = null;
  });

  group('AndroidPlatformService non-Android no-ops', () {
    test('gracefully no-ops without touching platform channels on non-Android',
        () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(methodChannel, (call) async {
        calls.add(call);
        return true;
      });

      final service = AndroidPlatformService(isAndroidOverride: false);
      expect(service.isSupported, isFalse);

      expect(
        await service.startForegroundRecording(title: 'Vergadering'),
        isFalse,
      );
      expect(
        await service.updateForegroundRecording(
          title: 'Vergadering',
          elapsedMs: 5000,
          isPaused: false,
        ),
        isFalse,
      );
      expect(await service.stopForegroundRecording(), isFalse);
      expect(await service.getInitialSharedAudioPaths(), isEmpty);
      expect(
        await service.decodeAudioToWav16k(
          inputPath: '/tmp/in.m4a',
          outputPath: '/tmp/out.wav',
        ),
        isNull,
      );
      expect(await service.sharedAudioPathsStream.toList(), isEmpty);
      expect(calls, isEmpty);
    });

    test('detects Android automatically via defaultTargetPlatform', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final androidService = AndroidPlatformService();
      expect(androidService.isSupported, isTrue);

      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final linuxService = AndroidPlatformService();
      expect(linuxService.isSupported, isFalse);
    });
  });

  group('AndroidPlatformService MethodChannel flows', () {
    test('starts, updates, and stops foreground recording service', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(methodChannel, (call) async {
        calls.add(call);
        return true;
      });

      final service = AndroidPlatformService(isAndroidOverride: true);

      expect(
        await service.startForegroundRecording(title: 'Teamoverleg'),
        isTrue,
      );
      expect(
        await service.updateForegroundRecording(
          title: 'Teamoverleg (gepauzeerd)',
          elapsedMs: 42000,
          isPaused: true,
        ),
        isTrue,
      );
      expect(await service.stopForegroundRecording(), isTrue);

      expect(calls, hasLength(3));
      expect(calls[0].method, 'startForegroundRecording');
      expect(calls[0].arguments, <String, Object?>{'title': 'Teamoverleg'});

      expect(calls[1].method, 'updateForegroundRecording');
      expect(
        calls[1].arguments,
        <String, Object?>{
          'title': 'Teamoverleg (gepauzeerd)',
          'elapsedMs': 42000,
          'isPaused': true,
        },
      );

      expect(calls[2].method, 'stopForegroundRecording');
      expect(calls[2].arguments, isNull);
    });

    test('fetches and normalizes initial shared audio/video paths', () async {
      messenger.setMockMethodCallHandler(methodChannel, (call) async {
        if (call.method == 'getInitialSharedAudioPaths') {
          return <Object?>[
            '/data/user/0/org.speechie.speechie/cache/shared_media/1/interview.m4a',
            '   ',
            '/data/user/0/org.speechie.speechie/cache/shared_media/2/clip.mp4',
            null,
          ];
        }
        return null;
      });

      final service = AndroidPlatformService(isAndroidOverride: true);
      final paths = await service.getInitialSharedAudioPaths();

      expect(
        paths,
        <String>[
          '/data/user/0/org.speechie.speechie/cache/shared_media/1/interview.m4a',
          '/data/user/0/org.speechie.speechie/cache/shared_media/2/clip.mp4',
        ],
      );
    });

    test('decodes media file to 16 kHz mono WAV via native channel', () async {
      MethodCall? capturedCall;
      messenger.setMockMethodCallHandler(methodChannel, (call) async {
        capturedCall = call;
        if (call.method == 'decodeAudioToWav16k') {
          return <String, Object>{
            'path': '/cache/decoded/interview_16k.wav',
            'durationMs': 18540,
            'sampleRate': 16000,
            'channelCount': 1,
            'sampleCount': 296640,
          };
        }
        return null;
      });

      final service = AndroidPlatformService(isAndroidOverride: true);
      final result = await service.decodeAudioToWav16k(
        inputPath: '/cache/shared_media/1/interview.m4a',
        outputPath: '/cache/decoded/interview_16k.wav',
      );

      expect(capturedCall?.method, 'decodeAudioToWav16k');
      expect(
        capturedCall?.arguments,
        <String, Object>{
          'inputPath': '/cache/shared_media/1/interview.m4a',
          'outputPath': '/cache/decoded/interview_16k.wav',
        },
      );
      expect(
        result,
        const DecodedAudioWavResult(
          path: '/cache/decoded/interview_16k.wav',
          durationMs: 18540,
          sampleRate: 16000,
          channelCount: 1,
          sampleCount: 296640,
        ),
      );
    });

    test('validates decodeAudioToWav16k arguments and propagates decode errors',
        () async {
      messenger.setMockMethodCallHandler(methodChannel, (call) async {
        throw PlatformException(
          code: 'DECODE_ERROR',
          message: 'No audio track found in media file',
        );
      });

      final service = AndroidPlatformService(isAndroidOverride: true);

      await expectLater(
        () => service.decodeAudioToWav16k(
          inputPath: '  ',
          outputPath: '/tmp/out.wav',
        ),
        throwsArgumentError,
      );
      await expectLater(
        () => service.decodeAudioToWav16k(
          inputPath: '/tmp/in.mp4',
          outputPath: '',
        ),
        throwsArgumentError,
      );
      await expectLater(
        service.decodeAudioToWav16k(
          inputPath: '/tmp/no_audio.mp4',
          outputPath: '/tmp/out.wav',
        ),
        throwsA(
          isA<PlatformException>()
              .having((e) => e.code, 'code', 'DECODE_ERROR'),
        ),
      );
    });

    test('returns safe fallbacks when MissingPluginException occurs', () async {
      // No mock handler registered -> triggers MissingPluginException.
      final service = AndroidPlatformService(isAndroidOverride: true);

      expect(await service.startForegroundRecording(title: 'Test'), isFalse);
      expect(
        await service.updateForegroundRecording(elapsedMs: 1000),
        isFalse,
      );
      expect(await service.stopForegroundRecording(), isFalse);
      expect(await service.getInitialSharedAudioPaths(), isEmpty);
      expect(
        await service.decodeAudioToWav16k(
          inputPath: '/tmp/in.mp3',
          outputPath: '/tmp/out.wav',
        ),
        isNull,
      );
    });
  });

  group('AndroidPlatformService EventChannel share stream', () {
    test('receives warm-start shared audio/video batches and cancels cleanly',
        () async {
      var listenCount = 0;
      var cancelCount = 0;

      messenger.setMockMessageHandler(
        shareEventChannel.name,
        (ByteData? message) async {
          final methodCall = standardCodec.decodeMethodCall(message);
          if (methodCall.method == 'listen') {
            listenCount++;
            return standardCodec.encodeSuccessEnvelope(null);
          }
          if (methodCall.method == 'cancel') {
            cancelCount++;
            return standardCodec.encodeSuccessEnvelope(null);
          }
          return null;
        },
      );

      final service = AndroidPlatformService(isAndroidOverride: true);
      final received = <List<String>>[];
      final completer = Completer<void>();

      final sub = service.sharedAudioPathsStream.listen((batch) {
        received.add(batch);
        if (received.length == 2 && !completer.isCompleted) {
          completer.complete();
        }
      });

      // Allow EventChannel listen handshake to finish.
      await Future<void>.delayed(Duration.zero);
      expect(listenCount, 1);

      // Emit an empty batch (should be filtered out).
      await messenger.handlePlatformMessage(
        shareEventChannel.name,
        standardCodec.encodeSuccessEnvelope(<String>[]),
        (_) {},
      );

      // Emit a multi-file batch (ACTION_SEND_MULTIPLE with audio + video).
      await messenger.handlePlatformMessage(
        shareEventChannel.name,
        standardCodec.encodeSuccessEnvelope(<String>[
          '/cache/shared_media/a/notulen.m4a',
          '/cache/shared_media/b/opname.mp4',
        ]),
        (_) {},
      );

      // Emit a single string path (defensive normalization).
      await messenger.handlePlatformMessage(
        shareEventChannel.name,
        standardCodec.encodeSuccessEnvelope('/cache/shared_media/c/voice.ogg'),
        (_) {},
      );

      await completer.future;
      await sub.cancel();

      expect(received, <List<String>>[
        <String>[
          '/cache/shared_media/a/notulen.m4a',
          '/cache/shared_media/b/opname.mp4',
        ],
        <String>['/cache/shared_media/c/voice.ogg'],
      ]);
      expect(cancelCount, 1);
    });
  });
}
