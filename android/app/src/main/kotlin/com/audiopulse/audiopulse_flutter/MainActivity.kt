package com.audiopulse.audiopulse_flutter

import android.app.Activity
import android.app.SearchManager
import android.content.Intent
import android.os.Bundle
import android.provider.MediaStore
import androidx.annotation.NonNull
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class MainActivity: AudioServiceActivity() {
    private val APPLE_CHANNEL = "com.audiopulse/apple_music"
    private val SCRAPER_METHOD_CHANNEL = "com.audiopulse/media_scraper"
    private val VOICE_SEARCH_CHANNEL = "com.audiopulse/voice_search"
    private val CSV_CHANNEL = "com.audiopulse/library_csv"

    private val REQ_EXPORT_CSV = 4101
    private val REQ_PICK_CSV = 4102
    private val MAX_CSV_BYTES = 2 * 1024 * 1024

    private var voiceChannel: MethodChannel? = null
    private var pendingVoiceSearch: Map<String, Any?>? = null
    private var pendingCsvResult: MethodChannel.Result? = null
    private var pendingCsvExportContent: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        captureVoiceSearchIntent(intent, dispatchLive = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureVoiceSearchIntent(intent, dispatchLive = true)
    }

    private fun captureVoiceSearchIntent(intent: Intent?, dispatchLive: Boolean) {
        if (intent?.action != MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH) return
        val query = intent.getStringExtra(SearchManager.QUERY) ?: ""
        val extrasMap = mutableMapOf<String, String>()
        val bundle = intent.extras
        if (bundle != null) {
            val knownKeys = listOf(
                MediaStore.EXTRA_MEDIA_FOCUS,
                MediaStore.EXTRA_MEDIA_ARTIST,
                MediaStore.EXTRA_MEDIA_ALBUM,
                MediaStore.EXTRA_MEDIA_TITLE,
                // Clé historique toujours émise par Google Assistant pour les playlists
                "android.intent.extra.playlist",
                MediaStore.EXTRA_MEDIA_GENRE,
            )
            for (key in knownKeys) {
                val value = bundle.getString(key)
                if (!value.isNullOrBlank()) {
                    extrasMap[key] = value
                }
            }
        }
        val payload = mapOf<String, Any?>(
            "query" to query,
            "extras" to extrasMap,
        )
        // Neutralise l'action pour éviter un re-déclenchement lors d'une rotation d'écran
        intent.action = Intent.ACTION_MAIN

        val channel = voiceChannel
        if (dispatchLive && channel != null) {
            channel.invokeMethod("onVoiceSearch", payload)
        } else {
            pendingVoiceSearch = payload
        }
    }

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Pont Google Assistant / Android Auto (MEDIA_PLAY_FROM_SEARCH)
        voiceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VOICE_SEARCH_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "consumePendingVoiceSearch") {
                    val pending = pendingVoiceSearch
                    pendingVoiceSearch = null
                    result.success(pending)
                } else {
                    result.notImplemented()
                }
            }
        }

        // Apple Music (NOT SUPPORTED ON ANDROID)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, APPLE_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "getLocalReleases") {
                result.error("NOT_SUPPORTED", "L'importation Apple Music directe n'est disponible que sur iOS et macOS.", null)
            } else {
                result.notImplemented()
            }
        }

        // MethodChannel pour le contrôle de la luminosité (écran QR Code ShareView)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SCRAPER_METHOD_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "setMaxBrightness") {
                val layoutParams = window.attributes
                layoutParams.screenBrightness = 1.0f
                window.attributes = layoutParams
                result.success(true)
            } else if (call.method == "resetBrightness") {
                val layoutParams = window.attributes
                layoutParams.screenBrightness = android.view.WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                window.attributes = layoutParams
                result.success(true)
            } else {
                result.notImplemented()
            }
        }

        // Pont natif d'export / import CSV (Storage Access Framework)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CSV_CHANNEL).setMethodCallHandler { call, result ->
            if (pendingCsvResult != null) {
                result.error("BUSY", "Une opération sur fichier est déjà en cours.", null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "exportCsv" -> {
                    val filename = (call.argument<String>("filename") ?: "audiopulse_library.csv")
                        .replace(Regex("[^a-zA-Z0-9._-]"), "_")
                    val content = call.argument<String>("content") ?: ""
                    pendingCsvResult = result
                    pendingCsvExportContent = content
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "text/csv"
                        putExtra(Intent.EXTRA_TITLE, filename)
                    }
                    startActivityForResult(intent, REQ_EXPORT_CSV)
                }
                "pickCsv" -> {
                    pendingCsvResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("text/csv", "text/comma-separated-values", "application/csv", "text/plain"))
                    }
                    startActivityForResult(intent, REQ_PICK_CSV)
                }
                else -> result.notImplemented()
            }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_EXPORT_CSV) {
            val callback = pendingCsvResult
            val content = pendingCsvExportContent
            pendingCsvResult = null
            pendingCsvExportContent = null
            val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
            if (callback == null) return
            if (uri == null || content == null) {
                callback.success(false)
                return
            }
            try {
                contentResolver.openOutputStream(uri)?.use { stream ->
                    stream.write(content.toByteArray(Charsets.UTF_8))
                }
                callback.success(true)
            } catch (e: Exception) {
                callback.error("CSV_EXPORT_ERROR", e.localizedMessage, null)
            }
        } else if (requestCode == REQ_PICK_CSV) {
            val callback = pendingCsvResult
            pendingCsvResult = null
            val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
            if (callback == null) return
            if (uri == null) {
                callback.success(null)
                return
            }
            try {
                val rawBytes = contentResolver.openInputStream(uri)?.use { input ->
                    val buffer = ByteArrayOutputStream()
                    val chunk = ByteArray(8192)
                    var total = 0
                    while (true) {
                        val read = input.read(chunk)
                        if (read == -1) break
                        total += read
                        if (total > MAX_CSV_BYTES) {
                            throw IllegalArgumentException("Fichier CSV supérieur à 2 Mo.")
                        }
                        buffer.write(chunk, 0, read)
                    }
                    buffer.toByteArray()
                }
                callback.success(rawBytes?.toString(Charsets.UTF_8))
            } catch (e: Exception) {
                callback.error("CSV_PICK_ERROR", e.localizedMessage, null)
            }
        }
    }
}
