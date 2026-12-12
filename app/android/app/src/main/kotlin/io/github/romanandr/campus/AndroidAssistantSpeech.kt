package io.github.romanandr.campus

import android.app.Activity
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Speaks one reply via an installed Android voice with no network requirement. */
internal class AndroidAssistantSpeech(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private data class Playback(
        val id: String,
        val language: String,
        val chunks: List<String>,
        val result: MethodChannel.Result,
        var chunk: Int = 0,
        var offset: Int = 0,
        var startOffset: Int = 0,
        var sequence: Int = 0,
        var utterance: String? = null,
        var paused: Boolean = false,
    )

    private val channel = MethodChannel(messenger, "campus/assistant_speech")
    private val main = Handler(Looper.getMainLooper())
    private var engine: TextToSpeech? = null
    private var ready = false
    private var engineRevision = 0
    private var resumed = false
    private var active: Playback? = null

    init {
        channel.setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id")
        if (id.isNullOrBlank() || id.length > 80) {
            result.error("unavailable", null, null)
            return
        }
        when (call.method) {
            "play" -> play(call, id, result)
            "pause" -> {
                val playback = active?.takeIf { it.id == id && !it.paused }
                if (playback != null) {
                    playback.paused = true
                    playback.utterance = null
                    stopEngine()
                }
                result.success(playback != null && active === playback)
            }
            "resume" -> {
                val playback = active?.takeIf { it.id == id && it.paused && resumed }
                if (playback != null) {
                    playback.paused = false
                    if (ready) speak(playback)
                }
                result.success(playback != null && active === playback)
            }
            "stop" -> {
                if (active?.id == id) end("stopped", stop = true)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun play(call: MethodCall, id: String, result: MethodChannel.Result) {
        val language = call.argument<String>("language")
        val supplied = call.argument<List<*>>("chunks").orEmpty()
        val chunks = supplied.filterIsInstance<String>()
        if (!resumed || language !in setOf("en", "ru") || chunks.isEmpty() ||
            supplied.size != chunks.size || chunks.size > 160 ||
            chunks.sumOf { it.length } > 24000 ||
            chunks.any { it.isBlank() || it.length > TextToSpeech.getMaxSpeechInputLength() }
        ) {
            result.error("unavailable", null, null)
            return
        }
        end("stopped", stop = true)
        val playback = Playback(id, requireNotNull(language), chunks, result)
        active = playback
        if (ready) {
            speak(playback)
        } else if (engine == null) {
            initialize()
        }
    }

    private fun initialize() {
        val revision = ++engineRevision
        engine = TextToSpeech(activity) { status ->
            main.post {
                if (revision != engineRevision) return@post
                val tts = engine ?: return@post
                if (status != TextToSpeech.SUCCESS ||
                    tts.setOnUtteranceProgressListener(listener) != TextToSpeech.SUCCESS
                ) {
                    resetEngine()
                    end("unavailable")
                    return@post
                }
                ready = true
                active?.takeIf { resumed && !it.paused }?.let(::speak)
            }
        }
        main.postDelayed({
            if (revision == engineRevision && !ready) {
                resetEngine()
                end("unavailable")
            }
        }, 10_000)
    }

    private fun voiceFor(tts: TextToSpeech, language: String): Voice? {
        val country = if (language == "ru") "RU" else "US"
        return tts.voices.orEmpty()
            .filter {
                it.locale.language == language && !it.isNetworkConnectionRequired &&
                    TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features.orEmpty()
            }
            .sortedWith(compareByDescending<Voice> { it.locale.country == country }
                .thenByDescending { it.quality })
            .firstOrNull()
    }

    private fun speak(playback: Playback) {
        val tts = engine ?: return end("unavailable")
        val voice = voiceFor(tts, playback.language) ?: return end("unavailable")
        if (tts.setVoice(voice) != TextToSpeech.SUCCESS ||
            tts.voice?.let { it.isNetworkConnectionRequired || it.name != voice.name } != false
        ) {
            end("unavailable")
            return
        }
        val chunk = playback.chunks[playback.chunk]
        val id = "${playback.id}:${++playback.sequence}"
        playback.utterance = id
        playback.startOffset = playback.offset
        if (tts.speak(chunk.substring(playback.offset), TextToSpeech.QUEUE_FLUSH, null, id)
            != TextToSpeech.SUCCESS
        ) end("unavailable", stop = true)
    }

    private val listener = object : UtteranceProgressListener() {
        override fun onStart(utteranceId: String) {}

        override fun onDone(utteranceId: String) {
            dispatch(utteranceId) { playback ->
                if (++playback.chunk == playback.chunks.size) {
                    end("done")
                } else {
                    playback.offset = 0
                    speak(playback)
                }
            }
        }

        @Suppress("OVERRIDE_DEPRECATION")
        override fun onError(utteranceId: String) {
            dispatch(utteranceId) { end("unavailable") }
        }

        override fun onStop(utteranceId: String, interrupted: Boolean) {
            dispatch(utteranceId) { end("stopped") }
        }

        override fun onRangeStart(utteranceId: String, start: Int, end: Int, frame: Int) {
            dispatch(utteranceId) { playback ->
                // Android offsets are relative to the substring passed to speak().
                val offset = playback.startOffset + start
                val chunk = playback.chunks[playback.chunk]
                if (offset in chunk.indices && offset >= playback.offset &&
                    !chunk[offset].isLowSurrogate()
                ) {
                    playback.offset = offset
                }
            }
        }
    }

    private fun dispatch(utteranceId: String, action: (Playback) -> Unit) {
        main.post {
            active?.takeIf { it.utterance == utteranceId && !it.paused }?.let(action)
        }
    }

    private fun stopEngine() {
        if (ready && engine?.stop() != TextToSpeech.SUCCESS) {
            resetEngine()
            end("unavailable")
        }
    }

    private fun resetEngine() {
        engineRevision += 1
        ready = false
        engine?.shutdown()
        engine = null
    }

    private fun end(outcome: String, stop: Boolean = false) {
        val playback = active ?: return
        active = null
        if (stop) stopEngine()
        if (outcome == "unavailable") {
            playback.result.error(outcome, null, null)
        } else {
            playback.result.success(outcome)
        }
    }

    fun resumeActivity() {
        resumed = true
    }

    fun pauseActivity() {
        resumed = false
        end("stopped", stop = true)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pauseActivity()
        resetEngine()
    }
}
