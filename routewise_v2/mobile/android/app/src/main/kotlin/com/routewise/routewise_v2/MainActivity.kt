package com.routewise.routewise_v2

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.os.Bundle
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
    private val voiceChannelName = "routewise_v2/voice"
    private val micPermissionCode = 4102

    private var voiceChannel: MethodChannel? = null
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var speechRecognizer: SpeechRecognizer? = null
    private var pendingMicResult: MethodChannel.Result? = null
    private val completedUtterances = HashSet<String>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        tts = TextToSpeech(this, this)

        voiceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, voiceChannelName)
        voiceChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "speak" -> {
                    val text = call.argument<String>("text")?.trim().orEmpty()
                    if (text.isEmpty() || !ttsReady) {
                        result.success(false)
                    } else {
                        val utteranceId = UUID.randomUUID().toString()
                        val status = tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, utteranceId)
                        if (status == TextToSpeech.ERROR) {
                            notifySpeechDone(utteranceId, true)
                            result.success(false)
                        } else {
                            result.success(true)
                        }
                    }
                }
                "stopSpeaking" -> {
                    tts?.stop()
                    result.success(true)
                }
                "requestMicPermission" -> {
                    if (hasMicPermission()) {
                        result.success(true)
                    } else {
                        pendingMicResult = result
                        ActivityCompat.requestPermissions(
                            this,
                            arrayOf(Manifest.permission.RECORD_AUDIO),
                            micPermissionCode,
                        )
                    }
                }
                "startListening" -> {
                    if (!hasMicPermission()) {
                        result.error("PERMISSION_DENIED", "Microphone permission is required.", null)
                    } else if (!SpeechRecognizer.isRecognitionAvailable(this)) {
                        result.error("UNAVAILABLE", "Speech recognition is unavailable on this device.", null)
                    } else {
                        startAndroidSpeechRecognition()
                        result.success(true)
                    }
                }
                "stopListening" -> {
                    speechRecognizer?.stopListening()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onInit(status: Int) {
        if (status != TextToSpeech.SUCCESS) {
            ttsReady = false
            return
        }
        tts?.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build(),
        )
        tts?.language = Locale.US
        tts?.setOnUtteranceProgressListener(
            object : UtteranceProgressListener() {
                override fun onStart(utteranceId: String?) {}
                override fun onDone(utteranceId: String?) {
                    notifySpeechDone(utteranceId, false)
                }
                @Deprecated("Deprecated in Java")
                override fun onError(utteranceId: String?) {
                    notifySpeechDone(utteranceId, true)
                }
                override fun onError(utteranceId: String?, errorCode: Int) {
                    notifySpeechDone(utteranceId, true)
                }
                override fun onStop(utteranceId: String?, interrupted: Boolean) {
                    notifySpeechDone(utteranceId, false)
                }
            },
        )
        ttsReady = true
    }

    private fun notifySpeechDone(utteranceId: String?, isError: Boolean) {
        val id = utteranceId ?: "default"
        synchronized(completedUtterances) {
            if (!completedUtterances.add(id)) return
            if (completedUtterances.size > 64) completedUtterances.clear()
        }
        runOnUiThread {
            voiceChannel?.invokeMethod(
                "onSpeechFinished",
                mapOf("utteranceId" to id, "error" to isError),
            )
        }
    }

    private fun hasMicPermission(): Boolean {
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == micPermissionCode) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingMicResult?.success(granted)
            pendingMicResult = null
        }
    }

    private fun startAndroidSpeechRecognition() {
        runOnUiThread {
            tts?.stop()
            speechRecognizer?.destroy()
            val recognizer = SpeechRecognizer.createSpeechRecognizer(this)
            speechRecognizer = recognizer
            recognizer.setRecognitionListener(
                object : RecognitionListener {
                    override fun onReadyForSpeech(params: Bundle?) {
                        voiceChannel?.invokeMethod("onListeningState", mapOf("listening" to true))
                    }
                    override fun onBeginningOfSpeech() {}
                    override fun onRmsChanged(rmsdB: Float) {}
                    override fun onBufferReceived(buffer: ByteArray?) {}
                    override fun onEndOfSpeech() {
                        voiceChannel?.invokeMethod("onListeningState", mapOf("listening" to false))
                    }
                    override fun onError(error: Int) {
                        voiceChannel?.invokeMethod("onListeningError", mapOf("code" to error))
                    }
                    override fun onResults(results: Bundle?) {
                        val matches = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        val text = matches?.firstOrNull().orEmpty()
                        voiceChannel?.invokeMethod(
                            "onTranscript",
                            mapOf("text" to text, "final" to true),
                        )
                    }
                    override fun onPartialResults(partialResults: Bundle?) {
                        val matches = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        val text = matches?.firstOrNull().orEmpty()
                        if (text.isNotEmpty()) {
                            voiceChannel?.invokeMethod(
                                "onTranscript",
                                mapOf("text" to text, "final" to false),
                            )
                        }
                    }
                    override fun onEvent(eventType: Int, params: Bundle?) {}
                },
            )
            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            }
            recognizer.startListening(intent)
        }
    }

    override fun onDestroy() {
        speechRecognizer?.destroy()
        tts?.stop()
        tts?.shutdown()
        super.onDestroy()
    }
}
