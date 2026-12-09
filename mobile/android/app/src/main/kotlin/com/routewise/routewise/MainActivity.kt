package com.routewise.routewise

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.UUID

class MainActivity : FlutterActivity(), TextToSpeech.OnInitListener {
    companion object {
        private const val HANDOFF_CHANNEL = "routewise/navigation_handoff"
        private const val VOICE_CHANNEL = "routewise/voice"
        private const val AUTH_CHANNEL = "routewise/auth"
        private const val REQ_RECORD_AUDIO = 4206
    }

    private var voiceChannel: MethodChannel? = null
    private lateinit var authHelper: FirebaseAuthHelper
    private var speechRecognizer: SpeechRecognizer? = null
    private var isListeningActive: Boolean = false
    private var tts: TextToSpeech? = null
    private var ttsInitializing: Boolean = false
    private var ttsReady: Boolean = false
    private var pendingSpeechText: String? = null
    private var pendingStartListenResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ttsInitializing = true
        ttsReady = false
        tts = TextToSpeech(this, this)
        authHelper = FirebaseAuthHelper(this)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUTH_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "currentSession" -> authHelper.getCurrentSession(result)
                    "signInWithGoogle" -> authHelper.signInWithGoogle(result)
                    "signOut" -> authHelper.signOut(result)
                    "deleteAuthAccount" -> authHelper.deleteAuthAccount(result)
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, HANDOFF_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "openGoogleMapsLeg") {
                    val lat = call.argument<Double>("latitude")
                    val lng = call.argument<Double>("longitude")
                    val label = call.argument<String>("label") ?: "Destination"
                    if (lat == null || lng == null) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    result.success(launchNavigationIntent(lat, lng, label))
                } else {
                    result.notImplemented()
                }
            }

        voiceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VOICE_CHANNEL)
        voiceChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "startListening" -> handleStartListening(result)
                "stopListening" -> {
                    runOnUiThread {
                        isListeningActive = false
                        speechRecognizer?.stopListening()
                    }
                    result.success(true)
                }
                "speak" -> {
                    val text = call.argument<String>("text") ?: ""
                    when {
                        text.isBlank() -> result.success(false)
                        ttsReady -> {
                            speakNow(text)
                            result.success(true)
                        }
                        ttsInitializing -> {
                            // Queue latest speech until TextToSpeech.onInit finishes.
                            pendingSpeechText = text
                            result.success(true)
                        }
                        else -> result.success(false)
                    }
                }
                "stopSpeaking" -> {
                    pendingSpeechText = null
                    tts?.stop()
                    runOnUiThread {
                        voiceChannel?.invokeMethod("onTtsCompleted", null)
                    }
                    result.success(true)
                }
                "openAppSettings" -> {
                    result.success(openAppSettingsScreen())
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun speakNow(text: String) {
        val utteranceId = UUID.randomUUID().toString()
        tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, utteranceId)
    }

    override fun onInit(status: Int) {
        ttsInitializing = false
        if (status != TextToSpeech.SUCCESS) {
            ttsReady = false
            pendingSpeechText = null
            runOnUiThread {
                voiceChannel?.invokeMethod("onTtsCompleted", null)
            }
            return
        }

        val defaultLangStatus = tts?.setLanguage(Locale.getDefault())
            ?: TextToSpeech.LANG_NOT_SUPPORTED
        var langAvailable = defaultLangStatus != TextToSpeech.LANG_MISSING_DATA &&
            defaultLangStatus != TextToSpeech.LANG_NOT_SUPPORTED
        if (!langAvailable) {
            val fallbackStatus = tts?.setLanguage(Locale.US)
                ?: TextToSpeech.LANG_NOT_SUPPORTED
            langAvailable = fallbackStatus != TextToSpeech.LANG_MISSING_DATA &&
                fallbackStatus != TextToSpeech.LANG_NOT_SUPPORTED
        }

        if (!langAvailable) {
            ttsReady = false
            pendingSpeechText = null
            runOnUiThread {
                voiceChannel?.invokeMethod("onTtsCompleted", null)
            }
            return
        }

        tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) {
                runOnUiThread {
                    voiceChannel?.invokeMethod("onTtsStarted", null)
                }
            }

            override fun onDone(utteranceId: String?) {
                runOnUiThread {
                    voiceChannel?.invokeMethod("onTtsCompleted", null)
                }
            }

            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) {
                runOnUiThread {
                    voiceChannel?.invokeMethod("onTtsCompleted", null)
                }
            }
        })
        ttsReady = true

        val queued = pendingSpeechText
        pendingSpeechText = null
        if (!queued.isNullOrBlank()) {
            speakNow(queued)
        }
    }

    private fun handleStartListening(result: MethodChannel.Result) {
        // Prevent concurrent permission prompts from overwriting an unresolved result.
        if (pendingStartListenResult != null) {
            result.success(
                mapOf(
                    "started" to false,
                    "permanentlyDenied" to false,
                    "error" to "Microphone permission request is already in progress."
                )
            )
            return
        }

        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            pendingStartListenResult = result
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.RECORD_AUDIO),
                REQ_RECORD_AUDIO
            )
            return
        }
        startNativeSpeechRecognition(result)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_RECORD_AUDIO) {
            val callback = pendingStartListenResult
            pendingStartListenResult = null
            if (callback != null) {
                val granted = grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
                if (granted) {
                    startNativeSpeechRecognition(callback)
                } else {
                    val permanentlyDenied = !ActivityCompat.shouldShowRequestPermissionRationale(
                        this,
                        Manifest.permission.RECORD_AUDIO
                    )
                    val msg = if (permanentlyDenied) {
                        "Microphone permission is permanently denied. Open App Settings to enable it, or type commands below."
                    } else {
                        "Microphone permission denied. You can still type commands below."
                    }
                    callback.success(
                        mapOf(
                            "started" to false,
                            "permanentlyDenied" to permanentlyDenied,
                            "error" to msg
                        )
                    )
                }
            }
        }
    }

    private fun startNativeSpeechRecognition(result: MethodChannel.Result) {
        if (!SpeechRecognizer.isRecognitionAvailable(this)) {
            result.success(
                mapOf(
                    "started" to false,
                    "permanentlyDenied" to false,
                    "error" to "Speech recognition is unavailable on this device. Type a command below."
                )
            )
            return
        }
        runOnUiThread {
            speechRecognizer?.destroy()
            val recognizer = SpeechRecognizer.createSpeechRecognizer(this)
            speechRecognizer = recognizer
            isListeningActive = true
            recognizer.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}

                override fun onError(error: Int) {
                    isListeningActive = false
                    voiceChannel?.invokeMethod(
                        "onSttError",
                        mapOf("message" to "Could not recognize speech (code $error). Try again or type your request.")
                    )
                }

                override fun onResults(results: Bundle?) {
                    isListeningActive = false
                    val matches = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    val transcript = matches?.firstOrNull() ?: ""
                    val scores = results?.getFloatArray(SpeechRecognizer.CONFIDENCE_SCORES)
                    val rawScore = scores?.firstOrNull()
                    val payload = mutableMapOf<String, Any>(
                        "transcript" to transcript,
                        "isFinal" to true
                    )
                    if (rawScore != null && rawScore.isFinite() && rawScore in 0.0f..1.0f) {
                        payload["confidence"] = rawScore.toDouble()
                    }
                    voiceChannel?.invokeMethod("onSttResult", payload)
                }

                override fun onPartialResults(partialResults: Bundle?) {
                    val matches = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    val transcript = matches?.firstOrNull() ?: ""
                    if (transcript.isNotBlank()) {
                        voiceChannel?.invokeMethod(
                            "onSttResult",
                            mapOf("transcript" to transcript, "isFinal" to false)
                        )
                    }
                }

                override fun onEvent(eventType: Int, params: Bundle?) {}
            })

            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(
                    RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                    RecognizerIntent.LANGUAGE_MODEL_FREE_FORM
                )
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            }
            recognizer.startListening(intent)
            result.success(mapOf("started" to true, "permanentlyDenied" to false))
        }
    }

    override fun onStop() {
        // Stop active STT and TTS when backgrounded, keeping TTS initialized for resume.
        if (isListeningActive || speechRecognizer != null) {
            isListeningActive = false
            speechRecognizer?.cancel()
            speechRecognizer?.destroy()
            speechRecognizer = null
            voiceChannel?.invokeMethod("onSttStopped", null)
        }
        pendingSpeechText = null
        tts?.stop()
        voiceChannel?.invokeMethod("onTtsCompleted", null)
        super.onStop()
    }

    override fun onDestroy() {
        isListeningActive = false
        speechRecognizer?.destroy()
        speechRecognizer = null
        pendingSpeechText = null
        tts?.stop()
        tts?.shutdown()
        tts = null
        ttsReady = false
        ttsInitializing = false
        super.onDestroy()
    }

    private fun openAppSettingsScreen(): Boolean {
        val intent = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", packageName, null)
        ).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return try {
            startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    private fun launchNavigationIntent(lat: Double, lng: Double, label: String): Boolean {
        val navIntent = Intent(
            Intent.ACTION_VIEW,
            Uri.parse("google.navigation:q=$lat,$lng")
        ).apply {
            setPackage("com.google.android.apps.maps")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        try {
            startActivity(navIntent)
            return true
        } catch (_: ActivityNotFoundException) {
            // Fall back to generic geo URI or browser directions URL.
        }

        val encodedLabel = Uri.encode(label)
        val geoIntent = Intent(
            Intent.ACTION_VIEW,
            Uri.parse("geo:$lat,$lng?q=$lat,$lng($encodedLabel)")
        ).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        try {
            startActivity(geoIntent)
            return true
        } catch (_: ActivityNotFoundException) {
            // Final fallback: HTTPS directions URL.
        }

        val webIntent = Intent(
            Intent.ACTION_VIEW,
            Uri.parse("https://www.google.com/maps/dir/?api=1&destination=$lat,$lng")
        ).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return try {
            startActivity(webIntent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }
}
