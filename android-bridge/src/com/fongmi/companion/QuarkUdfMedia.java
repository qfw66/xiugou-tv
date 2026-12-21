package com.fongmi.companion;

import com.fongmi.companion.GuardProxyServer.Span;

import java.io.BufferedInputStream;
import java.io.DataInputStream;
import java.io.EOFException;
import java.io.IOException;
import java.io.InputStream;
import java.io.InterruptedIOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.concurrent.TimeUnit;

/** A verified member of a raw Range-capable image. Only the helper interprets UDF metadata. */
final class QuarkUdfMedia {
    static final String OPERATION = "xiugou_udf";
    static final String TYPE = "video/mp2t";
    private static final int SECTOR = 2048;
    private static final int VRS_END = 32 * SECTOR;
    private static final int PAGE = 128 * SECTOR;
    private static final int MAX_METADATA_PAGES = 16;
    private static final int MAX_EXTENTS = 128;
    private static final int MAX_ROUTES = 64;
    private static final long MAX_MEMBER = 64L << 30;
    private static final Path HELPER = findHelper();

    private final Map<String, Member> routes = new LinkedHashMap<>(16, 0.75f, true);

    interface RangeBody extends AutoCloseable {
        long total();
        int read(byte[] target, int offset, int count) throws IOException;
        @Override void close() throws IOException;
    }

    @FunctionalInterface
    interface RangeSource {
        RangeBody open(Span span) throws IOException;
    }

    @FunctionalInterface
    interface DiscRange {
        QuarkPanTransfer.Body open(Span span) throws IOException;
    }

    static RangeSource fromDisc(DiscRange source) {
        return span -> {
            QuarkPanTransfer.Body body = source.open(span);
            return new RangeBody() {
                @Override public long total() { return body.total(); }
                @Override public int read(byte[] target, int offset, int count) throws IOException {
                    return body.read(target, offset, count);
                }
                @Override public void close() throws IOException { body.close(); }
            };
        };
    }
    synchronized String publish(Member member) {
        if (routes.size() >= MAX_ROUTES) routes.remove(routes.keySet().iterator().next());
        String id = UUID.randomUUID().toString();
        routes.put(id, member);
        return id;
    }

    synchronized Member member(String id) { return routes.get(id); }

    private static Path findHelper() {
        if (!System.getProperty("os.name", "").toLowerCase(Locale.ROOT).startsWith("windows")) return null;
        String arch = System.getProperty("os.arch", "");
        if (!arch.equals("amd64") && !arch.equals("x86_64")) return null;
        try {
            Path jar = Path.of(QuarkUdfMedia.class.getProtectionDomain().getCodeSource().getLocation().toURI());
            if (!Files.isRegularFile(jar)) return null;
            Path path = jar.resolveSibling("udf").resolve("xiugou-udf.exe");
            return Files.isRegularFile(path) ? path : null;
        } catch (Exception unavailable) {
            return null;
        }
    }

    static boolean available() { return HELPER != null; }

    static Member inspect(Map<String, String> params, DiscRange source) throws IOException {
        return inspectRange(params, fromDisc(source));
    }

    static Member inspectRange(Map<String, String> params, RangeSource source) throws IOException {
        if (!available()) return null;
        long deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(12);
        long imageSize;
        byte[] vrs;
        try (var initial = source.open(new Span(0, VRS_END - 1))) {
            imageSize = initial.total();
            if (imageSize / SECTOR > 0xffffffffL) return null;
            vrs = readExact(initial, VRS_END);
        }
        if (!isUdf(vrs)) return null;
        long left = deadline - System.nanoTime();
        if (left <= 0) throw new InterruptedIOException("UDF probe deadline");
        var command = new ProcessBuilder(HELPER.toString(), Long.toString(imageSize / SECTOR))
                .directory(HELPER.getParent().toFile()).redirectError(ProcessBuilder.Redirect.DISCARD);
        command.environment().clear();
        String systemRoot = System.getenv("SystemRoot");
        if (systemRoot != null) command.environment().put("SystemRoot", systemRoot);
        Process process = command.start();
        process.onExit().orTimeout(left, TimeUnit.NANOSECONDS).exceptionally(error -> {
            process.destroyForcibly();
            return null;
        });
        try (var replies = new DataInputStream(new BufferedInputStream(process.getInputStream()));
             var blocks = process.getOutputStream()) {
            var disc = new Metadata(source, imageSize, deadline);
            for (int reads = 0; reads <= 4096; reads++) {
                if (Thread.currentThread().isInterrupted()) throw new InterruptedIOException("UDF probe cancelled");
                switch (replies.readUnsignedByte()) {
                    case 'R' -> {
                        long lba = Integer.toUnsignedLong(replies.readInt());
                        long count = Integer.toUnsignedLong(replies.readInt());
                        if (count == 0 || count > PAGE / SECTOR || lba + count > imageSize / SECTOR) {
                            throw new IOException("Invalid UDF block request");
                        }
                        disc.read(lba * SECTOR, (int) count * SECTOR, blocks);
                        blocks.flush();
                    }
                    case 'M' -> {
                        Member member = readMember(params, replies, imageSize);
                        if (replies.read() != -1) throw new IOException("Invalid UDF helper output");
                        try {
                            if (!process.waitFor(Math.max(0, deadline - System.nanoTime()), TimeUnit.NANOSECONDS)
                                    || process.exitValue() != 0) throw new IOException("Invalid UDF helper exit");
                        } catch (InterruptedException cancelled) {
                            Thread.currentThread().interrupt();
                            throw new InterruptedIOException("UDF probe cancelled");
                        }
                        return member;
                    }
                    case 'N' -> { return null; }
                    default -> throw new IOException("Invalid UDF helper message");
                }
            }
            throw new IOException("UDF block request limit");
        } finally {
            if (process.isAlive()) process.destroyForcibly();
        }
    }

    private static boolean isUdf(byte[] vrs) {
        int seen = 0;
        for (int i = 16 * SECTOR; i < vrs.length; i += SECTOR) {
            String id = new String(vrs, i + 1, 5, java.nio.charset.StandardCharsets.US_ASCII);
            if (id.equals("CD001")) return false;
            if (seen == 0 && id.equals("BEA01")) seen = 1;
            else if (seen == 1 && (id.equals("NSR02") || id.equals("NSR03"))) seen = 2;
            else if (seen == 2 && id.equals("TEA01")) return true;
        }
        return false;
    }

    private static Member readMember(Map<String, String> params, DataInputStream replies, long imageSize)
            throws IOException {
        long length = replies.readLong();
        int count = replies.readInt();
        if (count < 1 || count > MAX_EXTENTS || length < 4096 || length > Math.min(imageSize, MAX_MEMBER)) {
            throw new IOException("Invalid UDF member length");
        }
        List<Extent> extents = new ArrayList<>(count);
        long offset = 0;
        for (int i = 0; i < count; i++) {
            long start = replies.readLong();
            long size = replies.readLong();
            if (start < SECTOR || start % SECTOR != 0 || size <= 0 || size > length - offset
                    || start > imageSize - size || i + 1 < count && size % SECTOR != 0) {
                throw new IOException("Invalid UDF member extent");
            }
            extents.add(new Extent(offset, start, size));
            offset += size;
        }
        if (offset != length) throw new IOException("Incomplete UDF member extents");
        return new Member(Map.copyOf(params), imageSize, length, List.copyOf(extents));
    }

    private static byte[] readExact(RangeBody in, int count) throws IOException {
        byte[] data = new byte[count];
        int off = 0;
        while (off < count) {
            int n = in.read(data, off, count - off);
            if (n <= 0) throw new EOFException("Incomplete UDF image range");
            off += n;
        }
        return data;
    }

    private record Metadata(RangeSource source, long imageSize, long deadline, Map<Long, byte[]> pages) {
        Metadata(RangeSource source, long imageSize, long deadline) {
            this(source, imageSize, deadline, new LinkedHashMap<>());
        }
        void read(long at, int remaining, java.io.OutputStream output) throws IOException {
            while (remaining > 0) {
                if (deadline - System.nanoTime() <= 0 || Thread.currentThread().isInterrupted()) {
                    throw new InterruptedIOException("UDF probe deadline or cancellation");
                }
                long start = at / PAGE * PAGE;
                byte[] page = pages.get(start);
                if (page == null) {
                    if (pages.size() == MAX_METADATA_PAGES) throw new IOException("UDF metadata page limit");
                    int count = (int) Math.min(PAGE, imageSize - imageSize % SECTOR - start);
                    try (var in = source.open(new Span(start, start + count - 1))) {
                        if (in.total() != imageSize) throw new IOException("UDF image length changed");
                        page = readExact(in, count);
                    }
                    pages.put(start, page);
                }
                int skip = (int) (at - start);
                int count = Math.min(page.length - skip, remaining);
                output.write(page, skip, count);
                remaining -= count;
                at += count;
            }
        }
    }

    record Extent(long memberStart, long diskStart, long length) { }

    record Member(Map<String, String> params, long imageSize, long length, List<Extent> extents) {
        InputStream open(Span wanted, DiscRange source) {
            return openRange(wanted, fromDisc(source));
        }

        InputStream openRange(Span wanted, RangeSource source) {
            return new InputStream() {
                private long at = wanted.start();
                private int extentIndex;
                private long segmentRemaining;
                private RangeBody segment;
                private final byte[] one = new byte[1];

                private boolean closed;
                @Override public int read() throws IOException {
                    return read(one, 0, 1) < 0 ? -1 : Byte.toUnsignedInt(one[0]);
                }

                @Override public int read(byte[] target, int offset, int count) throws IOException {
                    Objects.checkFromIndexSize(offset, count, target.length);
                    if (closed) throw new IOException("UDF stream closed");
                    if (count == 0) return 0;
                    if (at > wanted.end()) return -1;
                    if (segment == null) {
                        Extent extent;
                        do { extent = extents.get(extentIndex++); }
                        while (at >= extent.memberStart + extent.length);
                        long skip = at - extent.memberStart;
                        long start = extent.diskStart + skip;
                        segmentRemaining = Math.min(extent.length - skip, wanted.end() - at + 1);
                        segment = source.open(new Span(start, start + segmentRemaining - 1));
                        if (segment.total() != imageSize) throw new IOException("UDF image length changed");
                    }
                    int read = segment.read(target, offset, (int) Math.min(count, segmentRemaining));
                    if (read <= 0) throw new EOFException("Incomplete UDF member range");
                    at += read;
                    segmentRemaining -= read;
                    if (segmentRemaining == 0) closeSegment();
                    return read;
                }

                private void closeSegment() throws IOException {
                    if (segment == null) return;
                    var previous = segment;
                    segment = null;
                    previous.close();
                }

                @Override public void close() throws IOException {
                    closed = true;
                    closeSegment();
                }
            };
        }
    }
}