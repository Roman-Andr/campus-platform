package io.github.romanandr.campus

/** Single, transient incoming share. Never stores a user id, token or file. */
internal class AssistantShareInbox<T> {
    private data class Entry<T>(val payload: T, val owner: String?)

    private var pending: Entry<T>? = null
    private var session: String? = null
    private var beforeFirstRestore = true

    fun activate(owner: String?) {
        if (beforeFirstRestore) {
            // A cold share may only belong to the session restored on this
            // launch. Restoring no session destroys it, even if sign-in follows.
            pending = if (owner == null) null else pending?.copy(owner = owner)
            beforeFirstRestore = false
        } else if (owner != session) {
            pending = null
        }
        session = owner
    }

    fun offer(payload: T, coldStart: Boolean): Boolean {
        if (pending != null || session == null && !(coldStart && beforeFirstRestore)) return false
        pending = Entry(payload, session)
        return true
    }

    fun take(owner: String): T? {
        val entry = pending ?: return null
        if (session != owner || entry.owner != owner) return null
        pending = null
        return entry.payload
    }

    fun owns(owner: String) = session == owner

    fun discardIf(matches: (T) -> Boolean) {
        if (pending?.let { matches(it.payload) } == true) pending = null
    }

    fun clear() {
        pending = null
        session = null
        beforeFirstRestore = false
    }
}
