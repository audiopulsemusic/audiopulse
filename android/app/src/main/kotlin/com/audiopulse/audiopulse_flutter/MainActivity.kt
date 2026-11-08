package com.audiopulse.audiopulse_flutter

import android.app.SearchManager
import android.content.Intent
import android.os.Bundle
import android.provider.MediaStore
import androidx.annotation.NonNull
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity: AudioServiceActivity() {
    private val APPLE_CHANNEL = "com.audiopulse/apple_music"
    private val SCRAPER_METHOD_CHANNEL = "com.audiopulse/media_scraper"
    private val VOICE_SEARCH_CHANNEL = "com.audiopulse/voice_search"

    private var voiceChannel: MethodChannel? = null
    private var pendingVoiceSearch: Map<String, Any?>? = null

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
    }
}
