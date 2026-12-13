package io.github.romanandr.campus;

import java.util.function.Consumer;

/** UI-thread-only exactly-once result for a single Android share read. */
final class AssistantShareReadDeadline<T> {
    private final long expiresAt;
    private final Consumer<T> deliver;
    private final Runnable onTimeout;
    private boolean finished;

    AssistantShareReadDeadline(long expiresAt, Consumer<T> deliver, Runnable onTimeout) {
        this.expiresAt = expiresAt;
        this.deliver = deliver;
        this.onTimeout = onTimeout;
    }

    boolean finish(T value, long now) {
        return settle(value, now >= expiresAt);
    }

    boolean cancel() {
        return settle(null, false);
    }

    private boolean settle(T value, boolean expired) {
        if (finished) {
            return false;
        }
        finished = true;
        if (expired) {
            onTimeout.run();
        } else {
            deliver.accept(value);
        }
        return true;
    }
}
