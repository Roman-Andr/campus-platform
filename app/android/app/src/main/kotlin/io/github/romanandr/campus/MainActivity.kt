package io.github.romanandr.campus

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.PersistableBundle
import android.provider.Settings
import android.view.WindowManager
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

class MainActivity : FlutterActivity() {
    private sealed interface IncomingShare {
        data class Text(val text: String) : IncomingShare
        data class Image(val source: AssistantSharePhoto.Source) : IncomingShare
        data class Document(
            val source: AssistantShareDocument.Source,
            val offerId: String,
            val expires: Long,
        ) : IncomingShare
    }

    private val assistantShareInbox = AssistantShareInbox<IncomingShare>()
    private data class DocumentOffer(val owner: String, val payload: IncomingShare.Document)
    private var documentOffer: DocumentOffer? = null
    private var documentExpiryWatchdog: Runnable? = null
    private var documentExpiresAt: Long? = null
    private var shareOwner: String? = null
    private var shareForeground = false
    private var shareRead: PendingShareRead? = null
    private var documentRead: PendingDocumentRead? = null
    private val shareHandler = Handler(Looper.getMainLooper())

    private class PendingShareRead(
        val owner: String,
        val deadline: AssistantShareReadDeadline<AssistantSharePhoto.Photo>,
    ) {
        var worker: AssistantSharePhotoWorker.Ticket<AssistantSharePhoto.Photo>? = null
        var watchdog: Runnable? = null
    }

    private class PendingDocumentRead(
        val owner: String,
        val offerId: String,
        val deadline: AssistantShareReadDeadline<AssistantShareDocument.Bytes>,
    ) {
        var worker: AssistantSharePhotoWorker.Ticket<AssistantShareDocument.Bytes>? = null
        var watchdog: Runnable? = null
    }
    private var assistantShareChannel: MethodChannel? = null
    private var confirmationChannel: MethodChannel? = null
    private var assistantSpeech: AndroidAssistantSpeech? = null
    private var dictation: AndroidDictation? = null
    private var voiceCapture: AndroidChatVoiceCapture? = null
    private var voicePlayback: AndroidChatVoicePlayback? = null
    private var voiceActivityResumed = false
    private var pushChannel: MethodChannel? = null
    private var permissionResult: MethodChannel.Result? = null
    private val sendPushEvent: (String) -> Unit = { event ->
        runOnUiThread { pushChannel?.invokeMethod(event, null) }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val incoming = intent
        if (incoming != null && AssistantShareText.isShare(incoming)) {
            if (savedInstanceState == null) {
                sharePayload(incoming)?.let { offerAssistantShare(it, coldStart = true) }
            }
            setIntent(AssistantShareText.inertIntent(this))
        }
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        assistantShareChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, AssistantShareText.CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "activate" -> {
                        val owner = call.arguments as? String
                        if (owner != shareOwner) {
                            cancelShareRead()
                            // The inbox binds a cold offer to the first restored
                            // account. Do not clear that pending offer here.
                            if (documentOffer != null || documentRead != null) clearDocumentShare()
                        }
                        shareOwner = owner
                        assistantShareInbox.activate(owner)
                        result.success(null)
                    }
                    "invalidate" -> {
                        if (call.arguments == shareOwner) {
                            cancelShareRead()
                            clearDocumentShare()
                            shareOwner = null
                            assistantShareInbox.activate(null)
                        }
                        result.success(null)
                    }
                    "take" -> takeAssistantShare(call, result)
                    "readDocument" -> readAssistantDocument(call, result)
                    "discardDocument" -> {
                        val owner = call.argument<String>("owner")
                        val id = call.argument<String>("documentOffer")
                        val offer = documentOffer
                        val read = documentRead
                        if (owner != null && id != null && assistantShareInbox.owns(owner)) {
                            if (offer?.owner == owner && offer.payload.offerId == id) {
                                clearDocumentShare()
                            } else if (read?.owner == owner && read.offerId == id) {
                                cancelDocumentRead(read)
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        assistantSpeech = AndroidAssistantSpeech(this, flutterEngine.dartExecutor.binaryMessenger)
        dictation = AndroidDictation(this, flutterEngine.dartExecutor.binaryMessenger)
        voiceCapture = AndroidChatVoiceCapture(this, flutterEngine.dartExecutor.binaryMessenger)
        voicePlayback = AndroidChatVoicePlayback(
            this, flutterEngine.dartExecutor.binaryMessenger, enabled = true,
        )
        pushChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "campus/android_push",
        ).also { it.setMethodCallHandler(::handlePushCall) }
        confirmationChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, "campus/confirmation_privacy",
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "protect" -> {
                        val flag = WindowManager.LayoutParams.FLAG_SECURE
                        if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                        result.success(true)
                    }
                    "cameraSettings" -> {
                        startActivity(Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.fromParts("package", packageName, null),
                        ))
                        result.success(null)
                    }
                    "copy" -> {
                        val value = call.arguments as? String
                        if (value == null) {
                            result.error("argument", null, null)
                        } else {
                            val clip = ClipData.newPlainText("", value)
                            if (Build.VERSION.SDK_INT >= 24) {
                                clip.description.extras = PersistableBundle().apply {
                                    putBoolean("android.content.extra.IS_SENSITIVE", true)
                                }
                            }
                            (getSystemService(CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(clip)
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
        AndroidPushNotifications.onChange = sendPushEvent
        intent?.let { AndroidPushNotifications.acceptOpen(this, it) }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        assistantSpeech?.dispose()
        assistantSpeech = null
        voicePlayback?.dispose()
        voicePlayback = null
        voiceCapture?.dispose()
        voiceCapture = null
        dictation?.dispose()
        dictation = null
        if (AndroidPushNotifications.onChange === sendPushEvent) AndroidPushNotifications.onChange = null
        confirmationChannel?.setMethodCallHandler(null)
        confirmationChannel = null
        window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        pushChannel?.setMethodCallHandler(null)
        pushChannel = null
        permissionResult?.success(false)
        permissionResult = null
        assistantShareChannel?.setMethodCallHandler(null)
        assistantShareChannel = null
        shareForeground = false
        shareOwner = null
        cancelShareRead()
        clearDocumentShare()
        assistantShareInbox.clear()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        assistantSpeech?.resumeActivity()
        dictation?.resume()
        voiceActivityResumed = true
        syncVoiceForeground(hasWindowFocus())
        shareForeground = true
        assistantShareChannel?.invokeMethod("changed", null)
    }

    override fun onPause() {
        assistantSpeech?.pauseActivity()
        voiceActivityResumed = false
        syncVoiceForeground(false)
        dictation?.pause()
        shareForeground = false
        cancelShareRead()
        clearDocumentShare()
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        syncVoiceForeground(hasFocus)
    }

    private fun syncVoiceForeground(focused: Boolean) {
        val active = voiceActivityResumed && focused
        if (active) voiceCapture?.resume() else voiceCapture?.pause()
        voicePlayback?.setForeground(active)
    }

    override fun onStop() {
        cancelShareRead()
        clearDocumentShare()
        voiceCapture?.stop()
        dictation?.cancel()
        super.onStop()
    }

    override fun onNewIntent(intent: Intent) {
        if (AssistantShareText.isShare(intent)) {
            val inert = AssistantShareText.inertIntent(this)
            setIntent(inert)
            super.onNewIntent(inert)
            val shared = sharePayload(intent)
            if (shared != null && offerAssistantShare(shared, coldStart = false)) {
                assistantShareChannel?.invokeMethod("changed", null)
            }
            return
        }
        super.onNewIntent(intent)
        if (AndroidPushNotifications.acceptOpen(this, intent)) sendPushEvent("changed")
    }

    private fun clearDocumentShare() {
        assistantShareInbox.discardIf { it is IncomingShare.Document }
        documentOffer = null
        cancelDocumentRead()
        documentExpiryWatchdog?.let { shareHandler.removeCallbacks(it) }
        documentExpiryWatchdog = null
        documentExpiresAt = null
    }

    private fun offerAssistantShare(payload: IncomingShare, coldStart: Boolean): Boolean {
        val now = SystemClock.elapsedRealtime()
        if (documentExpiresAt?.let { now >= it } == true) clearDocumentShare()
        // An opaque ID already shown in a review card remains valid until
        // redeemed, explicitly cleared, or expired; never swap its source.
        if (payload is IncomingShare.Document && (documentOffer != null || documentRead != null)) {
            return false
        }
        if (!assistantShareInbox.offer(payload, coldStart)) return false
        if (payload is IncomingShare.Document) {
            documentExpiryWatchdog?.let { shareHandler.removeCallbacks(it) }
            // The watchdog captures only the opaque ID, never the grant URI.
            val id = payload.offerId
            val expired = Runnable {
                assistantShareInbox.discardIf { it is IncomingShare.Document && it.offerId == id }
                if (documentOffer?.payload?.offerId == id) documentOffer = null
                documentRead?.takeIf { it.offerId == id }?.let(::timeoutDocumentRead)
                documentExpiryWatchdog = null
                documentExpiresAt = null
                assistantShareChannel?.invokeMethod("documentExpired", id)
            }
            documentExpiryWatchdog = expired
            documentExpiresAt = payload.expires
            shareHandler.postDelayed(
                expired, (payload.expires - now).coerceAtLeast(0),
            )
        }
        return true
    }

    private fun sharePayload(intent: Intent): IncomingShare? {
        if (AssistantShareDocument.isTransfer(intent)) {
            val source = AssistantShareDocument.extract(intent) ?: return null
            return IncomingShare.Document(
                source, UUID.randomUUID().toString(),
                SystemClock.elapsedRealtime() + DOCUMENT_OFFER_TTL_MS,
            )
        }
        return AssistantShareText.extract(intent)?.let { IncomingShare.Text(it) }
            ?: AssistantSharePhoto.extract(intent)?.let { IncomingShare.Image(it) }
    }

    private fun takeAssistantShare(call: MethodCall, result: MethodChannel.Result) {
        val owner = (call.arguments as? String) ?: call.argument<String>("owner")
        if (!shareForeground || owner == null || shareRead != null || documentRead != null) {
            result.success(null)
            return
        }
        when (val payload = assistantShareInbox.take(owner)) {
            null -> result.success(null)
            is IncomingShare.Text -> result.success(payload.text)
            is IncomingShare.Document -> {
                if (SystemClock.elapsedRealtime() >= payload.expires) {
                    result.success(null)
                } else {
                    documentOffer = DocumentOffer(owner, payload)
                    result.success(mapOf(
                        "documentOffer" to payload.offerId,
                        "mime" to payload.source.declaredType,
                    ))
                }
            }
            is IncomingShare.Image -> {
                val max = call.argument<Int>("maxPhotoBytes") ?: 0
                val expires = SystemClock.elapsedRealtime() + SHARE_READ_TIMEOUT_MS
                val read = PendingShareRead(
                    owner,
                    AssistantShareReadDeadline(
                        expires,
                        { photo ->
                            result.success(photo?.let { mapOf("mime" to it.mime, "bytes" to it.bytes) })
                        },
                        { result.error("assistant_share_timeout", null, null) },
                    ),
                )
                shareRead = read
                read.worker = AssistantSharePhotoWorker.start(
                    applicationContext, payload.source, max,
                ) { photo -> finishShareRead(read, photo) }
                if (read.worker == null) {
                    // Another Activity/provider still holds the one process lane.
                    shareRead = null
                    result.error("assistant_share_busy", null, null)
                    return
                }
                val watchdog = Runnable {
                    if (shareRead === read) {
                        finishShareRead(read, null)
                        read.worker?.let(AssistantSharePhotoWorker::cancel)
                    }
                }
                read.watchdog = watchdog
                shareHandler.postDelayed(watchdog, SHARE_READ_TIMEOUT_MS)
            }
        }
    }

    private fun readAssistantDocument(call: MethodCall, result: MethodChannel.Result) {
        val owner = call.argument<String>("owner")
        val offer = documentOffer
        val id = call.argument<String>("documentOffer")
        val max = call.argument<Int>("maxBytes") ?: 0
        val now = SystemClock.elapsedRealtime()
        if (!shareForeground || owner == null || id == null || max <= 0 ||
            !assistantShareInbox.owns(owner) || offer?.owner != owner ||
            offer.payload.offerId != id || documentRead != null
        ) {
            result.success(null)
            return
        }
        val expires = minOf(offer.payload.expires, now + SHARE_READ_TIMEOUT_MS)
        if (now >= expires) {
            clearDocumentShare()
            result.success(null)
            return
        }
        val read = PendingDocumentRead(
            owner, id,
            AssistantShareReadDeadline(
                expires,
                { document ->
                    result.success(document?.let { mapOf("mime" to it.mime, "bytes" to it.value) })
                },
                { result.error("assistant_share_timeout", null, null) },
            ),
        )
        documentRead = read
        documentOffer = null
        val application = applicationContext
        val source = offer.payload.source
        read.worker = AssistantSharePhotoWorker.start(
            { ticket -> AssistantShareDocument.read(application, source, max, ticket) },
            { document -> finishDocumentRead(read, document) },
        )
        if (read.worker == null) {
            documentRead = null
            documentOffer = offer // A busy lane has not consumed the grant.
            result.error("assistant_share_busy", null, null)
            return
        }
        val watchdog = Runnable { timeoutDocumentRead(read) }
        read.watchdog = watchdog
        shareHandler.postDelayed(watchdog, (expires - SystemClock.elapsedRealtime()).coerceAtLeast(0))
    }

    private fun finishDocumentRead(
        read: PendingDocumentRead,
        bytes: AssistantShareDocument.Bytes?,
        canceled: Boolean = false,
    ) {
        if (documentRead !== read) return
        documentRead = null
        read.watchdog?.let { shareHandler.removeCallbacks(it) }
        documentExpiryWatchdog?.let { shareHandler.removeCallbacks(it) }
        documentExpiryWatchdog = null
        documentExpiresAt = null
        if (canceled || !shareForeground || !assistantShareInbox.owns(read.owner)) {
            read.deadline.cancel()
        } else {
            read.deadline.finish(bytes, SystemClock.elapsedRealtime())
        }
        if (shareForeground) assistantShareChannel?.invokeMethod("changed", null)
    }

    private fun cancelDocumentRead(read: PendingDocumentRead? = documentRead) {
        if (read == null || documentRead !== read) return
        finishDocumentRead(read, null, canceled = true)
        read.worker?.let(AssistantSharePhotoWorker::cancel)
    }

    private fun timeoutDocumentRead(read: PendingDocumentRead) {
        if (documentRead !== read) return
        finishDocumentRead(read, null)
        read.worker?.let(AssistantSharePhotoWorker::cancel)
    }

    private fun finishShareRead(
        read: PendingShareRead,
        photo: AssistantSharePhoto.Photo?,
        canceled: Boolean = false,
    ) {
        if (shareRead !== read) return
        shareRead = null
        read.watchdog?.let { shareHandler.removeCallbacks(it) }
        if (canceled || !shareForeground || !assistantShareInbox.owns(read.owner)) {
            read.deadline.cancel()
        } else {
            read.deadline.finish(photo, SystemClock.elapsedRealtime())
        }
        if (shareForeground) assistantShareChannel?.invokeMethod("changed", null)
    }

    private fun cancelShareRead() {
        val read = shareRead ?: return
        finishShareRead(read, null, canceled = true)
        read.worker?.let(AssistantSharePhotoWorker::cancel)
    }

    private fun handlePushCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "available" -> result.success(FirebaseApp.getApps(this).isNotEmpty())
            "permission" -> notificationPermission(result)
            "notificationsEnabled" -> result.success(AndroidPushNotifications.notificationsEnabled(this))
            "token" -> {
                if (FirebaseApp.getApps(this).isEmpty()) {
                    result.success(null)
                    return
                }
                val messaging = FirebaseMessaging.getInstance()
                messaging.isAutoInitEnabled = true
                messaging.token.addOnCompleteListener { task ->
                    if (task.isSuccessful) result.success(task.result) else result.error("fcm", null, null)
                }
            }
            "activate" -> {
                val account = call.argument<String>("account")
                val token = call.argument<String>("token")
                val copy = call.argument<Map<String, String>>("copy")
                val allowText = call.argument<Boolean>("allowText") == true
                if (account == null || token == null || copy == null) {
                    result.error("argument", null, null)
                } else {
                    result.success(AndroidPushNotifications.activate(this, account, token, copy, allowText))
                }
            }
            "clear" -> {
                val cleared = AndroidPushNotifications.clear(this)
                if (FirebaseApp.getApps(this).isNotEmpty()) {
                    FirebaseMessaging.getInstance().isAutoInitEnabled = false
                }
                result.success(cleared)
            }
            "takeOpen" -> result.success(AndroidPushNotifications.takeOpen())
            else -> result.notImplemented()
        }
    }

    private fun notificationPermission(result: MethodChannel.Result) {
        if (AndroidPushNotifications.hasPermission(this)) {
            result.success(true)
        } else if (Build.VERSION.SDK_INT >= 33 && permissionResult == null &&
            AndroidPushNotifications.rememberPermissionRequest(this)
        ) {
            permissionResult = result
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), PUSH_PERMISSION)
        } else {
            result.success(false)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<String>, grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        dictation?.onPermissionResult(requestCode)
        voiceCapture?.onPermissionResult(requestCode)
        if (requestCode == PUSH_PERMISSION) {
            permissionResult?.success(AndroidPushNotifications.hasPermission(this))
            permissionResult = null
        }
    }

    private companion object {
        const val SHARE_READ_TIMEOUT_MS = 8_000L
        const val DOCUMENT_OFFER_TTL_MS = 60_000L
        const val PUSH_PERMISSION = 276
    }
}
