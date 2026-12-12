package io.github.romanandr.campus

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PersistableBundle
import android.provider.Settings
import android.view.WindowManager
import com.google.firebase.FirebaseApp
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val assistantShareInbox = AssistantShareInbox()
    private var assistantShareChannel: MethodChannel? = null
    private var confirmationChannel: MethodChannel? = null
    private var assistantSpeech: AndroidAssistantSpeech? = null
    private var dictation: AndroidDictation? = null
    private var pushChannel: MethodChannel? = null
    private var permissionResult: MethodChannel.Result? = null
    private val sendPushEvent: (String) -> Unit = { event ->
        runOnUiThread { pushChannel?.invokeMethod(event, null) }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val incoming = intent
        if (incoming != null && AssistantShareText.isShare(incoming)) {
            if (savedInstanceState == null) {
                AssistantShareText.extract(incoming)?.let { assistantShareInbox.offer(it, coldStart = true) }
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
                        assistantShareInbox.activate(call.arguments as? String)
                        result.success(null)
                    }
                    "take" -> result.success(
                        (call.arguments as? String)?.let(assistantShareInbox::take),
                    )
                    else -> result.notImplemented()
                }
            }
        }
        assistantSpeech = AndroidAssistantSpeech(this, flutterEngine.dartExecutor.binaryMessenger)
        dictation = AndroidDictation(this, flutterEngine.dartExecutor.binaryMessenger)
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
        assistantShareInbox.clear()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        assistantSpeech?.resumeActivity()
        dictation?.resume()
    }

    override fun onPause() {
        assistantSpeech?.pauseActivity()
        dictation?.pause()
        super.onPause()
    }

    override fun onStop() {
        dictation?.cancel()
        super.onStop()
    }

    override fun onNewIntent(intent: Intent) {
        if (AssistantShareText.isShare(intent)) {
            val inert = AssistantShareText.inertIntent(this)
            setIntent(inert)
            super.onNewIntent(inert)
            val shared = AssistantShareText.extract(intent)
            if (shared != null && assistantShareInbox.offer(shared, coldStart = false)) {
                assistantShareChannel?.invokeMethod("changed", null)
            }
            return
        }
        super.onNewIntent(intent)
        if (AndroidPushNotifications.acceptOpen(this, intent)) sendPushEvent("changed")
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
        if (requestCode == PUSH_PERMISSION) {
            permissionResult?.success(AndroidPushNotifications.hasPermission(this))
            permissionResult = null
        }
    }

    private companion object {
        const val PUSH_PERMISSION = 276
    }
}
