package io.github.romanandr.campus;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.concurrent.atomic.AtomicInteger;

final class AssistantShareReadDeadlineCheck {
    public static void main(String[] args) throws IOException {
        byte[] expected = {1, 2, 3};
        try (var input = new ByteArrayInputStream(expected)) {
            var delivered = new ArrayList<byte[]>();
            var normal = new AssistantShareReadDeadline<byte[]>(
                    8, delivered::add, () -> require(false));
            require(normal.finish(input.readAllBytes(), 6));
            require(!normal.finish(null, 8));
            require(delivered.size() == 1 && Arrays.equals(delivered.get(0), expected));
        }

        var delivered = new ArrayList<byte[]>();
        var timeouts = new AtomicInteger();
        var timeout = new AssistantShareReadDeadline<byte[]>(
                8, delivered::add, timeouts::incrementAndGet);
        require(timeout.finish(null, 8));
        require(!timeout.finish(expected, 9));
        require(delivered.isEmpty() && timeouts.get() == 1);

        var lateBeforeWatchdog = new AssistantShareReadDeadline<byte[]>(
                8, delivered::add, timeouts::incrementAndGet);
        require(lateBeforeWatchdog.finish(expected, 9));
        require(!lateBeforeWatchdog.finish(null, 10));
        require(delivered.isEmpty() && timeouts.get() == 2);

        var canceled = new AssistantShareReadDeadline<byte[]>(
                8, delivered::add, () -> require(false));
        require(canceled.cancel());
        require(!canceled.finish(expected, 9));
        require(delivered.size() == 1 && delivered.get(0) == null);
        System.out.println("4/4 native share result-state checks passed");
    }

    private static void require(boolean condition) {
        if (!condition) throw new AssertionError("Unexpected Android share result state");
    }
}
