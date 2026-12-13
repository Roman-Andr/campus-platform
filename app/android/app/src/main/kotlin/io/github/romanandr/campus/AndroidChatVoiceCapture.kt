package io.github.romanandr.campus

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicReference

/** Shared by voice capture and AndroidDictation, until the actual mic owner has stopped. */
internal object CampusMicrophoneLease {
    private val holder = AtomicReference<Any?>(null)

    fun acquire(token: Any): Boolean = holder.compareAndSet(null, token)

    fun release(token: Any) {
        holder.compareAndSet(token, null)
    }
}

/**
 * UI/channel state lives on the main thread. The single worker owns AudioRecord.
 * Flutter must invalidate the opaque scope on route/account changes, and must
 * check its scope again before preview or send.
 */
internal class AndroidChatVoiceCapture(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private val channel = MethodChannel(messenger, "campus/chat_voice_capture")
    private val main = Handler(Looper.getMainLooper())
    private var foreground = false
    private var disposed = false
    private var scope: String? = null
    private var session: Capture? = null
    private var permissionOutstanding = false
    private var permissionResult: MethodChannel.Result? = null
    private var nextId = 0L

    private class Capture(val id: Long, val scope: String) {
        val intent = AtomicReference(ChatVoiceCaptureCore.Intent.CONTINUE)
        // The following fields are main-thread only.
        var finish: MethodChannel.Result? = null
        var ready: ByteArray? = null
    }

    init {
        channel.setMethodCallHandler(::handle)
    }

    private fun hasMicrophone(): Boolean =
        activity.packageManager.hasSystemFeature(PackageManager.FEATURE_MICROPHONE)

    private fun granted(): Boolean =
        activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
            PackageManager.PERMISSION_GRANTED

    private fun callScope(call: MethodCall): String? =
        ((call.arguments as? Map<*, *>)?.get("scope") as? String)
            ?.takeIf { it.isNotBlank() && it.length <= 128 }

    private fun currentScope(call: MethodCall): Boolean =
        callScope(call)?.let { !disposed && foreground && scope == it } == true

    private fun currentSession(call: MethodCall): Capture? {
        val id = ((call.arguments as? Map<*, *>)?.get("captureId") as? Number)?.toLong()
        return session?.takeIf {
            currentScope(call) && it.scope == scope && it.id == id
        }
    }

    private fun fail(result: MethodChannel.Result, code: String) = result.error(code, null, null)

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "available" -> result.success(!disposed && hasMicrophone())
            "activate" -> {
                val newScope = callScope(call)
                if (disposed || (call.arguments != null && newScope == null)) {
                    fail(result, "invalid_scope")
                    return
                }
                if (scope != newScope) {
                    discard("inactive")
                    scope = newScope
                }
                result.success(null)
            }
            "invalidate" -> {
                val oldScope = callScope(call)
                if (oldScope != null && oldScope == scope) {
                    discard("inactive")
                    scope = null
                }
                result.success(null)
            }
            "permissionStatus" -> result.success(currentScope(call) && granted())
            "requestPermission" -> requestPermission(call, result)
            "start" -> start(call, result)
            "finish" -> finish(call, result)
            "cancel" -> {
                if (currentSession(call) != null) discard("cancelled")
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun requestPermission(call: MethodCall, result: MethodChannel.Result) {
        if (!currentScope(call) || !hasMicrophone()) {
            fail(result, "unavailable")
            return
        }
        if (permissionOutstanding || session != null) {
            fail(result, "busy")
            return
        }
        if (granted()) {
            result.success(true)
            return
        }
        permissionOutstanding = true
        permissionResult = result
        try {
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), PERMISSION)
        } catch (_: RuntimeException) {
            permissionOutstanding = false
            permissionResult = null
            fail(result, "permission")
        }
    }

    fun onPermissionResult(requestCode: Int) {
        if (requestCode != PERMISSION || !permissionOutstanding) return
        permissionOutstanding = false
        val pending = permissionResult
        permissionResult = null
        // Permission UI can pause the Activity. A callback never starts capture.
        pending?.success(!disposed && granted())
    }

    private fun start(call: MethodCall, result: MethodChannel.Result) {
        val ownerScope = scope
        if (ownerScope == null || !currentScope(call) || !hasMicrophone()) {
            fail(result, "unavailable")
            return
        }
        if (!granted()) {
            fail(result, "permission")
            return
        }
        val capture = Capture(++nextId, ownerScope)
        if (session != null || permissionOutstanding || !CampusMicrophoneLease.acquire(capture)) {
            fail(result, "busy")
            return
        }
        session = capture
        try {
            worker.execute {
                var bytes: ByteArray? = null
                try {
                    bytes = ChatVoiceCaptureCore.record { capture.intent.get() }
                } catch (_: RuntimeException) {
                    // Do not send vendor details or captured data over error channels.
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                } finally {
                    CampusMicrophoneLease.release(capture)
                }
                val completed = bytes
                if (!main.post { complete(capture, completed) }) completed?.fill(0)
            }
        } catch (_: RuntimeException) {
            session = null
            CampusMicrophoneLease.release(capture)
            fail(result, "unavailable")
            return
        }
        // This acknowledges acceptance, not successful device start or receipt of bytes.
        result.success(capture.id)
    }

    private fun finish(call: MethodCall, result: MethodChannel.Result) {
        val capture = currentSession(call)
        if (capture == null) {
            fail(result, "inactive")
            return
        }
        if (capture.finish != null) {
            fail(result, "busy")
            return
        }
        val ready = capture.ready
        if (ready != null) {
            deliver(capture, result, ready)
            return
        }
        capture.finish = result
        capture.intent.compareAndSet(
            ChatVoiceCaptureCore.Intent.CONTINUE, ChatVoiceCaptureCore.Intent.FINISH,
        )
    }

    private fun complete(capture: Capture, bytes: ByteArray?) {
        if (disposed || !foreground || scope != capture.scope || session !== capture ||
            capture.intent.get() == ChatVoiceCaptureCore.Intent.DISCARD
        ) {
            bytes?.fill(0)
            return
        }
        val finish = capture.finish
        if (bytes == null) {
            session = null
            capture.finish = null
            if (finish != null) fail(finish, "unavailable")
            else channel.invokeMethod("captureFailed", mapOf("captureId" to capture.id, "scope" to capture.scope))
            return
        }
        if (finish != null) {
            deliver(capture, finish, bytes)
        } else {
            capture.ready = bytes
            // At elapsed/frame cap, reveal availability only; no bytes until Finish.
            channel.invokeMethod("captureReady", mapOf("captureId" to capture.id, "scope" to capture.scope))
        }
    }

    private fun deliver(capture: Capture, result: MethodChannel.Result, bytes: ByteArray) {
        session = null
        capture.ready = null
        capture.finish = null
        try {
            // StandardMethodCodec serializes the typed data synchronously.
            result.success(bytes)
        } finally {
            bytes.fill(0)
        }
    }

    private fun discard(code: String) {
        val capture = session
        session = null
        if (capture != null) {
            capture.intent.set(ChatVoiceCaptureCore.Intent.DISCARD)
            capture.ready?.fill(0)
            capture.ready = null
            val finish = capture.finish
            capture.finish = null
            if (finish != null) fail(finish, code)
            if (!disposed) channel.invokeMethod(
                "captureDiscarded", mapOf("captureId" to capture.id, "scope" to capture.scope),
            )
        }
        val permission = permissionResult
        permissionResult = null
        if (permission != null) fail(permission, code)
        // An Android dialog may still have an outstanding callback. Don't launch
        // another request until the platform responds (or Activity is recreated).
    }

    fun resume() {
        if (!disposed) foreground = true
    }

    fun pause() {
        foreground = false
        val permission = permissionResult
        // Only the explicit permission request survives Android's own dialog.
        // No recorder/session (including finished samples) survives any pause.
        permissionResult = null
        discard("inactive")
        permissionResult = permission
    }

    fun stop() {
        foreground = false
        discard("inactive")
    }

    fun dispose() {
        if (disposed) return
        disposed = true
        foreground = false
        scope = null
        discard("inactive")
        channel.setMethodCallHandler(null)
    }

    internal companion object {
        const val PERMISSION = 278
        private val worker = Executors.newSingleThreadExecutor { task ->
            Thread(task, "campus-chat-voice").apply { isDaemon = true }
        }
    }
}
