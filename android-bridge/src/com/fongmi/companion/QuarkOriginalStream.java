package com.fongmi.companion;

import com.fongmi.companion.NetdiskChunkProxy.Chunk;
import com.fongmi.companion.NetdiskChunkProxy.Entry;
import com.github.catvod.utils.DebugLog;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.util.ArrayDeque;
import java.util.LinkedHashMap;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.TreeMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import java.util.regex.Pattern;

/** A pull stream for a resolved, untransformed Quark file. The site owns the HTTP listener. */
public final class QuarkOriginalStream extends InputStream {
    private static final long LARGE_FILE = 16L << 30;
    // A cold MKV tail-index request can take longer than the first read at offset zero.
    private static final int FIRST_BLOCK_TIMEOUT_SECONDS = 15;
    private static final int HEAD_WAIT_MS = 650;
    private static final int MIN_HEAD_PROGRESS = 64 * 1024;
    private static final int RECOVERY_DISTANCE = 16 * NetdiskChunkProxy.CHUNK;
    private static final Pattern CDN = Pattern.compile("(?:video-play|dl)-[a-z0-9-]+\\.drive\\.quark\\.cn");
    private static final ExecutorService WORKERS = Executors.newFixedThreadPool(NetdiskChunkProxy.MAX_WINDOW, task -> {
        Thread thread = new Thread(task, "quark-original");
        thread.setDaemon(true);
        return thread;
    });

    private final Entry entry;
    private final long end;
    private final long length;
    private final ArrayDeque<MediaChunk> pending = new ArrayDeque<>();
    private String version;
    private Suffix rescue;
    private long nextRescueAt;
    private long next;
    private int window = NetdiskChunkProxy.START_WINDOW;
    private volatile boolean closed;
    private byte[] current;
    private int cursor;

    private QuarkOriginalStream(Entry entry, long start, long end) {
        this.entry = entry;
        this.next = start;
        this.end = end;
        this.length = end - start + 1;
    }

    /** The site uses -1 for an ordinary chunked response. */
    public static long responseLength(InputStream body) {
        return body instanceof QuarkOriginalStream stream ? stream.length : -1L;
    }

    /** Null leaves the original dispatcher in charge, before any response is committed. */
    public static Object[] tryOpen(String url, Map<?, ?> headers, long total, boolean transformed) {
        if (transformed || total < LARGE_FILE || headers == null || !isMedia(url)) return null;
        var upstream = new TreeMap<String, String>(String.CASE_INSENSITIVE_ORDER);
        for (var pair : headers.entrySet()) {
            if (!(pair.getKey() instanceof String key) || !(pair.getValue() instanceof String value)
                    || value.indexOf('\n') >= 0 || value.indexOf('\r') >= 0) return null;
            switch (key.toLowerCase(Locale.ROOT)) {
                case "cookie", "user-agent", "referer", "origin", "range", "accept" -> {
                    if (upstream.put(key, value) != null) return null;
                }
                case "if-range", "if-match", "if-none-match", "if-modified-since", "if-unmodified-since",
                        "authorization" -> { return null; }
            }
        }
        String range = upstream.remove("Range");
        long[] span = NetdiskChunkProxy.parseRange(range, total);
        if (range != null && (span == null || span[0] < 0)) return null;
        long start = span == null ? 0 : span[0];
        long end = span == null ? total - 1 : span[1];
        upstream.put("Accept-Encoding", "identity");
        Entry entry = new Entry(url, upstream);
        entry.total = total;
        entry.strictMedia = true;
        var stream = new QuarkOriginalStream(entry, start, end);
        try {
            if (!stream.advance()) return null;
        } catch (IOException failure) {
            stream.close();
            DebugLog.line("Netdisk", "Quark original first block unavailable, retaining site downloader");
            return null;
        }
        var metadata = new LinkedHashMap<String, String>();
        metadata.put("Accept-Ranges", "bytes");
        metadata.put("Content-Length", Long.toString(stream.length));
        if (span != null) metadata.put("Content-Range", "bytes " + start + "-" + end + "/" + total);
        DebugLog.line("Netdisk", "Quark original verified, using host chunks");
        return new Object[]{span == null ? 200 : 206, "application/octet-stream", stream, metadata};
    }

    static boolean mediaType(String value) {
        if (value == null) return true;
        String mime = value.split(";", 2)[0].trim().toLowerCase(Locale.ROOT);
        return mime.startsWith("video/") || mime.equals("application/octet-stream")
                || mime.equals("application/x-matroska") || mime.equals("binary/octet-stream");
    }

    private static boolean isMedia(String address) {
        if (address == null || address.length() > 16384) return false;
        try {
            URI uri = URI.create(address);
            String path = uri.getPath();
            return "https".equalsIgnoreCase(uri.getScheme()) && uri.getHost() != null
                    && CDN.matcher(uri.getHost().toLowerCase(Locale.ROOT)).matches()
                    && (uri.getPort() == -1 || uri.getPort() == 443)
                    && uri.getRawUserInfo() == null && uri.getRawFragment() == null
                    && path != null && path.length() > 1 && !path.startsWith("/1/clouddrive/")
                    && !path.toLowerCase(Locale.ROOT).endsWith(".m3u8");
        } catch (IllegalArgumentException invalid) { return false; }
    }

    private abstract static class RacingChunk extends Chunk {
        // Publish only the immutable prefix. The result is private until the response closes.
        volatile int received;
        volatile boolean discarded;

        RacingChunk(Entry entry, long from, long to) {
            super(entry, from, to);
        }

        // HttpURLConnection.disconnect() may wait for a blocked socket read. Let the
        // worker unwind fetchRange instead of delaying delivery of the winning block.
        final void discard() {
            discarded = true;
            future.cancel(true);
        }

        final byte[] readRemaining(InputStream in, byte[] data) throws IOException {
            while (received < data.length) {
                if (discarded) throw new IOException("Cancelled media read");
                int count = in.read(data, received, data.length - received);
                if (count <= 0) throw new IOException("Short media block");
                received += count;
            }
            return data;
        }
    }

    private static final class MediaChunk extends RacingChunk {
        private static final Pattern STRONG_TAG = Pattern.compile("\"[!#-~]{1,512}\"");
        private final boolean first;
        private String tag;
        private byte[] buffer;
        private volatile boolean verified;
        private int attempts;
        private boolean resumed;

        MediaChunk(Entry entry, long from, long to, boolean first) {
            super(entry, from, to);
            this.first = first;
        }

        @Override public byte[] call() throws IOException {
            byte[] result = super.call();
            verified = true;
            return result;
        }

        private synchronized void startAttempt() throws IOException {
            if (discarded || ++attempts > NetdiskChunkProxy.ATTEMPTS) throw new IOException("Media retries exhausted");
        }

        synchronized Suffix reserveSuffix(String version, int previous) {
            int prefix = received;
            if (attempts != 1 || buffer == null || !version.equals(tag) || prefix >= buffer.length) return null;
            // A brief gap between reads is normal. Only hedge a stalled or trickling head.
            if (prefix - previous >= MIN_HEAD_PROGRESS ||
                    (prefix > previous && buffer.length - prefix < 128 * 1024)) return null;
            Suffix suffix = NetdiskChunkProxy.submit(new Suffix(this, prefix, version), WORKERS, false);
            if (suffix != null) attempts++;
            return suffix;
        }

        @Override byte[] fetch() throws IOException {
            startAttempt();
            if (received == 0) return super.fetch();
            // Spend at most one of the existing retry attempts on the missing suffix.
            if (resumed || received == buffer.length) throw new IOException("Media block incomplete");
            resumed = true;
            return fetchRange(from + received, tag);
        }

        @Override byte[] readBody(HttpURLConnection conn, InputStream in, int expected, long declared)
                throws IOException {
            String etag = conn.getHeaderField("ETag");
            if (resumed) {
                if (declared != expected || !tag.equals(etag)) throw new IOException("Media resume mismatch");
            } else {
                tag = etag != null && STRONG_TAG.matcher(etag).matches() ? etag : null;
                if (first || tag == null || declared < 0) return super.readBody(conn, in, expected, declared);
                synchronized (this) {
                    buffer = new byte[expected];
                }
            }
            return readRemaining(in, buffer);
        }
    }

    /** One conditional request. A failed hedge never replaces the original response. */
    private static final class Suffix extends RacingChunk {
        private final String version;
        private final byte[] original;
        private final int prefix;

        Suffix(MediaChunk source, int prefix, String version) {
            super(source.entry, source.from + prefix, source.to);
            this.original = source.buffer;
            this.prefix = prefix;
            this.version = version;
        }

        @Override public byte[] call() throws IOException {
            return fetchRange(from, version);
        }

        @Override byte[] readBody(HttpURLConnection conn, InputStream in, int expected, long declared)
                throws IOException {
            if (declared != expected || !version.equals(conn.getHeaderField("ETag"))) {
                throw new IOException("Unverified media suffix");
            }
            byte[] result = new byte[prefix + expected];
            System.arraycopy(original, 0, result, 0, prefix);
            received = prefix;
            return readRemaining(in, result);
        }
    }

    // Seven verified successors in a 15-block window leave at most eight
    // unfinished transfers. The next free worker can serve the head immediately.
    private synchronized Suffix tryRescue(MediaChunk head, int previous) {
        if (closed || head.future.isDone() || pending.peekFirst() != head || pending.size() < 3) return null;
        int ready = 0;
        for (MediaChunk later : pending) {
            if (later != head && later.verified && version.equals(later.tag)) ready++;
        }
        if (ready < Math.min(NetdiskChunkProxy.MAX_WINDOW - 1, pending.size() - 1)) return null;
        rescue = head.reserveSuffix(version, previous);
        if (rescue != null) nextRescueAt = head.from + Math.min(RECOVERY_DISTANCE, end - head.from);
        return rescue;
    }

    private synchronized void retireRescue() {
        if (rescue == null) return;
        rescue.discard();
        rescue.releaseBudget();
        rescue = null;
    }

    private byte[] awaitHead(MediaChunk head) throws IOException, InterruptedException, ExecutionException {
        if (head.future.isDone() || version == null || head.from < nextRescueAt) {
            return head.await();
        }
        while (true) {
            int previous = head.received;
            try {
                return head.future.get(HEAD_WAIT_MS, TimeUnit.MILLISECONDS);
            } catch (TimeoutException slow) {
                Suffix suffix = tryRescue(head, previous);
                if (suffix != null) return race(head, suffix);
            }
        }
    }

    private byte[] race(MediaChunk head, Suffix suffix) throws IOException, InterruptedException, ExecutionException {
        try {
            try {
                while (!suffix.future.isDone()) {
                    try {
                        return head.future.get(40, TimeUnit.MILLISECONDS);
                    } catch (TimeoutException waiting) {
                        // The network read can still complete before the conditional request.
                    }
                }
                if (head.future.isDone()) return head.future.get();
            } catch (ExecutionException lostOriginal) {
                // The independently validated suffix can outlive a failed connection.
                return suffix.future.get();
            }
            try {
                byte[] result = suffix.future.get();
                head.discard();
                return result;
            } catch (ExecutionException failedSuffix) {
                return head.await();
            }
        } finally {
            retireRescue();
        }
    }

    // Separate lookahead from active downloads. Fast workers may start adjacent blocks
    // even if the oldest is slow. Read order and the shared block budget remain fixed.
    private void fill() throws IOException {
        if (closed) throw new IOException("Closed media stream");
        int limit = window < NetdiskChunkProxy.MAX_WINDOW ? window : NetdiskChunkProxy.GLOBAL_CHUNK_BUDGET;
        // Reserve one shared slot only while the next head is eligible for rescue.
        if (version != null && limit == NetdiskChunkProxy.GLOBAL_CHUNK_BUDGET &&
                (pending.isEmpty() || pending.peekFirst().from >= nextRescueAt)) limit--;
        while (next <= end && pending.size() < limit) {
            boolean first = current == null && pending.isEmpty();
            int bytes = first ? NetdiskChunkProxy.FIRST_CHUNK : NetdiskChunkProxy.CHUNK;
            long last = next + Math.min(end - next, bytes - 1L);
            MediaChunk part = NetdiskChunkProxy.submit(new MediaChunk(entry, next, last, first), WORKERS, pending.isEmpty());
            if (part == null) break;
            pending.addLast(part);
            next = last + 1;
        }
    }

    private boolean advance() throws IOException {
        MediaChunk part;
        synchronized (this) {
            fill();
            part = pending.peekFirst();
            if (part == null) return false;
        }
        byte[] data;
        try {
            data = current == null
                    ? part.future.get(FIRST_BLOCK_TIMEOUT_SECONDS, TimeUnit.SECONDS)
                    : awaitHead(part);
            // Check in playback order even if later requests finished before the first.
            if (version == null) version = part.tag;
            if (part.tag != null && !part.tag.equals(version)) throw new IOException("Media changed");
        } catch (InterruptedException interrupted) {
            close();
            Thread.currentThread().interrupt();
            throw new java.io.InterruptedIOException();
        } catch (IOException | java.util.concurrent.ExecutionException | java.util.concurrent.TimeoutException
                | java.util.concurrent.CancellationException failure) {
            close();
            // Upstream exceptions can contain a signed media URL.
            throw new IOException("Quark media block unavailable");
        }
        synchronized (this) {
            if (closed) throw new IOException("Closed media stream");
            pending.removeFirst().releaseBudget();
            current = data;
            cursor = 0;
            if (window < NetdiskChunkProxy.MAX_WINDOW) window++;
            fill();
            return true;
        }
    }

    @Override public int read(byte[] bytes, int offset, int length) throws IOException {
        Objects.checkFromIndexSize(offset, length, bytes.length);
        if (closed) throw new IOException("Closed media stream");
        if (length == 0) return 0;
        if (cursor == current.length && !advance()) return -1;
        int count = Math.min(length, current.length - cursor);
        System.arraycopy(current, cursor, bytes, offset, count);
        cursor += count;
        return count;
    }

    @Override public int read() throws IOException {
        if (closed) throw new IOException("Closed media stream");
        if (cursor == current.length && !advance()) return -1;
        return current[cursor++] & 255;
    }

    @Override public synchronized void close() {
        if (closed) return;
        closed = true;
        retireRescue();
        for (Chunk part : pending) {
            part.cancel();
            part.releaseBudget();
        }
        pending.clear();
    }
}
