package io.github.romanandr.campus

import android.content.Context
import android.content.Intent

/** Keeps share payloads out of Flutter deep links, logs and durable storage. */
internal object AssistantShareText {
    const val CHANNEL = "campus/assistant_share"
    private const val MAX_CODE_UNITS = 8_000

    fun isShare(intent: Intent?) = intent?.action == Intent.ACTION_SEND

    fun inertIntent(context: Context) =
        Intent(context, MainActivity::class.java).setAction(Intent.ACTION_MAIN)

    fun extract(intent: Intent): String? {
        if (!isShare(intent) || intent.type !in setOf("text/plain", "text/uri-list")) return null
        return try {
            val clip = intent.clipData
            if (clip != null && (clip.itemCount != 1 || clip.getItemAt(0).uri != null)) return null
            if (intent.hasExtra(Intent.EXTRA_STREAM)) return null
            // Do not read Intent.data, coerce a ClipData URI, or resolve links.
            val value = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)
                ?: clip?.getItemAt(0)?.text
                ?: return null
            if (value.length > MAX_CODE_UNITS || value.isBlank() || '\u0000' in value) null
            else value.toString()
        } catch (_: RuntimeException) {
            // Exported Activity: malformed parcelables are untrusted input.
            null
        }
    }
}
