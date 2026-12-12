package io.github.romanandr.campus;

import java.util.function.Consumer;

/** UI-thread-only exactly-once result for a single Android share read. */
final class AssistantShareReadDeadline<T> {
    private final long expiresAt;
    private final Consumer<T> deliver;
    private boolean finished;

    AssistantShareReadDeadline(long expiresAt, Consumer<T> deliver) {
        this.expiresAt = expiresAt;
        this.deliver = deliver;
    }

    boolean finish(T value, long now) {
        if (finished) {
            return false;
        }
        finished = true;
        deliver.accept(now < expiresAt ? value : null);
        return true;
    }
}
