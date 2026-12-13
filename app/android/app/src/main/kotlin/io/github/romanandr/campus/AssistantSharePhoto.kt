package io.github.romanandr.campus

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Process
import java.io.ByteArrayOutputStream
import java.io.IOException

/** One temporarily granted image stream. No storage permission or persistent copy. */
internal object AssistantSharePhoto {
    private const val MAX_BYTES = 10 * 1024 * 1024
    private const val MAX_PIXELS = 40_000_000L
    private const val READ = Intent.FLAG_GRANT_READ_URI_PERMISSION
    private val supported = setOf("image/jpeg", "image/png", "image/webp")

    data class Source(val uri: Uri, val declaredType: String)
    data class Photo(val mime: String, val bytes: ByteArray)

    fun extract(intent: Intent): Source? {
        val type = intent.type ?: return null
        if (intent.action != Intent.ACTION_SEND ||
            (type != "image/*" && type !in supported) ||
            (intent.flags and READ) == 0
        ) return null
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
        configuredMax: Int,
        ticket: AssistantSharePhotoWorker.Ticket<*>,
    ): Photo? {
        val cancel = ticket.signal
        val max = minOf(MAX_BYTES, configuredMax)
        if (max < 16) return null
        return try {
            if (context.checkUriPermission(source.uri, Process.myPid(), Process.myUid(), READ) !=
                PackageManager.PERMISSION_GRANTED
            ) return null
            if (ticket.canceled) return null
            cancel.throwIfCanceled()
            val resolver = context.contentResolver
            val descriptor = resolver.openAssetFileDescriptor(source.uri, "r", cancel) ?: return null
            descriptor.use { asset ->
                if (!ticket.useDescriptor(asset) || asset.length > max) return null
                asset.createInputStream().use { input ->
                    if (!ticket.useStream(input)) return null
                    val header = ByteArray(16)
                    var filled = 0
                    while (filled < header.size) {
                        if (ticket.canceled) return null
                        cancel.throwIfCanceled()
                        val count = input.read(header, filled, header.size - filled)
                        if (count <= 0) return null
                        filled += count
                    }
                    val mime = signature(header) ?: return null
                    if (source.declaredType != "image/*" && source.declaredType != mime) return null
                    val output = ByteArrayOutputStream(8192.coerceAtMost(max))
                    output.write(header)
                    val buffer = ByteArray(8192)
                    while (true) {
                        if (ticket.canceled) return null
                        cancel.throwIfCanceled()
                        val available = max - output.size()
                        val read = input.read(buffer, 0, minOf(available + 1, buffer.size))
                        if (read < 0) break
                        if (read == 0 || read > available) return null
                        output.write(buffer, 0, read)
                    }
                    if (ticket.canceled) return null
                    val bytes = output.toByteArray()
                    if (!completeContainer(bytes, mime)) return null
                    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                    if (bounds.outMimeType != mime || bounds.outWidth <= 0 || bounds.outHeight <= 0 ||
                        bounds.outWidth.toLong() * bounds.outHeight > MAX_PIXELS
                    ) return null
                    cancel.throwIfCanceled()
                    // Check the bitstream can decode, but never allocate the source-size bitmap.
                    val sample = BitmapFactory.Options().apply { inSampleSize = 1 }
                    while (maxOf(bounds.outWidth, bounds.outHeight) / sample.inSampleSize > 512) {
                        sample.inSampleSize *= 2
                    }
                    val probe = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, sample) ?: return null
                    probe.recycle()
                    cancel.throwIfCanceled()
                    Photo(mime, bytes)
                }
            }
        } catch (_: IOException) {
            null
        } catch (_: RuntimeException) {
            // Includes canceled, revoked, and faulty content-provider reads.
            null
        }
    }

    private fun signature(bytes: ByteArray): String? = when {
        octet(bytes, 0) == 255 && octet(bytes, 1) == 216 && octet(bytes, 2) == 255 -> "image/jpeg"
        bytes.copyOfRange(0, 8).contentEquals(byteArrayOf(
            0x89.toByte(), 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a,
        )) && bytes.copyOfRange(12, 16).decodeToString() == "IHDR" -> "image/png"
        bytes.copyOfRange(0, 4).decodeToString() == "RIFF" &&
            bytes.copyOfRange(8, 12).decodeToString() == "WEBP" &&
            bytes.copyOfRange(12, 16).decodeToString() in setOf("VP8 ", "VP8L", "VP8X") -> "image/webp"
        else -> null
    }

    private fun completeContainer(bytes: ByteArray, mime: String): Boolean = when (mime) {
        "image/jpeg" -> octet(bytes, bytes.size - 2) == 255 &&
            octet(bytes, bytes.size - 1) == 217
        "image/png" -> bytes.copyOfRange(bytes.size - 12, bytes.size).contentEquals(
            byteArrayOf(0, 0, 0, 0, 0x49, 0x45, 0x4e, 0x44, 0xae.toByte(), 0x42, 0x60, 0x82.toByte()),
        )
        "image/webp" -> 8 + (0..3).sumOf { octet(bytes, 4 + it).toLong() shl (8 * it) } ==
            bytes.size.toLong()
        else -> false
    }

    private fun octet(bytes: ByteArray, offset: Int) = bytes[offset].toInt() and 255

}
