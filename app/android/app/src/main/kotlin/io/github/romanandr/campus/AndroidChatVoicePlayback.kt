package io.github.romanandr.campus

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicReference

/**
 * Dormant Android ordinary-chat playback adapter. No recorder, file, provider,
 * network, content URI or arbitrary decoder. Register only after feed/route
 * ownership and the Android acceptance gates are implemented and reviewed.
 */
internal class AndroidChatVoicePlayback(
    context: Context,
    messenger: BinaryMessenger,
    private val enabled: Boolean = false,
) {
    private class Opening(
        val scope: String,
        val id: String,
        val frames: Int,
        val deadline: Long,
        var opened: MethodChannel.Result?,
    ) {
        val slot = Any()
        @Volatile var retired = false
        var closed: MethodChannel.Result? = null
    }

    private class Lease(
        val scope: String,
        val id: String,
        val frames: Int,
        val track: AudioTrack,
        val deadline: Long,
        val slot: Any,
    ) {
        var episode: String? = null
        var focus: AudioFocusRequest? = null
    }

    private data class Prepared(val track: AudioTrack?, val cleanupFailed: Boolean = false)

    private val audio = context.applicationContext.getSystemService(AudioManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private val loader = Executors.newSingleThreadExecutor()
    private val channel = MethodChannel(messenger, "campus/chat_voice_playback")
    private var foreground = false
    private var disposed = false
    private var poisoned = false
    private var scope: String? = null
    private var pending: Opening? = null
    private var active: Lease? = null
    private val pulse = Runnable { sample() }

    init {
        channel.setMethodCallHandler(::handle)
    }

    /** Host calls on resume + focused window, and foreground=false before pause/stop. */
    fun setForeground(value: Boolean) {
        assertMain()
        if (disposed || foreground == value) return
        foreground = value
        if (!value) retireScope()
    }

    fun dispose() {
        assertMain()
        if (disposed) return
        disposed = true
        foreground = false
        retireScope()
        main.removeCallbacks(pulse)
        channel.setMethodCallHandler(null)
        // A possibly started job is still tracked; it must release on completion.
        loader.shutdown()
    }

    private fun available(): Boolean =
        enabled && !disposed && !poisoned && foreground && audio != null

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        assertMain()
        val args = call.arguments as? Map<*, *>
        val owner = token(args?.get("scope"))
        val id = token(args?.get("id"))
        when (call.method) {
            "available" -> result.success(available())
            "bind" -> {
                if (!available() || owner == null) return unavailable(result)
                if (scope != owner) {
                    retireScope()
                    if (!available()) return unavailable(result)
                    scope = owner
                }
                result.success(true)
            }
            "unbind" -> {
                if (owner != null && scope == owner) retireScope()
                result.success(null)
            }
            "open" -> {
                val frames = args?.get("frames") as? Int
                val wav = args?.get("wav") as? ByteArray
                if (owner == null || id == null || frames == null || wav == null) {
                    return unavailable(result)
                }
                open(owner, id, frames, wav, result)
            }
            "play" -> {
                val lease = lease(owner, id)
                val episode = token(args?.get("episode"))
                if (lease == null || episode == null) return unavailable(result)
                play(lease, episode, result)
            }
            "pause" -> {
                val lease = lease(owner, id)
                val episode = token(args?.get("episode"))
                if (lease == null || episode == null || lease.episode != episode) {
                    return unavailable(result)
                }
                pause(lease, result)
            }
            "seek" -> {
                val lease = lease(owner, id)
                val index = args?.get("sample") as? Int
                if (lease == null || index == null || index !in 0 until lease.frames ||
                    lease.episode != null
                ) {
                    return unavailable(result)
                }
                seek(lease, index, result)
            }
            "revoke", "release" -> {
                if (owner == null || id == null) return unavailable(result)
                release(owner, id, awaitClose = call.method == "release", result = result)
            }
            else -> result.notImplemented()
        }
    }

    private fun open(
        owner: String,
        id: String,
        frames: Int,
        wav: ByteArray,
        result: MethodChannel.Result,
    ) {
        if (!available() || scope != owner || active != null || pending != null ||
            frames !in 1..MAX_FRAMES || wav.size != HEADER_BYTES + frames * 2
        ) {
            return unavailable(result)
        }
        val attempt = Opening(owner, id, frames, now() + OPEN_MS, result)
        if (!exclusiveSlot.compareAndSet(null, attempt.slot)) return unavailable(result)
        pending = attempt
        try {
            loader.execute {
                val prepared = prepare(wav, frames) { attempt.retired }
                if (!main.post { completeOpen(attempt, prepared) }) {
                    // Main looper is gone. This track was never adopted or played.
                    val clean = !prepared.cleanupFailed &&
                        (prepared.track?.let(::stopAndRelease) ?: true)
                    if (clean) relinquish(attempt.slot)
                }
            }
        } catch (_: RejectedExecutionException) {
            pending = null
            relinquish(attempt.slot)
            wav.fill(0)
            unavailable(result)
            return
        }
        schedule()
    }

    private fun completeOpen(attempt: Opening, prepared: Prepared) {
        assertMain()
        if (prepared.cleanupFailed) poisoned = true
        val track = prepared.track
        if (pending !== attempt || attempt.retired || !available() ||
            scope != attempt.scope || now() >= attempt.deadline || track == null
        ) {
            val released = track?.let(::stopAndRelease) ?: true
            if (!prepared.cleanupFailed && released) relinquish(attempt.slot) else poisoned = true
            failOpening(attempt)
        } else {
            active = Lease(attempt.scope, attempt.id, attempt.frames, track, now() + HOLD_MS, attempt.slot)
            val opened = attempt.opened
            attempt.opened = null
            opened?.success(true)
        }
        if (pending === attempt) pending = null
        val closed = attempt.closed
        attempt.closed = null
        if (closed != null) {
            if (poisoned) unavailable(closed) else closed.success(null)
        }
        schedule()
    }

    private fun play(lease: Lease, episode: String, result: MethodChannel.Result) {
        if (lease.episode != null || now() >= lease.deadline) return unavailable(result)
        val manager = audio ?: return unavailable(result)
        try {
            if (lease.track.playbackHeadPosition !in 0 until lease.frames) {
                return unavailable(result)
            }
            lateinit var request: AudioFocusRequest
            request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(attributes())
                .setAcceptsDelayedFocusGain(false)
                .setWillPauseWhenDucked(true)
                .setOnAudioFocusChangeListener({ change ->
                    if (change < 0 && active === lease && lease.focus === request) {
                        terminal(lease, "unavailable")
                    }
                }, main)
                .build()
            if (manager.requestAudioFocus(request) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
                terminal(lease)
                return unavailable(result)
            }
            lease.focus = request
            lease.episode = episode
            lease.track.play()
            if (!available() || lease.track.playState != AudioTrack.PLAYSTATE_PLAYING) {
                terminal(lease)
                return unavailable(result)
            }
        } catch (_: RuntimeException) {
            terminal(lease)
            return unavailable(result)
        }
        schedule()
        result.success(true)
    }

    private fun pause(lease: Lease, result: MethodChannel.Result) {
        try {
            val state = lease.track.playState
            if (state == AudioTrack.PLAYSTATE_PLAYING) lease.track.pause()
            check(lease.track.playState != AudioTrack.PLAYSTATE_PLAYING)
            lease.episode = null
            abandonFocus(lease)
            schedule()
            result.success(true)
        } catch (_: RuntimeException) {
            terminal(lease)
            unavailable(result)
        }
    }

    private fun seek(lease: Lease, index: Int, result: MethodChannel.Result) {
        try {
            check(lease.track.setPlaybackHeadPosition(index) == AudioTrack.SUCCESS)
            result.success(true)
        } catch (_: RuntimeException) {
            terminal(lease)
            unavailable(result)
        }
    }

    private fun lease(owner: String?, id: String?): Lease? =
        active?.takeIf { available() && scope == owner && it.scope == owner &&
            it.id == id && now() < it.deadline }

    private fun release(
        owner: String,
        id: String,
        awaitClose: Boolean,
        result: MethodChannel.Result,
    ) {
        val lease = active
        if (lease != null && lease.scope == owner && lease.id == id) {
            terminal(lease)
            if (poisoned) unavailable(result) else result.success(null)
            return
        }
        val attempt = pending
        if (attempt != null && attempt.scope == owner && attempt.id == id) {
            failOpening(attempt)
            if (awaitClose) {
                if (attempt.closed != null) return unavailable(result)
                attempt.closed = result
            } else {
                result.success(null)
            }
            schedule()
            return
        }
        // Old scope/key can never affect a replacement.
        if (poisoned) unavailable(result) else result.success(null)
    }

    private fun retireScope() {
        scope = null
        pending?.let(::failOpening)
        active?.let { terminal(it, "unavailable") }
        schedule()
    }

    private fun failOpening(attempt: Opening) {
        attempt.retired = true
        val result = attempt.opened
        attempt.opened = null
        result?.let(::unavailable)
    }

    private fun terminal(lease: Lease, event: String? = null) {
        if (active !== lease) return
        active = null
        val episode = lease.episode
        lease.episode = null
        if (stopAndRelease(lease.track)) relinquish(lease.slot) else poisoned = true
        abandonFocus(lease)
        schedule()
        if (event != null) notify(lease, event, episode)
    }

    private fun abandonFocus(lease: Lease) {
        val request = lease.focus ?: return
        lease.focus = null
        runCatching { audio?.abandonAudioFocusRequest(request) }
    }

    private fun schedule() {
        main.removeCallbacks(pulse)
        if (disposed) return
        val time = now()
        val lease = active
        val attempt = pending
        val next = when {
            lease != null -> minOf(lease.deadline - time, if (lease.episode != null) POLL_MS else HOLD_MS)
            attempt != null && !attempt.retired -> attempt.deadline - time
            else -> return
        }
        main.postDelayed(pulse, next.coerceAtLeast(1L))
    }

    private fun sample() {
        val lease = active
        val attempt = pending
        if (attempt != null && now() >= attempt.deadline) failOpening(attempt)
        if (lease != null && (!available() || now() >= lease.deadline)) {
            terminal(lease, "unavailable")
        } else if (lease != null) {
            val episode = lease.episode
            if (episode != null) {
                try {
                    val position = lease.track.playbackHeadPosition
                    if (position >= lease.frames) {
                        if (lease.track.playState == AudioTrack.PLAYSTATE_PLAYING) lease.track.pause()
                        check(lease.track.playState != AudioTrack.PLAYSTATE_PLAYING)
                        lease.episode = null
                        abandonFocus(lease)
                        notify(lease, "ended", episode)
                    } else if (position < 0 || lease.track.playState != AudioTrack.PLAYSTATE_PLAYING) {
                        terminal(lease, "unavailable")
                    }
                } catch (_: RuntimeException) {
                    terminal(lease, "unavailable")
                }
            }
        }
        schedule()
    }

    private fun notify(lease: Lease, status: String, episode: String?) {
        if (disposed) return
        channel.invokeMethod("state", mapOf(
            "scope" to lease.scope, "id" to lease.id, "episode" to episode, "status" to status,
        ))
    }

    private fun assertMain() {
        check(Looper.myLooper() == main.looper)
    }

    companion object {
        private const val RATE = 16_000
        private const val MAX_FRAMES = RATE * 60
        private const val HEADER_BYTES = 44
        private const val OPEN_MS = 10_000L
        private const val HOLD_MS = 90_000L
        private const val POLL_MS = 80L
        // Held across overlapping Activity/engine recreation until actual native release.
        private val exclusiveSlot = AtomicReference<Any?>(null)
        private fun relinquish(slot: Any) { exclusiveSlot.compareAndSet(slot, null) }

        private val uuid = Regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")

        private fun now() = SystemClock.elapsedRealtime()
        private fun token(candidate: Any?): String? =
            (candidate as? String)?.takeIf { it.length == 36 && uuid.matches(it) }

        private fun attributes() = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
            .build()

        private fun unavailable(result: MethodChannel.Result) {
            result.error("unavailable", null, null)
        }

        private fun stopAndRelease(track: AudioTrack): Boolean {
            // Best effort mute/stop before release, which must succeed before another lease.
            runCatching { track.setVolume(0f) }
            runCatching {
                if (track.playState == AudioTrack.PLAYSTATE_PLAYING) track.pause()
            }
            return runCatching { track.release() }.isSuccess
        }

        /** Worker only. Never calls play or requests audio focus. */
        private fun prepare(wav: ByteArray, frames: Int, retired: () -> Boolean): Prepared {
            var track: AudioTrack? = null
            var samples: ShortArray? = null
            try {
                if (retired() || !matchesHeader(wav, frames)) return Prepared(null)
                val decoded = ShortArray(frames)
                samples = decoded
                ByteBuffer.wrap(wav, HEADER_BYTES, frames * 2).slice()
                    .order(ByteOrder.LITTLE_ENDIAN).asShortBuffer().get(decoded)
                if (retired()) return Prepared(null)
                val output = AudioTrack.Builder()
                    .setAudioAttributes(attributes())
                    .setAudioFormat(AudioFormat.Builder()
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setSampleRate(RATE)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build())
                    .setBufferSizeInBytes(frames * 2)
                    .setTransferMode(AudioTrack.MODE_STATIC)
                    .build()
                track = output
                if (retired()) return Prepared(null, cleanupFailed = !stopAndRelease(output))
                check(output.state == AudioTrack.STATE_NO_STATIC_DATA ||
                    output.state == AudioTrack.STATE_INITIALIZED)
                val accepted = output.write(decoded, 0, frames, AudioTrack.WRITE_NON_BLOCKING)
                check(accepted == frames && output.state == AudioTrack.STATE_INITIALIZED)
                check(output.playState != AudioTrack.PLAYSTATE_PLAYING)
                check(output.playbackHeadPosition == 0)
                if (retired()) return Prepared(null, cleanupFailed = !stopAndRelease(output))
                return Prepared(output)
            } catch (_: RuntimeException) {
                return Prepared(null, cleanupFailed = track?.let { !stopAndRelease(it) } ?: false)
            } finally {
                samples?.fill(0)
                wav.fill(0)
            }
        }

        /** Compare fixed canonical bytes and exact bounded length; not a WAV parser. */
        private fun matchesHeader(wav: ByteArray, frames: Int): Boolean {
            if (frames !in 1..MAX_FRAMES || wav.size != HEADER_BYTES + frames * 2) return false
            val header = byteArrayOf(
                82, 73, 70, 70, 0, 0, 0, 0, 87, 65, 86, 69, 102, 109, 116, 32,
                16, 0, 0, 0, 1, 0, 1, 0, -128, 62, 0, 0, 0, 125, 0, 0,
                2, 0, 16, 0, 100, 97, 116, 97, 0, 0, 0, 0,
            )
            ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN)
                .putInt(4, 36 + frames * 2).putInt(40, frames * 2)
            return header.indices.all { wav[it] == header[it] }
        }
    }
}
