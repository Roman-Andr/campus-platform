package io.github.romanandr.campus

import android.content.Intent
import android.net.Uri
import android.os.Build

/** A single temporary document grant. Intake never queries or opens its provider. */
internal object AssistantShareDocument {
    private const val PDF = "application/pdf"
    private const val DOCX =
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    private const val TXT = "text/plain"
    private const val READ = Intent.FLAG_GRANT_READ_URI_PERMISSION

    data class Source(val uri: Uri, val declaredType: String)

    fun isTransfer(intent: Intent): Boolean {
        if (intent.action != Intent.ACTION_SEND) return false
        return when (intent.type) {
            PDF, DOCX -> true
            TXT -> try {
                intent.hasExtra(Intent.EXTRA_STREAM) ||
                    intent.clipData?.let { clip ->
                        clip.itemCount > 0 && clip.getItemAt(0).uri != null
                    } == true
            } catch (_: RuntimeException) {
                true // Malformed document-shaped metadata cannot become caption text.
            }
            else -> false
        }
    }

    fun extract(intent: Intent): Source? {
        val type = intent.type ?: return null
        if (!isTransfer(intent) || (intent.flags and READ) == 0) return null
        return try {
            val clip = intent.clipData
            if (clip != null && clip.itemCount != 1) return null
            val clipped = clip?.getItemAt(0)?.uri
            val stream = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
            }
            if (intent.hasExtra(Intent.EXTRA_STREAM) && stream == null) return null
            if (clipped != null && stream != null && clipped != stream) return null
            val uri = stream ?: clipped ?: return null
            if (uri.scheme != "content" || uri.authority.isNullOrEmpty()) return null
            Source(uri, type)
        } catch (_: RuntimeException) {
            null
        }
    }
}
