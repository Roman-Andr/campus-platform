package io.github.romanandr.campus

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Returns text only. Never falls back to the network speech recognizer. */
internal class AndroidDictation(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "campus/dictation")
    private var pending: MethodChannel.Result? = null
    private var recognizer: SpeechRecognizer? = null
    private var permissionLanguage: String? = null
    private var permissionOutstanding = false
    private var resumed = false
    private val microphone = Any()
    private var holdsMicrophone = false

    init {
        channel.setMethodCallHandler(::handle)
    }

    private fun isAvailable(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            activity.packageManager.hasSystemFeature(PackageManager.FEATURE_MICROPHONE) &&
            SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)

    private fun hasPermission(): Boolean =
        activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "available" -> result.success(isAvailable())
            "start" -> {
                val language = when (call.arguments) {
                    "ru" -> "ru-RU"
                    "en" -> "en-US"
                    else -> {
                        result.error("unavailable", null, null)
                        return
                    }
                }
                if (!resumed || !isAvailable() || pending != null || permissionOutstanding) {
                    result.error("unavailable", null, null)
                    return
                }
                pending = result
                if (hasPermission()) {
                    start(language)
                } else {
                    permissionLanguage = language
                    permissionOutstanding = true
                    activity.requestPermissions(
                        arrayOf(Manifest.permission.RECORD_AUDIO), PERMISSION,
                    )
                }
            }
            "stop" -> {
                val active = recognizer
                if (active == null) {
                    // A stop while waiting for permission must not start capture later.
                    finish()
                } else {
                    active.stopListening()
                }
                result.success(null)
            }
            "cancel" -> {
                cancel()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    fun onPermissionResult(requestCode: Int) {
        if (requestCode != PERMISSION) return
        permissionOutstanding = false
        if (permissionLanguage == null) return
        if (hasPermission()) startAfterPermission() else finish(error = "permission")
    }

    private fun startAfterPermission() {
        // The permission result may arrive before onResume. Only capture for
        // the same outstanding request when the Activity is in the foreground.
        val language = permissionLanguage ?: return
        if (!resumed || permissionOutstanding) return
        permissionLanguage = null
        start(language)
    }

    fun resume() {
        resumed = true
        startAfterPermission()
    }

    fun pause() {
        resumed = false
        if (recognizer != null) cancel()
    }

    private fun start(language: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            finish(error = "unavailable")
            return
        }
        if (!CampusMicrophoneLease.acquire(microphone)) {
            finish(error = "unavailable")
            return
        }
        holdsMicrophone = true
        try {
            val active = SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)
            recognizer = active
            active.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onPartialResults(partialResults: Bundle?) {}
                override fun onEvent(eventType: Int, params: Bundle?) {}

                override fun onResults(results: Bundle?) {
                    if (recognizer !== active) return
                    val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                        ?.firstOrNull { it.isNotBlank() }
                    if (text == null) finish(error = "noSpeech") else finish(text = text)
                }

                override fun onError(error: Int) {
                    if (recognizer !== active) return
                    finish(error = when (error) {
                        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "permission"
                        SpeechRecognizer.ERROR_NO_MATCH,
                        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "noSpeech"
                        else -> "unavailable"
                    })
                }
            })
            active.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            })
        } catch (_: SecurityException) {
            finish(error = "permission")
        } catch (_: RuntimeException) {
            finish(error = "unavailable")
        }
    }

    fun cancel() = finish(cancelled = true)

    private fun finish(
        text: String? = null,
        error: String? = null,
        cancelled: Boolean = false,
    ) {
        permissionLanguage = null
        val active = recognizer
        recognizer = null
        val result = pending
        pending = null
        var failure = error
        try {
            try {
                if (cancelled) active?.cancel()
            } finally {
                active?.destroy()
            }
        } catch (_: RuntimeException) {
            failure = "unavailable"
        } finally {
            if (holdsMicrophone) {
                holdsMicrophone = false
                CampusMicrophoneLease.release(microphone)
            }
        }
        if (failure != null) result?.error(failure, null, null) else result?.success(text)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        cancel()
    }

    private companion object {
        const val PERMISSION = 277
    }
}
