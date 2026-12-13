package io.github.romanandr.campus

import android.content.Context
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import java.io.Closeable
import java.io.IOException

/** Process-wide lane: a provider that ignores cancellation cannot grow a queue. */
internal object AssistantSharePhotoWorker {
    internal class Ticket<T : Any>(
        var completion: ((T?) -> Unit)?,
    ) {
        val signal = CancellationSignal()
        @Volatile var canceled = false
        var reading = true
        var cleanup = 0
        var descriptor: Closeable? = null
        var stream: Closeable? = null

        fun useDescriptor(resource: Closeable) = attach(this, resource, stream = false)
        fun useStream(resource: Closeable) = attach(this, resource, stream = true)
        fun clearCompletion() { completion = null }
    }

    private val main = Handler(Looper.getMainLooper())
    private var active: Ticket<*>? = null

    fun start(
        application: Context,
        source: AssistantSharePhoto.Source,
        limit: Int,
        completion: (AssistantSharePhoto.Photo?) -> Unit,
    ): Ticket<AssistantSharePhoto.Photo>? =
        start({ AssistantSharePhoto.read(application, source, limit, it) }, completion)

    @Synchronized
    fun <T : Any> start(
        read: (Ticket<T>) -> T?,
        completion: (T?) -> Unit,
    ): Ticket<T>? {
        if (active != null) return null
        val ticket = Ticket(completion)
        active = ticket
        Thread({
            var bytes: T? = null
            try {
                bytes = read(ticket)
            } finally {
                stopReading(ticket)
                val delivered = bytes
                main.post { takeCompletion(ticket)?.invoke(delivered) }
            }
        }, "campus-share-read").start()
        return ticket
    }

    @Synchronized
    private fun attach(ticket: Ticket<*>, resource: Closeable, stream: Boolean): Boolean {
        if (ticket.canceled) return false
        if (stream) ticket.stream = resource else ticket.descriptor = resource
        return true
    }

    @Synchronized
    private fun <T : Any> takeCompletion(ticket: Ticket<T>): ((T?) -> Unit)? =
        ticket.completion.also { ticket.completion = null }

    @Synchronized
    private fun stopReading(ticket: Ticket<*>) {
        ticket.reading = false
        ticket.descriptor = null
        ticket.stream = null
        release(ticket)
    }

    @Synchronized
    fun cancel(ticket: Ticket<*>) {
        ticket.clearCompletion()
        if (ticket.canceled) return
        ticket.canceled = true
        if (!ticket.reading) return
        val descriptor = ticket.descriptor
        val stream = ticket.stream
        ticket.cleanup = 3
        // Neither a stalled provider cancellation nor a blocking close runs on
        // the UI thread or prevents the other operation from being attempted.
        Thread({
            try {
                ticket.signal.cancel()
            } catch (_: RuntimeException) {
                // Provider may already have revoked or closed its side.
            } finally {
                endCleanup(ticket)
            }
        }, "campus-share-signal").start()
        Thread({
            try {
                close(descriptor)
            } finally {
                endCleanup(ticket)
            }
        }, "campus-share-descriptor").start()
        Thread({
            try {
                close(stream)
            } finally {
                endCleanup(ticket)
            }
        }, "campus-share-stream").start()
    }

    @Synchronized
    private fun endCleanup(ticket: Ticket<*>) {
        ticket.cleanup--
        release(ticket)
    }

    private fun release(ticket: Ticket<*>) {
        if (active === ticket && !ticket.reading && ticket.cleanup == 0) active = null
    }

    private fun close(resource: Closeable?) {
        try {
            resource?.close()
        } catch (_: IOException) {
            // The worker may have closed it already.
        } catch (_: RuntimeException) {
            // The worker may have closed it already.
        }
    }
}
