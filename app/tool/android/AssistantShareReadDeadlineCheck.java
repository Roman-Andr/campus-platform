package io.github.romanandr.campus;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;

final class AssistantShareReadDeadlineCheck {
    public static void main(String[] args) throws IOException {
        byte[] expected = {1, 2, 3};
        try (var input = new ByteArrayInputStream(expected)) {
            var delivered = new ArrayList<byte[]>();
            var normal = new AssistantShareReadDeadline<byte[]>(8, delivered::add);
            require(normal.finish(input.readAllBytes(), 6));
            require(!normal.finish(null, 8));
            require(delivered.size() == 1 && Arrays.equals(delivered.get(0), expected));
        }

        var delivered = new ArrayList<byte[]>();
        var timeout = new AssistantShareReadDeadline<byte[]>(8, delivered::add);
        require(timeout.finish(null, 8));
        require(!timeout.finish(expected, 9));
        require(delivered.size() == 1 && delivered.get(0) == null);

        delivered.clear();
        var lateBeforeWatchdog = new AssistantShareReadDeadline<byte[]>(8, delivered::add);
        require(lateBeforeWatchdog.finish(expected, 9));
        require(!lateBeforeWatchdog.finish(null, 10));
        require(delivered.size() == 1 && delivered.get(0) == null);

        delivered.clear();
        var canceled = new AssistantShareReadDeadline<byte[]>(8, delivered::add);
        require(canceled.finish(null, 3));
        require(!canceled.finish(expected, 4));
        require(delivered.size() == 1 && delivered.get(0) == null);
        System.out.println("4/4 native share result-state checks passed");
    }

    private static void require(boolean condition) {
        if (!condition) throw new AssertionError("Unexpected Android share result state");
    }
}
