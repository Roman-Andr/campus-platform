package io.github.romanandr.campus

import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage
import java.security.MessageDigest
import java.util.UUID
import org.json.JSONObject

class CampusMessagingService : FirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        AndroidPushNotifications.receive(this, message.data)
    }

    override fun onNewToken(token: String) {
        AndroidPushNotifications.tokenChanged(this, token)
    }
}

/** The activity and messaging service share this lock and session binding. */
internal object AndroidPushNotifications {
    private const val CHANNEL_ID = "campus_notifications"
    private const val OPEN = "io.github.romanandr.campus.OPEN_NOTIFICATION"
    private const val NOTIFICATION_ID = "notification_id"
    private const val RECIPIENT_ID = "recipient_id"
    private const val SESSION_MARKER = "session_marker"
    private const val SEQUENCE = "sequence"
    private const val NOTIFICATION_SLOT = 1
    private const val SEEN_LIMIT = 256

    @Volatile
    var onChange: ((String) -> Unit)? = null
    private var pendingOpen: Map<String, String>? = null

    private fun preferences(context: Context) =
        context.getSharedPreferences("campus_push", Context.MODE_PRIVATE)

    private fun manager(context: Context) =
        requireNotNull(context.getSystemService(NotificationManager::class.java))

    fun hasPermission(context: Context): Boolean =
        (Build.VERSION.SDK_INT < 33 ||
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED) &&
            manager(context).areNotificationsEnabled()

    fun notificationsEnabled(context: Context): Boolean =
        hasPermission(context) &&
            (Build.VERSION.SDK_INT < 26 ||
                manager(context).getNotificationChannel(CHANNEL_ID)?.importance !=
                    NotificationManager.IMPORTANCE_NONE)

    fun rememberPermissionRequest(context: Context): Boolean {
        val prefs = preferences(context)
        if (prefs.getBoolean("permission_requested", false)) return false
        return prefs.edit().putBoolean("permission_requested", true).commit()
    }

    @Synchronized
    fun activate(
        context: Context,
        account: String,
        token: String,
        copy: Map<String, String>,
        allowText: Boolean,
    ): Boolean {
        val prefs = preferences(context)
        val accountHash = sha256(account)
        val previous = prefs.getString("account_hash", null)
        if (previous != null && previous != accountHash && !clear(context)) return false
        val marker = prefs.getString(SESSION_MARKER, null) ?: UUID.randomUUID().toString()
        val saved = prefs.edit()
            .putString("account_hash", accountHash)
            .putString(SESSION_MARKER, marker)
            .putString(RECIPIENT_ID, sha256("$account:$token"))
            .putString("token_hash", sha256(token))
            .putString("copy", JSONObject(copy).toString())
            .putBoolean("allow_text", allowText)
            .commit()
        if (saved) ensureChannel(context, copy)
        return saved
    }

    @Synchronized
    fun clear(context: Context): Boolean {
        pendingOpen = null
        val prefs = preferences(context)
        val cleared = prefs.edit()
            .remove(RECIPIENT_ID)
            .remove("account_hash")
            .remove(SESSION_MARKER)
            .remove("token_hash")
            .remove("copy")
            .remove("allow_text")
            .remove("seen")
            .commit()
        manager(context).activeNotifications
            .filter { it.notification.channelId == CHANNEL_ID }
            .forEach { manager(context).cancel(it.tag, it.id) }
        return cleared
    }

    fun tokenChanged(context: Context, token: String) {
        synchronized(this) {
            val prefs = preferences(context)
            val current = prefs.getString("token_hash", null)
            if (current != null && current != sha256(token)) {
                // A rotated token needs a new recipient binding. Existing
                // alerts and their tap intents still belong to this session.
                prefs.edit().remove(RECIPIENT_ID).remove("token_hash").commit()
            }
        }
        onChange?.invoke("changed")
    }

    @Synchronized
    fun acceptOpen(context: Context, intent: Intent): Boolean {
        if (intent.action != OPEN) return false
        val marker = intent.getStringExtra(SESSION_MARKER) ?: return false
        val id = intent.getStringExtra(NOTIFICATION_ID) ?: return false
        val sequence = intent.getStringExtra(SEQUENCE) ?: return false
        val prefs = preferences(context)
        if (marker != prefs.getString(SESSION_MARKER, null) || !isUuid(id) ||
            (sequence.toLongOrNull() ?: 0) <= 0
        ) return false
        pendingOpen = mapOf(NOTIFICATION_ID to id, SEQUENCE to sequence)
        intent.removeExtra(SESSION_MARKER)
        return true
    }

    @Synchronized
    fun takeOpen(): Map<String, String>? = pendingOpen.also { pendingOpen = null }

    @SuppressLint("MissingPermission") // Checked by hasPermission before posting.
    @Synchronized
    fun receive(context: Context, data: Map<String, String>) {
        if (data["version"] != "1" || !hasPermission(context)) return
        val prefs = preferences(context)
        val recipient = data[RECIPIENT_ID] ?: return
        if (recipient != prefs.getString(RECIPIENT_ID, null)) return
        val marker = prefs.getString(SESSION_MARKER, null) ?: return
        val id = data[NOTIFICATION_ID]?.takeIf(::isUuid) ?: return
        val sequence = data[SEQUENCE]?.takeIf { (it.toLongOrNull() ?: 0) > 0 } ?: return
        val seen = prefs.getString("seen", "").orEmpty().split(",").filter(String::isNotEmpty)
        if (id in seen) return

        val copy = parseObject(prefs.getString("copy", null)) ?: return
        val language = language(context, copy.optString("language"))
        val title = copy.optString("title_$language")
        val generic = copy.optString("body_$language")
        if (title.isEmpty() || generic.isEmpty()) return
        val body = if (data["localization_key"] == "pushLocalizedBody" &&
            prefs.getBoolean("allow_text", false)
        ) {
            parseObject(data["localization_args"])?.optString(language)
                ?.takeIf(String::isNotEmpty) ?: generic
        } else {
            generic
        }
        ensureChannel(context, mapOf("language" to language,
            "channel_$language" to copy.optString("channel_$language")))
        val intent = Intent(context, MainActivity::class.java)
            .setAction(OPEN)
            // The type distinguishes PendingIntents without sending a URI to
            // Flutter's platform deep-link handler.
            .setType("application/vnd.campus.notification.$id")
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(SESSION_MARKER, marker)
            .putExtra(NOTIFICATION_ID, id)
            .putExtra(SEQUENCE, sequence)
        val tap = PendingIntent.getActivity(
            context, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val alert = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setVisibility(Notification.VISIBILITY_SECRET)
            .setContentIntent(tap)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .build()
        if (!prefs.edit().putString("seen", (seen + id).takeLast(SEEN_LIMIT).joinToString(","))
                .commit()
        ) return
        manager(context).notify(id, NOTIFICATION_SLOT, alert)
        onChange?.invoke("received")
    }

    private fun ensureChannel(context: Context, copy: Map<String, String>) {
        val language = language(context, copy["language"].orEmpty())
        val name = copy["channel_$language"] ?: return
        manager(context).createNotificationChannel(
            NotificationChannel(CHANNEL_ID, name, NotificationManager.IMPORTANCE_HIGH),
        )
    }

    private fun language(context: Context, selected: String): String {
        if (selected == "ru" || selected == "en") return selected
        val locales = context.resources.configuration.locales
        return (0 until locales.size()).map { locales[it].language }
            .firstOrNull { it == "ru" || it == "en" } ?: "en"
    }

    private fun parseObject(value: String?): JSONObject? =
        value?.let { runCatching { JSONObject(it) }.getOrNull() }

    private fun isUuid(value: String): Boolean =
        runCatching { UUID.fromString(value).toString() == value }.getOrDefault(false)

    private fun sha256(value: String): String =
        MessageDigest.getInstance("SHA-256").digest(value.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
}
