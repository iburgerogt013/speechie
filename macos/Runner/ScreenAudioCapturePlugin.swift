import AVFoundation
import Cocoa
import CoreMedia
import FlutterMacOS

#if canImport(ScreenCaptureKit)
import ScreenCaptureKit
#endif

/// Writes standard 44-byte RIFF/WAVE PCM16 little-endian audio files.
private final class Wav16kFileWriter {
  let outputPath: String
  let sampleRate: Int
  let channels: Int

  private var fileHandle: FileHandle?
  private var totalDataBytes: UInt32 = 0
  private var closed = false

  init(outputPath: String, sampleRate: Int = 16000, channels: Int = 1) throws {
    self.outputPath = outputPath
    self.sampleRate = sampleRate
    self.channels = channels

    let url = URL(fileURLWithPath: outputPath)
    let dir = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: outputPath, contents: nil)

    let handle = try FileHandle(forWritingTo: url)
    let header = Self.makeWavHeader(
      sampleRate: UInt32(sampleRate),
      channels: UInt16(channels),
      dataBytes: 0
    )
    try handle.write(contentsOf: header)
    self.fileHandle = handle
  }

  func appendRawPcm16(_ data: Data) {
    guard !closed, let handle = fileHandle, !data.isEmpty else { return }
    do {
      try handle.write(contentsOf: data)
      let added = UInt32(min(data.count, Int(UInt32.max - totalDataBytes)))
      totalDataBytes &+= added
    } catch {
      // Ignore write errors on teardown.
    }
  }

  func appendSamples(_ samples: [Int16]) {
    guard !closed, !samples.isEmpty else { return }
    var littleEndian = samples.map { $0.littleEndian }
    let data = littleEndian.withUnsafeBytes { Data($0) }
    appendRawPcm16(data)
  }

  func finalize() -> String {
    guard !closed else { return outputPath }
    closed = true
    if let handle = fileHandle {
      let header = Self.makeWavHeader(
        sampleRate: UInt32(sampleRate),
        channels: UInt16(channels),
        dataBytes: totalDataBytes
      )
      do {
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: header)
        try handle.synchronize()
        try handle.close()
      } catch {
        try? handle.close()
      }
      fileHandle = nil
    }
    return outputPath
  }

  func abortAndDelete() {
    if !closed {
      closed = true
      try? fileHandle?.close()
      fileHandle = nil
    }
    try? FileManager.default.removeItem(atPath: outputPath)
  }

  private static func makeWavHeader(
    sampleRate: UInt32,
    channels: UInt16,
    dataBytes: UInt32
  ) -> Data {
    let bitsPerSample: UInt16 = 16
    let blockAlign: UInt16 = channels * (bitsPerSample / 8)
    let byteRate: UInt32 = sampleRate * UInt32(blockAlign)
    let riffSize: UInt32 = 36 &+ dataBytes

    var data = Data(capacity: 44)
    data.append(contentsOf: [0x52, 0x49, 0x46, 0x46])  // "RIFF"
    appendLE(&data, riffSize)
    data.append(contentsOf: [0x57, 0x41, 0x56, 0x45])  // "WAVE"
    data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20])  // "fmt "
    appendLE(&data, UInt32(16))  // PCM fmt chunk size
    appendLE(&data, UInt16(1))   // AudioFormat = 1 (PCM)
    appendLE(&data, channels)
    appendLE(&data, sampleRate)
    appendLE(&data, byteRate)
    appendLE(&data, blockAlign)
    appendLE(&data, bitsPerSample)
    data.append(contentsOf: [0x64, 0x61, 0x74, 0x61])  // "data"
    appendLE(&data, dataBytes)
    return data
  }

  private static func appendLE<T: FixedWidthInteger>(_ data: inout Data, _ value: T) {
    var le = value.littleEndian
    withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
  }
}

#if canImport(ScreenCaptureKit)
@available(macOS 13.0, *)
private final class ScreenAudioCaptureSession: NSObject, SCStreamOutput, SCStreamDelegate {
  private let audioQueue = DispatchQueue(label: "org.speechie.speechie.sc_audio_queue")
  private var stream: SCStream?
  private var writer: Wav16kFileWriter?
  private var targetSampleRate: Int = 16000
  private var resamplePhase: Double = 0.0
  private var lastMonoSample: Float = 0.0
  private var hasLastSample: Bool = false

  func start(outputPath: String, sampleRate: Int, channels: Int) async throws {
    let content = try await SCShareableContent.excludingDesktopWindows(
      false,
      onScreenWindowsOnly: false
    )
    guard let display = content.displays.first else {
      throw NSError(
        domain: "org.speechie.speechie.desktop_audio",
        code: -1,
        userInfo: [NSLocalizedDescriptionKey: "No active macOS display found for ScreenCaptureKit."]
      )
    }

    let filter = SCContentFilter(display: display, excludingWindows: [])
    let config = SCStreamConfiguration()
    config.capturesAudio = true
    config.excludesCurrentProcessAudio = true
    config.sampleRate = sampleRate
    config.channelCount = max(1, channels)
    // Minimal video settings required by SCStream when consuming audio-only output.
    config.width = 2
    config.height = 2
    config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

    self.targetSampleRate = sampleRate
    self.resamplePhase = 0.0
    self.lastMonoSample = 0.0
    self.hasLastSample = false
    self.writer = try Wav16kFileWriter(
      outputPath: outputPath,
      sampleRate: sampleRate,
      channels: 1
    )

    let scStream = SCStream(filter: filter, configuration: config, delegate: self)
    try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
    try await scStream.startCapture()
    self.stream = scStream
  }

  func stop() async -> String? {
    if let scStream = stream {
      try? await scStream.stopCapture()
      stream = nil
    }
    return audioQueue.sync {
      let finalized = writer?.finalize()
      writer = nil
      return finalized
    }
  }

  func cancel() async {
    if let scStream = stream {
      try? await scStream.stopCapture()
      stream = nil
    }
    audioQueue.sync {
      writer?.abortAndDelete()
      writer = nil
    }
  }

  func stream(
    _ stream: SCStream,
    didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    guard type == .audio,
          CMSampleBufferIsValid(sampleBuffer),
          CMSampleBufferDataIsReady(sampleBuffer),
          let writer = self.writer,
          let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
          let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc)
    else {
      return
    }

    let asbd = asbdPtr.pointee
    let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
    guard frameCount > 0 else { return }

    // Query required AudioBufferList size to support multi-buffer non-interleaved audio safely.
    var bufferListSizeNeeded = 0
    let sizeStatus = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
      sampleBuffer,
      bufferListSizeNeededOut: &bufferListSizeNeeded,
      bufferListOut: nil,
      bufferListSize: 0,
      blockBufferAllocator: nil,
      blockBufferMemoryAllocator: nil,
      flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
      blockBufferOut: nil
    )
    guard sizeStatus == noErr || sizeStatus == kCMSampleBufferError_BufferHasNoSampleSizes,
          bufferListSizeNeeded > 0
    else {
      return
    }

    let rawMemory = UnsafeMutableRawPointer.allocate(
      byteCount: bufferListSizeNeeded,
      alignment: MemoryLayout<AudioBufferList>.alignment
    )
    defer { rawMemory.deallocate() }

    let ablPtr = rawMemory.bindMemory(to: AudioBufferList.self, capacity: 1)
    var blockBuffer: CMBlockBuffer?
    let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
      sampleBuffer,
      bufferListSizeNeededOut: nil,
      bufferListOut: ablPtr,
      bufferListSize: bufferListSizeNeeded,
      blockBufferAllocator: nil,
      blockBufferMemoryAllocator: nil,
      flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
      blockBufferOut: &blockBuffer
    )
    guard status == noErr else { return }
    _ = blockBuffer  // Keep CMBlockBuffer retained through buffer iteration.

    let buffers = UnsafeMutableAudioBufferListPointer(ablPtr)
    let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
    let isSignedInt = (asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0
    let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
    let channelCount = max(1, Int(asbd.mChannelsPerFrame))

    var mono = [Float](repeating: 0.0, count: frameCount)

    if isFloat && asbd.mBitsPerChannel == 32 {
      if isNonInterleaved {
        let activeBuffers = min(channelCount, buffers.count)
        let invCh = 1.0 / Float(max(1, activeBuffers))
        for ch in 0..<activeBuffers {
          guard let mData = buffers[ch].mData else { continue }
          let count = min(frameCount, Int(buffers[ch].mDataByteSize) / MemoryLayout<Float>.size)
          let ptr = mData.bindMemory(to: Float.self, capacity: count)
          for i in 0..<count {
            mono[i] += ptr[i] * invCh
          }
        }
      } else if let mData = buffers.first?.mData {
        let totalFloats = Int(buffers[0].mDataByteSize) / MemoryLayout<Float>.size
        let ptr = mData.bindMemory(to: Float.self, capacity: totalFloats)
        let frames = min(frameCount, totalFloats / channelCount)
        let invCh = 1.0 / Float(channelCount)
        for f in 0..<frames {
          var sum: Float = 0.0
          for ch in 0..<channelCount {
            sum += ptr[f * channelCount + ch]
          }
          mono[f] = sum * invCh
        }
      }
    } else if isSignedInt && asbd.mBitsPerChannel == 16 {
      if isNonInterleaved {
        let activeBuffers = min(channelCount, buffers.count)
        let invCh = 1.0 / Float(max(1, activeBuffers))
        for ch in 0..<activeBuffers {
          guard let mData = buffers[ch].mData else { continue }
          let count = min(frameCount, Int(buffers[ch].mDataByteSize) / MemoryLayout<Int16>.size)
          let ptr = mData.bindMemory(to: Int16.self, capacity: count)
          for i in 0..<count {
            mono[i] += (Float(ptr[i]) / 32768.0) * invCh
          }
        }
      } else if let mData = buffers.first?.mData {
        let totalSamples = Int(buffers[0].mDataByteSize) / MemoryLayout<Int16>.size
        let ptr = mData.bindMemory(to: Int16.self, capacity: totalSamples)
        let frames = min(frameCount, totalSamples / channelCount)
        let invCh = 1.0 / Float(channelCount)
        for f in 0..<frames {
          var sum: Float = 0.0
          for ch in 0..<channelCount {
            sum += Float(ptr[f * channelCount + ch]) / 32768.0
          }
          mono[f] = sum * invCh
        }
      }
    } else {
      return
    }

    let pcm16 = convertAndResample(
      mono: mono,
      sourceSampleRate: asbd.mSampleRate,
      targetSampleRate: Double(targetSampleRate)
    )
    writer.appendSamples(pcm16)
  }

  private func convertAndResample(
    mono: [Float],
    sourceSampleRate: Double,
    targetSampleRate: Double
  ) -> [Int16] {
    guard !mono.isEmpty else { return [] }

    if abs(sourceSampleRate - targetSampleRate) < 1.0 || sourceSampleRate <= 0 {
      return mono.map { Self.floatToInt16($0) }
    }

    if !hasLastSample {
      lastMonoSample = mono[0]
      hasLastSample = true
    }

    let step = sourceSampleRate / targetSampleRate
    let n = mono.count
    var out: [Int16] = []
    out.reserveCapacity(Int(Double(n) / step) + 2)

    while resamplePhase < Double(n) {
      let s0: Float
      let s1: Float
      let frac: Double

      if resamplePhase < 0.0 {
        s0 = lastMonoSample
        s1 = mono[0]
        frac = resamplePhase + 1.0
      } else {
        let idx0 = Int(resamplePhase)
        let idx1 = min(idx0 + 1, n - 1)
        s0 = mono[idx0]
        s1 = mono[idx1]
        frac = resamplePhase - Double(idx0)
      }

      let interp = Float(Double(s0) * (1.0 - frac) + Double(s1) * frac)
      out.append(Self.floatToInt16(interp))
      resamplePhase += step
    }

    lastMonoSample = mono[n - 1]
    resamplePhase -= Double(n)
    return out
  }

  private static func floatToInt16(_ value: Float) -> Int16 {
    let clamped = max(-1.0, min(1.0, value))
    let scaled = clamped >= 0.0 ? clamped * 32767.0 : clamped * 32768.0
    return Int16(scaled.rounded())
  }
}
#endif

/// macOS Flutter plugin providing:
/// 1. ScreenCaptureKit (`SCStream`) audio-only system loopback capture (macOS 13+).
/// 2. `AVAssetReader` M4A/MP4/MP3/AAC-to-16kHz-mono-WAV decoding (macOS 12+).
///
/// MethodChannel: `org.speechie.speechie/desktop_audio`
public final class SpeechieScreenAudioCapturePlugin: NSObject, FlutterPlugin {
  public static let channelName = "org.speechie.speechie/desktop_audio"

  private var activeSession: AnyObject?
  private let decodeQueue = DispatchQueue(
    label: "org.speechie.speechie.av_decode_queue",
    qos: .userInitiated
  )

  public static func register(with registrar: FlutterPluginRegistrar) {
    register(with: registrar.messenger)
  }

  public static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    let instance = SpeechieScreenAudioCapturePlugin()
    channel.setMethodCallHandler(instance.handle)
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "isSystemCaptureSupported":
      #if canImport(ScreenCaptureKit)
      if #available(macOS 13.0, *) {
        result(true)
      } else {
        result(false)
      }
      #else
      result(false)
      #endif

    case "startSystemCapture":
      handleStartCapture(call: call, result: result)

    case "stopSystemCapture":
      handleStopCapture(result: result)

    case "cancelSystemCapture":
      handleCancelCapture(result: result)

    case "decodeAudioToWav16k":
      handleDecodeAudio(call: call, result: result)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func handleStartCapture(call: FlutterMethodCall, result: @escaping FlutterResult) {
    #if canImport(ScreenCaptureKit)
    guard #available(macOS 13.0, *) else {
      result(
        FlutterError(
          code: "UNSUPPORTED_OS",
          message: "ScreenCaptureKit audio capture requires macOS 13.0 or later.",
          details: nil
        )
      )
      return
    }

    guard let args = call.arguments as? [String: Any],
          let outputPath = args["outputPath"] as? String,
          !outputPath.isEmpty
    else {
      result(
        FlutterError(
          code: "INVALID_ARGS",
          message: "Missing required 'outputPath' argument.",
          details: nil
        )
      )
      return
    }

    if activeSession != nil {
      result(
        FlutterError(
          code: "ALREADY_CAPTURING",
          message: "ScreenCaptureKit audio capture is already running.",
          details: nil
        )
      )
      return
    }

    let sampleRate = (args["sampleRate"] as? Int) ?? 16000
    let channels = (args["channels"] as? Int) ?? 1
    let session = ScreenAudioCaptureSession()
    activeSession = session

    Task {
      do {
        try await session.start(
          outputPath: outputPath,
          sampleRate: sampleRate,
          channels: channels
        )
        DispatchQueue.main.async {
          result(outputPath)
        }
      } catch {
        await session.cancel()
        DispatchQueue.main.async {
          self.activeSession = nil
          result(
            FlutterError(
              code: "CAPTURE_START_FAILED",
              message: error.localizedDescription,
              details: nil
            )
          )
        }
      }
    }
    #else
    result(
      FlutterError(
        code: "UNSUPPORTED_SDK",
        message: "Built without ScreenCaptureKit support.",
        details: nil
      )
    )
    #endif
  }

  private func handleStopCapture(result: @escaping FlutterResult) {
    #if canImport(ScreenCaptureKit)
    guard #available(macOS 13.0, *),
          let session = activeSession as? ScreenAudioCaptureSession
    else {
      result(nil)
      return
    }
    activeSession = nil

    Task {
      let path = await session.stop()
      DispatchQueue.main.async {
        result(path)
      }
    }
    #else
    result(nil)
    #endif
  }

  private func handleCancelCapture(result: @escaping FlutterResult) {
    #if canImport(ScreenCaptureKit)
    guard #available(macOS 13.0, *),
          let session = activeSession as? ScreenAudioCaptureSession
    else {
      result(true)
      return
    }
    activeSession = nil

    Task {
      await session.cancel()
      DispatchQueue.main.async {
        result(true)
      }
    }
    #else
    result(true)
    #endif
  }

  private func handleDecodeAudio(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let args = call.arguments as? [String: Any],
          let inputPath = args["inputPath"] as? String,
          let outputPath = args["outputPath"] as? String,
          !inputPath.isEmpty,
          !outputPath.isEmpty
    else {
      result(
        FlutterError(
          code: "INVALID_ARGS",
          message: "Missing required 'inputPath' or 'outputPath'.",
          details: nil
        )
      )
      return
    }

    decodeQueue.async {
      do {
        let decoded = try Self.decodeWithAVAssetReader(
          inputPath: inputPath,
          outputPath: outputPath
        )
        DispatchQueue.main.async {
          result(decoded)
        }
      } catch {
        DispatchQueue.main.async {
          result(
            FlutterError(
              code: "DECODE_FAILED",
              message: error.localizedDescription,
              details: nil
            )
          )
        }
      }
    }
  }

  /// Decodes M4A/MP4/MP3/AAC/CAF/AIFF/WAV into a 16 kHz mono 16-bit PCM WAV
  /// using Apple's native `AVAssetReader`.
  private static func decodeWithAVAssetReader(
    inputPath: String,
    outputPath: String
  ) throws -> String {
    let inputURL = URL(fileURLWithPath: inputPath)
    let asset = AVURLAsset(url: inputURL)
    guard let audioTrack = asset.tracks(withMediaType: .audio).first else {
      throw NSError(
        domain: "org.speechie.speechie.desktop_audio",
        code: -2,
        userInfo: [NSLocalizedDescriptionKey: "No audio track found in \(inputURL.lastPathComponent)."]
      )
    }

    let reader = try AVAssetReader(asset: asset)
    let outputSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: 16000,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 16,
      AVLinearPCMIsFloatKey: false,
      AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ]

    let trackOutput = AVAssetReaderTrackOutput(
      track: audioTrack,
      outputSettings: outputSettings
    )
    trackOutput.alwaysCopiesSampleData = false

    guard reader.canAdd(trackOutput) else {
      throw NSError(
        domain: "org.speechie.speechie.desktop_audio",
        code: -3,
        userInfo: [NSLocalizedDescriptionKey: "AVAssetReader cannot attach audio track output."]
      )
    }
    reader.add(trackOutput)

    let writer = try Wav16kFileWriter(
      outputPath: outputPath,
      sampleRate: 16000,
      channels: 1
    )

    guard reader.startReading() else {
      writer.abortAndDelete()
      throw reader.error ?? NSError(
        domain: "org.speechie.speechie.desktop_audio",
        code: -4,
        userInfo: [NSLocalizedDescriptionKey: "AVAssetReader failed to start reading."]
      )
    }

    while reader.status == .reading {
      guard let sampleBuffer = trackOutput.copyNextSampleBuffer() else {
        break
      }
      if let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) {
        let totalLength = CMBlockBufferGetDataLength(blockBuffer)
        if totalLength > 0 {
          var pcmData = Data(count: totalLength)
          let copyStatus = pcmData.withUnsafeMutableBytes { rawBuf -> OSStatus in
            guard let baseAddress = rawBuf.baseAddress else { return -1 }
            return CMBlockBufferCopyDataBytes(
              blockBuffer,
              atOffset: 0,
              dataLength: totalLength,
              destination: baseAddress
            )
          }
          if copyStatus == kCMBlockBufferNoErr {
            writer.appendRawPcm16(pcmData)
          }
        }
      }
      CMSampleBufferInvalidate(sampleBuffer)
    }

    if reader.status == .completed {
      return writer.finalize()
    } else {
      writer.abortAndDelete()
      throw reader.error ?? NSError(
        domain: "org.speechie.speechie.desktop_audio",
        code: -5,
        userInfo: [NSLocalizedDescriptionKey: "AVAssetReader ended with status \(reader.status.rawValue)."]
      )
    }
  }
}
