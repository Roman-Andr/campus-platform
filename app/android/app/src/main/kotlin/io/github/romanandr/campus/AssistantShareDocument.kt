package io.github.romanandr.campus

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Process
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.nio.ByteBuffer

/** A single temporary document grant. Intake never queries or opens its provider. */
internal object AssistantShareDocument {
    private const val PDF = "application/pdf"
    private const val DOCX =
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    private const val TXT = "text/plain"
    private const val READ = Intent.FLAG_GRANT_READ_URI_PERMISSION
    private const val MAX_BYTES = 5 * 1024 * 1024

    data class Source(val uri: Uri, val declaredType: String)
    data class Bytes(val mime: String, val value: ByteArray)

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

    fun read(
        context: Context,
        source: Source,
        configuredLimit: Int,
        ticket: AssistantSharePhotoWorker.Ticket<*>,
    ): Bytes? {
        val max = minOf(MAX_BYTES, configuredLimit)
        if (max <= 0 || ticket.canceled) return null
        val cancel = ticket.signal
        return try {
            if (context.checkUriPermission(source.uri, Process.myPid(), Process.myUid(), READ) !=
                PackageManager.PERMISSION_GRANTED
            ) return null
            cancel.throwIfCanceled()
            val descriptor =
                context.contentResolver.openAssetFileDescriptor(source.uri, "r", cancel)
                    ?: return null
            descriptor.use { asset ->
                if (!ticket.useDescriptor(asset) || asset.length > max) return null
                asset.createInputStream().use { input ->
                    if (!ticket.useStream(input)) return null
                    val output = ByteArrayOutputStream(minOf(8192, max))
                    val buffer = ByteArray(8192)
                    while (true) {
                        if (ticket.canceled) return null
                        cancel.throwIfCanceled()
                        val available = max - output.size()
                        val count = input.read(buffer, 0, minOf(available + 1, buffer.size))
                        if (count < 0) break
                        if (count == 0 || count > available) return null
                        output.write(buffer, 0, count)
                    }
                    val bytes = output.toByteArray()
                    if (!matches(source.declaredType, bytes)) return null
                    cancel.throwIfCanceled()
                    if (ticket.canceled) null else Bytes(source.declaredType, bytes)
                }
            }
        } catch (_: IOException) {
            null
        } catch (_: RuntimeException) {
            null
        }
    }

    private fun matches(mime: String, bytes: ByteArray): Boolean {
        if (bytes.isEmpty()) return false
        return when (mime) {
            PDF -> bytes.startsWith(0x25, 0x50, 0x44, 0x46, 0x2d) // %PDF-
            // Only inspect the ZIP signature here. The existing server-side
            // local preview validates the DOCX structure and expansion limits.
            DOCX -> bytes.startsWith(0x50, 0x4b, 0x03, 0x04)
            TXT -> {
                Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes))
                !bytes.contains(0.toByte())
            }
            else -> false
        }
    }

    private fun ByteArray.startsWith(vararg prefix: Int): Boolean =
        size >= prefix.size && prefix.indices.all { this[it] == prefix[it].toByte() }
}
