package com.fongmi.companion;

import okhttp3.Response;

import java.io.EOFException;
import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InterruptedIOException;
import java.net.SocketTimeoutException;
import java.util.concurrent.Callable;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.atomic.AtomicReference;
import java.util.regex.Pattern;

/** Host bridge for the verified Pan downloader. Validation precedes payload-specific transforms. */
public final class QuarkPanTransfer {
    private static final ThreadLocal<Request> ROUTE = new ThreadLocal<>();
    private static final String BINARY = "application/octet-stream";
    private static final Pattern RANGE = Pattern.compile("bytes ([0-9]+)-([0-9]+)/([0-9]+)", Pattern.CASE_INSENSITIVE);
    private static final int MAX_REJECTIONS = 2;

    private final ExecutorService workers;
    private final Request request;
    private final ConcurrentHashMap<Long, Integer> rejected = new ConcurrentHashMap<>();
    private final AtomicReference<TransferFailure> failure = new AtomicReference<>();
    private long total;
    private final int prefix;
    private boolean raw;
    private GuardProxyServer.Span wanted;

    private QuarkPanTransfer(ExecutorService workers, Request request, int prefix) {
        this.workers = workers;
        this.request = request;
        this.prefix = prefix;
    }

    static Object[] invoke(boolean head, String range, Callable<Object[]> proxy) throws Exception {
        Request prior = ROUTE.get();
        ROUTE.set(new Request(head, range));
        try { return proxy.call(); }
        finally {
            if (prior == null) ROUTE.remove();
            else ROUTE.set(prior);
        }
    }

    public static QuarkPanTransfer create(ExecutorService workers, boolean png, boolean jpeg) {
        Request request = ROUTE.get();
        return request != null ? new QuarkPanTransfer(workers, request, png ? 8 : jpeg ? 3 : 0) : null;
    }

    public static boolean running(boolean running, QuarkPanTransfer transfer) {
        return running && (transfer == null || !transfer.workers.isShutdown());
    }

    public static Response probe(Response response, QuarkPanTransfer transfer, long from, long to) throws IOException {
        if (transfer == null || !response.isSuccessful()) return response;
        try {
            var span = span(response, "probe", from, to);
            if (span.start != from || (to >= 0 && span.end > to)) {
                throw problem("probe", "interval", response.code(), from, to, span.describe());
            }
            transfer.total = span.total;
            return response;
        } catch (IOException rejected) {
            closeBody(response);
            transfer.workers.shutdownNow();
            throw rejected;
        }
    }

    public static Object[] select(QuarkPanTransfer transfer, long start, long end) {
        if (transfer == null) return null;
        // Only an untouched full representation can use the player's byte coordinates.
        if (transfer.prefix != 0 || start != 0 || end != transfer.total - 1 || transfer.total <= 0) return null;
        transfer.raw = true;
        transfer.wanted = GuardProxyServer.parseRange(transfer.request.range, transfer.total);
        if (transfer.request.head || transfer.wanted == GuardProxyServer.Span.UNSATISFIABLE) {
            transfer.workers.shutdown();
            return new Object[]{200, BINARY, new Body(InputStream.nullInputStream(), transfer)};
        }
        return null;
    }

    public static long bound(long original, QuarkPanTransfer transfer, boolean end) {
        if (transfer == null || transfer.wanted == null) return original;
        return end ? transfer.wanted.end() : transfer.wanted.start();
    }

    public static boolean strip(boolean legacy, QuarkPanTransfer transfer, boolean png) {
        return transfer == null ? legacy : transfer.prefix == (png ? 8 : 3);
    }

    public static Response check(Response response, QuarkPanTransfer transfer, long from, long to) throws IOException {
        if (transfer == null) return response;
        try {
            var span = span(response, "segment-headers", from, to);
            if (span.start != from || span.end != to || span.total != transfer.total) {
                throw problem("segment-headers", "interval", response.code(), from, to,
                        " expected-total=" + transfer.total + span.describe());
            }
            long declared = response.body().contentLength();
            if (declared >= 0 && declared != span.end - span.start + 1) {
                throw problem("segment-headers", "length", response.code(), from, to, " declared=" + declared);
            }
            return response;
        } catch (IOException invalid) {
            closeBody(response);
            throw invalid;
        }
    }

    public static byte[] read(Response response, QuarkPanTransfer transfer, long from, long to) throws IOException {
        if (transfer == null) return response.body().bytes();
        try (response) {
            int length = Math.toIntExact(to - from + 1);
            InputStream in = response.body().byteStream();
            byte[] bytes = in.readNBytes(length);
            if (bytes.length != length) {
                throw problem("segment-body", "short", response.code(), from, to, " received=" + bytes.length);
            }
            if (in.read() != -1) {
                throw problem("segment-body", "overlong", response.code(), from, to, "");
            }
            transfer.rejected.remove(from);
            return bytes;
        } catch (TransferFailure problem) {
            throw problem;
        } catch (IOException io) {
            throw problem("segment-body", ioReason(io), response.code(), from, to, "");
        }
    }

    public static void workerFailed(Throwable error, QuarkPanTransfer transfer, long from, long to) {
        if (transfer == null) {
            error.printStackTrace();
            return;
        }
        // Closing the player's response interrupts these same workers. It is not a rejected segment.
        if (transfer.workers.isShutdown()) return;
        TransferFailure rejected = error instanceof TransferFailure invalid ? invalid
                : problem("segment-fetch", ioReason(error), 0, from, to, "");
        if (transfer.rejected.merge(from, 1, Integer::sum) >= MAX_REJECTIONS) {
            transfer.failure.compareAndSet(null, rejected);
            transfer.workers.shutdownNow();
        }
    }

    static String diagnostic(Throwable error) {
        for (int depth = 0; error != null && depth < 8; depth++, error = error.getCause()) {
            if (error instanceof TransferFailure problem) return " " + problem.getMessage();
        }
        return "";
    }

    private static String ioReason(Throwable error) {
        if (error instanceof SocketTimeoutException) return "timeout";
        if (error instanceof InterruptedIOException) return "interrupted";
        if (error instanceof EOFException) return "eof";
        return error instanceof IOException ? "io" : "worker-error";
    }

    public static InputStream wrap(InputStream pipe, QuarkPanTransfer transfer) {
        if (transfer == null) return pipe;
        return new Body(pipe, transfer);
    }

    static final class Body extends FilterInputStream {
        private final QuarkPanTransfer transfer;

        private Body(InputStream pipe, QuarkPanTransfer transfer) {
            super(pipe);
            this.transfer = transfer;
        }

        boolean hasVerifiedRange() { return transfer.raw; }
        long total() { return transfer.total; }
        GuardProxyServer.Span span() {
            return transfer.wanted == null ? new GuardProxyServer.Span(0, total() - 1) : transfer.wanted;
        }

        @Override public int read() throws IOException {
            transfer.checkFailure();
            int result;
            try { result = in.read(); }
            catch (IOException io) { throw pipeFailure(io); }
            transfer.checkFailure();
            return result;
        }

        @Override public int read(byte[] bytes, int offset, int length) throws IOException {
            transfer.checkFailure();
            int result;
            try { result = in.read(bytes, offset, length); }
            catch (IOException io) { throw pipeFailure(io); }
            transfer.checkFailure();
            return result;
        }

        private IOException pipeFailure(IOException io) throws IOException {
            transfer.checkFailure();
            return new TransferFailure("quark-stage=pipe-read reason=" + ioReason(io));
        }

        @Override public void close() throws IOException {
            transfer.workers.shutdownNow();
            in.close();
        }
    }

    private void checkFailure() throws IOException {
        IOException error = failure.get();
        if (error != null) throw error;
    }

    private static Span span(Response response, String stage, long from, long to) throws TransferFailure {
        int code = response.code();
        if (code != 206) throw problem(stage, "status", code, from, to, "");
        if (response.body() == null) throw problem(stage, "missing-body", code, from, to, "");
        var encoding = response.headers("Content-Encoding");
        if (!encoding.isEmpty() && !(encoding.size() == 1 && "identity".equalsIgnoreCase(encoding.get(0)))) {
            throw problem(stage, "encoding", code, from, to, "");
        }
        var values = response.headers("Content-Range");
        if (values.size() == 1) {
            var match = RANGE.matcher(values.get(0));
            if (match.matches()) {
                try {
                    var span = new Span(Long.parseLong(match.group(1)), Long.parseLong(match.group(2)), Long.parseLong(match.group(3)));
                    if (span.start <= span.end && span.end < span.total) return span;
                } catch (NumberFormatException ignored) { }
            }
        }
        throw problem(stage, "content-range", code, from, to, "");
    }

    private static void closeBody(Response response) {
        if (response.body() != null) response.close();
    }

    private static TransferFailure problem(String stage, String reason, int code, long from, long to, String detail) {
        return new TransferFailure("quark-stage=" + stage + " reason=" + reason
                + (code == 0 ? "" : " upstream=" + code) + " expected=" + from + "-" + (to < 0 ? "" : to) + detail);
    }

    private static final class TransferFailure extends IOException {
        TransferFailure(String message) { super(message); }
    }

    private record Request(boolean head, String range) { }

    private record Span(long start, long end, long total) {
        String describe() { return " received=" + start + "-" + end + "/" + total; }
    }
}
