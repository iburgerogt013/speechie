package org.speechie.speechie

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.OutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.floor
import kotlin.math.roundToInt

/**
 * Decodes Android-supported audio and video containers (M4A, AAC, MP3, OGG,
 * Opus, FLAC, WAV, MP4 video audio track, etc.) into a clean 16 kHz mono
 * 16-bit PCM WAV file using strictly permissive platform APIs
 * ([MediaExtractor] + [MediaCodec]) with zero GPL dependencies.
 */
object AndroidAudioDecoder {

    const val TARGET_SAMPLE_RATE = 16_000
    const val TARGET_CHANNELS = 1
    const val TARGET_BITS_PER_SAMPLE = 16

    private const val WAV_HEADER_SIZE = 44
    private const val CODEC_TIMEOUT_US = 10_000L
    private const val MAX_EOS_TRY_AGAIN = 500
    private const val OUTPUT_BUFFER_BYTES = 16_384

    data class DecodeResult(
        val outputPath: String,
        val durationMs: Long,
        val sampleRate: Int = TARGET_SAMPLE_RATE,
        val channelCount: Int = TARGET_CHANNELS,
        val sampleCount: Long,
    )

    /**
     * Decodes [inputPath] into a 16 kHz mono 16-bit signed PCM WAV file at
     * [outputPath]. Must be called off the UI thread.
     */
    @Throws(IOException::class, IllegalArgumentException::class, IllegalStateException::class)
    fun decodeToWav16k(inputPath: String, outputPath: String): DecodeResult {
        val inputFile = File(inputPath)
        if (!inputFile.exists() || !inputFile.isFile) {
            throw IllegalArgumentException("Input media file does not exist: $inputPath")
        }

        val outputFile = File(outputPath)
        outputFile.parentFile?.let { parent ->
            if (!parent.exists() && !parent.mkdirs()) {
                throw IOException("Failed to create output directory: ${parent.absolutePath}")
            }
        }

        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        var succeeded = false

        try {
            extractor.setDataSource(inputFile.absolutePath)

            val trackSelection = selectAudioTrack(extractor)
                ?: throw IllegalArgumentException("No audio track found in media file: $inputPath")

            extractor.selectTrack(trackSelection.trackIndex)
            val inputFormat = trackSelection.format
            val mime = trackSelection.mime

            var sourceSampleRate = inputFormat.getIntegerOrDefault(MediaFormat.KEY_SAMPLE_RATE, 44_100)
            var sourceChannelCount = inputFormat.getIntegerOrDefault(MediaFormat.KEY_CHANNEL_COUNT, 1)
            var pcmEncoding = getPcmEncoding(inputFormat)

            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(inputFormat, null, null, 0)
            codec.start()

            val resampler = StreamingLinearResampler(
                sourceSampleRate = sourceSampleRate,
                targetSampleRate = TARGET_SAMPLE_RATE,
            )

            var totalOutputSamples = 0L

            BufferedOutputStream(FileOutputStream(outputFile), OUTPUT_BUFFER_BYTES).use { wavOut ->
                // Reserve 44 bytes for the RIFF/WAVE header, patched once total PCM length is known.
                wavOut.write(ByteArray(WAV_HEADER_SIZE))

                val bufferInfo = MediaCodec.BufferInfo()
                var inputDone = false
                var outputDone = false
                var eosTryAgainCount = 0
                var scratchBytes = ByteArray(0)

                while (!outputDone) {
                    if (!inputDone) {
                        val inputIndex = codec.dequeueInputBuffer(CODEC_TIMEOUT_US)
                        if (inputIndex >= 0) {
                            val inputBuffer = codec.getInputBuffer(inputIndex)
                            if (inputBuffer != null) {
                                inputBuffer.clear()
                                val sampleSize = extractor.readSampleData(inputBuffer, 0)
                                if (sampleSize < 0) {
                                    codec.queueInputBuffer(
                                        inputIndex,
                                        0,
                                        0,
                                        0L,
                                        MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                                    )
                                    inputDone = true
                                } else {
                                    val presentationTimeUs = extractor.sampleTime.coerceAtLeast(0L)
                                    codec.queueInputBuffer(
                                        inputIndex,
                                        0,
                                        sampleSize,
                                        presentationTimeUs,
                                        0,
                                    )
                                    extractor.advance()
                                }
                            }
                        }
                    }

                    var draining = true
                    while (draining && !outputDone) {
                        val outputIndex = codec.dequeueOutputBuffer(bufferInfo, CODEC_TIMEOUT_US)
                        when {
                            outputIndex == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                                draining = false
                                if (inputDone) {
                                    eosTryAgainCount++
                                    if (eosTryAgainCount >= MAX_EOS_TRY_AGAIN) {
                                        outputDone = true
                                    }
                                }
                            }

                            outputIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                                val outFormat = codec.outputFormat
                                sourceSampleRate = outFormat.getIntegerOrDefault(
                                    MediaFormat.KEY_SAMPLE_RATE,
                                    sourceSampleRate,
                                )
                                sourceChannelCount = outFormat.getIntegerOrDefault(
                                    MediaFormat.KEY_CHANNEL_COUNT,
                                    sourceChannelCount,
                                )
                                pcmEncoding = getPcmEncoding(outFormat, pcmEncoding)
                                resampler.updateSourceSampleRate(sourceSampleRate)
                            }

                            outputIndex >= 0 -> {
                                eosTryAgainCount = 0
                                val isCodecConfig =
                                    (bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                                if (!isCodecConfig && bufferInfo.size > 0) {
                                    val outputBuffer = codec.getOutputBuffer(outputIndex)
                                    if (outputBuffer != null) {
                                        if (scratchBytes.size < bufferInfo.size) {
                                            scratchBytes = ByteArray(bufferInfo.size)
                                        }
                                        val dup = outputBuffer.duplicate()
                                        dup.position(bufferInfo.offset)
                                        dup.limit(bufferInfo.offset + bufferInfo.size)
                                        dup.get(scratchBytes, 0, bufferInfo.size)

                                        val monoFrames = downmixToMono(
                                            pcmBytes = scratchBytes,
                                            byteCount = bufferInfo.size,
                                            channelCount = sourceChannelCount.coerceAtLeast(1),
                                            pcmEncoding = pcmEncoding,
                                        )
                                        totalOutputSamples += resampler.process(monoFrames, wavOut)
                                    }
                                }

                                codec.releaseOutputBuffer(outputIndex, false)

                                if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                                    outputDone = true
                                }
                            }
                        }
                    }
                }

                totalOutputSamples += resampler.flush(wavOut)
                wavOut.flush()
            }

            val dataByteCount = totalOutputSamples * (TARGET_BITS_PER_SAMPLE / 8)
            writeWavHeader(
                file = outputFile,
                dataByteCount = dataByteCount,
                sampleRate = TARGET_SAMPLE_RATE,
                channelCount = TARGET_CHANNELS,
                bitsPerSample = TARGET_BITS_PER_SAMPLE,
            )

            succeeded = true
            val durationMs = (totalOutputSamples * 1000L) / TARGET_SAMPLE_RATE
            return DecodeResult(
                outputPath = outputFile.absolutePath,
                durationMs = durationMs,
                sampleRate = TARGET_SAMPLE_RATE,
                channelCount = TARGET_CHANNELS,
                sampleCount = totalOutputSamples,
            )
        } finally {
            try {
                codec?.stop()
            } catch (_: RuntimeException) {
            }
            try {
                codec?.release()
            } catch (_: RuntimeException) {
            }
            try {
                extractor.release()
            } catch (_: RuntimeException) {
            }
            if (!succeeded && outputFile.exists()) {
                outputFile.delete()
            }
        }
    }

    private data class AudioTrackSelection(
        val trackIndex: Int,
        val format: MediaFormat,
        val mime: String,
    )

    private fun selectAudioTrack(extractor: MediaExtractor): AudioTrackSelection? {
        for (i in 0 until extractor.trackCount) {
            val format = extractor.getTrackFormat(i)
            val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith("audio/")) {
                return AudioTrackSelection(i, format, mime)
            }
        }
        return null
    }

    private fun MediaFormat.getIntegerOrDefault(key: String, defaultValue: Int): Int {
        return if (containsKey(key)) {
            try {
                getInteger(key)
            } catch (_: RuntimeException) {
                defaultValue
            }
        } else {
            defaultValue
        }
    }

    private fun getPcmEncoding(
        format: MediaFormat,
        fallback: Int = AudioFormat.ENCODING_PCM_16BIT,
    ): Int {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
            format.containsKey(MediaFormat.KEY_PCM_ENCODING)
        ) {
            return format.getIntegerOrDefault(MediaFormat.KEY_PCM_ENCODING, fallback)
        }
        return fallback
    }

    /**
     * Converts interleaved PCM samples ([AudioFormat.ENCODING_PCM_16BIT],
     * [AudioFormat.ENCODING_PCM_FLOAT], or [AudioFormat.ENCODING_PCM_8BIT])
     * into mono float samples scaled to [-32768f, 32767f].
     */
    internal fun downmixToMono(
        pcmBytes: ByteArray,
        byteCount: Int,
        channelCount: Int,
        pcmEncoding: Int,
    ): FloatArray {
        val channels = channelCount.coerceAtLeast(1)
        return when (pcmEncoding) {
            AudioFormat.ENCODING_PCM_FLOAT -> {
                val bytesPerFrame = 4 * channels
                val frameCount = byteCount / bytesPerFrame
                val mono = FloatArray(frameCount)
                val bb = ByteBuffer.wrap(pcmBytes, 0, frameCount * bytesPerFrame)
                    .order(ByteOrder.LITTLE_ENDIAN)
                for (frame in 0 until frameCount) {
                    var sum = 0f
                    for (ch in 0 until channels) {
                        sum += bb.float
                    }
                    mono[frame] = (sum / channels) * 32767f
                }
                mono
            }

            AudioFormat.ENCODING_PCM_8BIT -> {
                val bytesPerFrame = channels
                val frameCount = byteCount / bytesPerFrame
                val mono = FloatArray(frameCount)
                var offset = 0
                for (frame in 0 until frameCount) {
                    var sum = 0f
                    for (ch in 0 until channels) {
                        val unsigned = pcmBytes[offset++].toInt() and 0xFF
                        sum += (unsigned - 128) * 256f
                    }
                    mono[frame] = sum / channels
                }
                mono
            }

            else -> {
                // Default: ENCODING_PCM_16BIT (little-endian signed 16-bit PCM)
                val bytesPerFrame = 2 * channels
                val frameCount = byteCount / bytesPerFrame
                val mono = FloatArray(frameCount)
                var offset = 0
                for (frame in 0 until frameCount) {
                    var sum = 0f
                    for (ch in 0 until channels) {
                        val lo = pcmBytes[offset++].toInt() and 0xFF
                        val hi = pcmBytes[offset++].toInt()
                        val sample = (hi shl 8) or lo
                        sum += sample.toFloat()
                    }
                    mono[frame] = sum / channels
                }
                mono
            }
        }
    }

    /**
     * Stateful streaming linear resampler preserving fractional phase and the
     * boundary sample across arbitrary input chunk sizes.
     */
    internal class StreamingLinearResampler(
        sourceSampleRate: Int,
        private val targetSampleRate: Int,
    ) {
        private var step: Double = sourceSampleRate.coerceAtLeast(1).toDouble() / targetSampleRate
        private var phase: Double = 0.0
        private var prevSample: Float = 0f
        private var hasPrevSample: Boolean = false
        private val writeScratch = ByteArray(4096)

        fun updateSourceSampleRate(newSourceSampleRate: Int) {
            if (newSourceSampleRate > 0) {
                step = newSourceSampleRate.toDouble() / targetSampleRate
            }
        }

        fun process(mono: FloatArray, out: OutputStream): Long {
            val n = mono.size
            if (n == 0) return 0L

            var writtenSamples = 0L
            var scratchPos = 0

            val limit = (n - 1).toDouble()
            while (phase < limit) {
                val interpolated = if (phase < 0.0) {
                    val frac = (phase + 1.0).toFloat()
                    val s0 = if (hasPrevSample) prevSample else mono[0]
                    val s1 = mono[0]
                    s0 + (s1 - s0) * frac
                } else {
                    val idx = floor(phase).toInt()
                    val frac = (phase - idx).toFloat()
                    val s0 = mono[idx]
                    val s1 = mono[idx + 1]
                    s0 + (s1 - s0) * frac
                }

                val pcm16 = (if (interpolated.isFinite()) interpolated.roundToInt() else 0)
                    .coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt())
                writeScratch[scratchPos++] = (pcm16 and 0xFF).toByte()
                writeScratch[scratchPos++] = ((pcm16 ushr 8) and 0xFF).toByte()
                writtenSamples++

                if (scratchPos >= writeScratch.size) {
                    out.write(writeScratch, 0, scratchPos)
                    scratchPos = 0
                }

                phase += step
            }

            if (scratchPos > 0) {
                out.write(writeScratch, 0, scratchPos)
            }

            prevSample = mono[n - 1]
            hasPrevSample = true
            phase -= n.toDouble()
            return writtenSamples
        }

        fun flush(out: OutputStream): Long {
            if (!hasPrevSample) return 0L
            var writtenSamples = 0L
            var scratchPos = 0
            while (phase >= -1.0 && phase < 0.0) {
                val pcm16 = (if (prevSample.isFinite()) prevSample.roundToInt() else 0)
                    .coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt())
                writeScratch[scratchPos++] = (pcm16 and 0xFF).toByte()
                writeScratch[scratchPos++] = ((pcm16 ushr 8) and 0xFF).toByte()
                writtenSamples++
                if (scratchPos >= writeScratch.size) {
                    out.write(writeScratch, 0, scratchPos)
                    scratchPos = 0
                }
                phase += step
            }
            if (scratchPos > 0) {
                out.write(writeScratch, 0, scratchPos)
            }
            return writtenSamples
        }
    }

    private fun writeWavHeader(
        file: File,
        dataByteCount: Long,
        sampleRate: Int,
        channelCount: Int,
        bitsPerSample: Int,
    ) {
        val clampedDataBytes = dataByteCount.coerceIn(0L, 0xFFFFFFFFL - 36L)
        val riffChunkSize = clampedDataBytes + 36L
        val byteRate = sampleRate.toLong() * channelCount * (bitsPerSample / 8)
        val blockAlign = channelCount * (bitsPerSample / 8)

        val header = ByteBuffer.allocate(WAV_HEADER_SIZE).order(ByteOrder.LITTLE_ENDIAN)
        header.put('R'.code.toByte())
        header.put('I'.code.toByte())
        header.put('F'.code.toByte())
        header.put('F'.code.toByte())
        header.putInt(riffChunkSize.toInt())
        header.put('W'.code.toByte())
        header.put('A'.code.toByte())
        header.put('V'.code.toByte())
        header.put('E'.code.toByte())
        header.put('f'.code.toByte())
        header.put('m'.code.toByte())
        header.put('t'.code.toByte())
        header.put(' '.code.toByte())
        header.putInt(16) // PCM fmt chunk size
        header.putShort(1.toShort()) // AudioFormat = 1 (PCM)
        header.putShort(channelCount.toShort())
        header.putInt(sampleRate)
        header.putInt(byteRate.toInt())
        header.putShort(blockAlign.toShort())
        header.putShort(bitsPerSample.toShort())
        header.put('d'.code.toByte())
        header.put('a'.code.toByte())
        header.put('t'.code.toByte())
        header.put('a'.code.toByte())
        header.putInt(clampedDataBytes.toInt())

        RandomAccessFile(file, "rw").use { raf ->
            raf.seek(0L)
            raf.write(header.array())
        }
    }
}
