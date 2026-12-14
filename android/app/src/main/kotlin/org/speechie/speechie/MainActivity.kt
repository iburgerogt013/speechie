package org.speechie.speechie

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.util.Log
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Executors

class MainActivity : FlutterFragmentActivity() {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val shareCopyExecutor = Executors.newSingleThreadExecutor()
    private val decodeExecutor = Executors.newFixedThreadPool(2)

    private val pendingLock = Any()
    private val pendingSharedPaths = mutableListOf<String>()

    @Volatile
    private var shareEventSink: EventChannel.EventSink? = null

    private var methodChannel: MethodChannel? = null
    private var shareEventChannel: EventChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) {
            handleIncomingIntent(intent, isInitial = true)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent, isInitial = false)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val messenger = flutterEngine.dartExecutor.binaryMessenger

        methodChannel = MethodChannel(messenger, PLATFORM_CHANNEL).apply {
            setMethodCallHandler(::handleMethodCall)
        }

        shareEventChannel = EventChannel(messenger, SHARE_EVENTS_CHANNEL).apply {
            setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    shareEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    shareEventSink = null
                }
            })
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        shareEventChannel?.setStreamHandler(null)
        shareEventChannel = null
        shareEventSink = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        shareEventSink = null
        shareCopyExecutor.shutdown()
        decodeExecutor.shutdown()
        super.onDestroy()
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            METHOD_START_FOREGROUND_RECORDING -> {
                val title = extractStringArg(call, "title")
                try {
                    RecordingForegroundService.start(applicationContext, title)
                    result.success(true)
                } catch (e: Exception) {
                    result.error(
                        "FOREGROUND_SERVICE_ERROR",
                        e.message ?: "Failed to start recording foreground service",
                        null,
                    )
                }
            }

            METHOD_UPDATE_FOREGROUND_RECORDING -> {
                val title = extractStringArg(call, "title")
                val elapsedMs = call.argument<Number>("elapsedMs")?.toLong()
                val isPaused = call.argument<Boolean>("isPaused")
                RecordingForegroundService.update(
                    context = applicationContext,
                    title = title,
                    elapsedMs = elapsedMs,
                    isPaused = isPaused,
                )
                result.success(true)
            }

            METHOD_STOP_FOREGROUND_RECORDING -> {
                RecordingForegroundService.stop(applicationContext)
                result.success(true)
            }

            METHOD_GET_INITIAL_SHARED_AUDIO_PATHS -> {
                // Run on the FIFO shareCopyExecutor so any in-flight cold-start copy completes first.
                shareCopyExecutor.execute {
                    val paths = synchronized(pendingLock) {
                        val snapshot = pendingSharedPaths.toList()
                        pendingSharedPaths.clear()
                        snapshot
                    }
                    mainHandler.post {
                        result.success(paths)
                    }
                }
            }

            METHOD_DECODE_AUDIO_TO_WAV_16K -> {
                val inputPath = call.argument<String>("inputPath")?.trim()
                val outputPath = call.argument<String>("outputPath")?.trim()
                if (inputPath.isNullOrEmpty() || outputPath.isNullOrEmpty()) {
                    result.error(
                        "INVALID_ARGS",
                        "Both inputPath and outputPath must be non-empty strings.",
                        null,
                    )
                    return
                }

                decodeExecutor.execute {
                    try {
                        val decoded = AndroidAudioDecoder.decodeToWav16k(inputPath, outputPath)
                        val payload = mapOf(
                            "path" to decoded.outputPath,
                            "durationMs" to decoded.durationMs,
                            "sampleRate" to decoded.sampleRate,
                            "channelCount" to decoded.channelCount,
                            "sampleCount" to decoded.sampleCount,
                        )
                        mainHandler.post {
                            result.success(payload)
                        }
                    } catch (e: Exception) {
                        Log.e(TAG, "Audio decode failed for $inputPath", e)
                        mainHandler.post {
                            result.error(
                                "DECODE_ERROR",
                                e.message ?: "Failed to decode audio file to 16 kHz WAV.",
                                null,
                            )
                        }
                    }
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun extractStringArg(call: MethodCall, key: String): String? {
        return when (val args = call.arguments) {
            is String -> args
            is Map<*, *> -> args[key] as? String
            else -> null
        }
    }

    private fun handleIncomingIntent(intent: Intent?, isInitial: Boolean) {
        if (intent == null) return
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) {
            return
        }

        val action = intent.action ?: return
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) {
            return
        }

        val uris = extractSharedUris(intent)
        if (uris.isEmpty()) return

        val intentType = intent.type
        shareCopyExecutor.execute {
            val copiedPaths = mutableListOf<String>()
            for (uri in uris) {
                val resolvedMime = resolveMimeType(uri, intentType)
                if (!isSupportedMediaMime(resolvedMime)) {
                    Log.w(TAG, "Skipping unsupported shared URI ($resolvedMime): $uri")
                    continue
                }
                try {
                    val localFile = copyUriToCache(uri, resolvedMime)
                    if (localFile != null) {
                        copiedPaths.add(localFile.absolutePath)
                    }
                } catch (e: Exception) {
                    Log.e(TAG, "Failed to copy shared URI to cache: $uri", e)
                }
            }

            if (copiedPaths.isEmpty()) return@execute

            if (isInitial) {
                synchronized(pendingLock) {
                    pendingSharedPaths.addAll(copiedPaths)
                }
            } else {
                mainHandler.post {
                    val sink = shareEventSink
                    if (sink != null) {
                        sink.success(copiedPaths)
                    } else {
                        synchronized(pendingLock) {
                            pendingSharedPaths.addAll(copiedPaths)
                        }
                    }
                }
            }
        }
    }

    private fun extractSharedUris(intent: Intent): List<Uri> {
        val uris = LinkedHashSet<Uri>()

        when (intent.action) {
            Intent.ACTION_SEND -> {
                getParcelableUriExtra(intent, Intent.EXTRA_STREAM)?.let { uris.add(it) }
            }

            Intent.ACTION_SEND_MULTIPLE -> {
                getParcelableUriListExtra(intent, Intent.EXTRA_STREAM)?.forEach { uri ->
                    uris.add(uri)
                }
            }
        }

        val clipData = intent.clipData
        if (clipData != null) {
            for (i in 0 until clipData.itemCount) {
                clipData.getItemAt(i)?.uri?.let { uris.add(it) }
            }
        }

        return uris.toList()
    }

    private fun getParcelableUriExtra(intent: Intent, name: String): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(name, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra<Uri>(name)
        }
    }

    private fun getParcelableUriListExtra(intent: Intent, name: String): ArrayList<Uri>? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(name, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableArrayListExtra<Uri>(name)
        }
    }

    private fun resolveMimeType(uri: Uri, fallbackIntentType: String?): String? {
        val resolverType = try {
            contentResolver.getType(uri)
        } catch (_: Exception) {
            null
        }
        if (!resolverType.isNullOrBlank()) {
            return resolverType.lowercase(Locale.US)
        }
        if (!fallbackIntentType.isNullOrBlank()) {
            return fallbackIntentType.lowercase(Locale.US)
        }
        val ext = MimeTypeMap.getFileExtensionFromUrl(uri.toString())
        if (!ext.isNullOrBlank()) {
            return MimeTypeMap.getSingleton()
                .getMimeTypeFromExtension(ext.lowercase(Locale.US))
                ?.lowercase(Locale.US)
        }
        return null
    }

    private fun isSupportedMediaMime(mimeType: String?): Boolean {
        if (mimeType.isNullOrBlank()) return false
        return mimeType.startsWith("audio/") || mimeType.startsWith("video/")
    }

    @Throws(IOException::class)
    private fun copyUriToCache(uri: Uri, mimeType: String?): File? {
        val rawName = resolveDisplayName(uri)
        val fileName = buildSafeFilename(rawName, mimeType)

        // Store in a unique subfolder so Dart preserves the exact original filename
        // via basename(path) without name collisions across repeated shares.
        val sharedRoot = File(cacheDir, SHARED_MEDIA_CACHE_DIR)
        val sessionDir = File(sharedRoot, UUID.randomUUID().toString())
        if (!sessionDir.exists() && !sessionDir.mkdirs()) {
            throw IOException("Failed to create shared media cache dir: ${sessionDir.absolutePath}")
        }

        val targetFile = File(sessionDir, fileName)
        val inputStream = when (uri.scheme?.lowercase(Locale.US)) {
            "file" -> {
                val sourcePath = uri.path ?: return null
                FileInputStream(File(sourcePath))
            }

            else -> contentResolver.openInputStream(uri)
        } ?: return null

        var completed = false
        try {
            inputStream.use { input ->
                FileOutputStream(targetFile).use { output ->
                    val buffer = ByteArray(COPY_BUFFER_BYTES)
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        if (read > 0) {
                            output.write(buffer, 0, read)
                        }
                    }
                    output.flush()
                }
            }
            completed = true
            return targetFile
        } finally {
            if (!completed && targetFile.exists()) {
                targetFile.delete()
            }
        }
    }

    private fun resolveDisplayName(uri: Uri): String? {
        if (uri.scheme.equals("content", ignoreCase = true)) {
            try {
                contentResolver.query(
                    uri,
                    arrayOf(OpenableColumns.DISPLAY_NAME),
                    null,
                    null,
                    null,
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val colIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (colIndex >= 0) {
                            val name = cursor.getString(colIndex)
                            if (!name.isNullOrBlank()) {
                                return name
                            }
                        }
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "Unable to query DISPLAY_NAME for $uri", e)
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/')
    }

    private fun buildSafeFilename(rawName: String?, mimeType: String?): String {
        val cleaned = (rawName ?: "")
            .replace('\\', '/')
            .substringAfterLast('/')
            .replace(Regex("[\\x00-\\x1F<>:\"|?*]"), "_")
            .replace("..", "_")
            .trim()
            .trimStart('.')

        val baseName = if (cleaned.isNotEmpty()) cleaned else "shared_media"
        val hasExtension = baseName.indexOf('.') in 1 until (baseName.length - 1)
        if (hasExtension) {
            return baseName
        }

        val inferredExt = inferExtension(mimeType)
        return if (inferredExt != null) "$baseName.$inferredExt" else baseName
    }

    private fun inferExtension(mimeType: String?): String? {
        if (mimeType.isNullOrBlank()) return null
        val normalized = mimeType.substringBefore(';').trim().lowercase(Locale.US)
        return when (normalized) {
            "audio/mp4", "audio/x-m4a", "audio/m4a" -> "m4a"
            "audio/mpeg", "audio/mp3" -> "mp3"
            "audio/aac", "audio/aacp" -> "aac"
            "audio/ogg", "audio/opus" -> "ogg"
            "audio/wav", "audio/x-wav", "audio/vnd.wave" -> "wav"
            "audio/flac" -> "flac"
            "audio/webm" -> "webm"
            "audio/3gpp" -> "3gp"
            "video/mp4" -> "mp4"
            "video/webm" -> "webm"
            "video/3gpp" -> "3gp"
            "video/quicktime" -> "mov"
            else -> MimeTypeMap.getSingleton().getExtensionFromMimeType(normalized)
        }
    }

    companion object {
        private const val TAG = "SpeechieMainActivity"

        const val PLATFORM_CHANNEL = "org.speechie.speechie/platform"
        const val SHARE_EVENTS_CHANNEL = "org.speechie.speechie/share_events"

        const val METHOD_START_FOREGROUND_RECORDING = "startForegroundRecording"
        const val METHOD_UPDATE_FOREGROUND_RECORDING = "updateForegroundRecording"
        const val METHOD_STOP_FOREGROUND_RECORDING = "stopForegroundRecording"
        const val METHOD_GET_INITIAL_SHARED_AUDIO_PATHS = "getInitialSharedAudioPaths"
        const val METHOD_DECODE_AUDIO_TO_WAV_16K = "decodeAudioToWav16k"

        private const val SHARED_MEDIA_CACHE_DIR = "shared_media"
        private const val COPY_BUFFER_BYTES = 16_384
    }
}
