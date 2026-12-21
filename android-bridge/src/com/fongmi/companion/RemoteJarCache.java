package com.fongmi.companion;

import java.io.EOFException;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.ZonedDateTime;
import java.time.format.DateTimeFormatter;
import java.time.Instant;
import java.time.format.DateTimeParseException;
import java.util.HexFormat;
import java.util.Locale;
import java.util.Properties;
import java.util.zip.CRC32;
import java.util.zip.ZipException;
import java.util.zip.ZipFile;

/** HTTP validation and on-disk identity for the downloaded (not converted) archive. */
final class RemoteJarCache {
    private static final String TAG = "[DexSpiderLoader] ";
    private static final String SUBSCRIPTION_USER_AGENT = "okhttp/5.5.0";

    record Source(URI uri, String key) {}
    record Archive(File file, long size, String sha256, String md5) {}

    @FunctionalInterface
    interface WorkDir {
        File create(String label) throws IOException;
    }

    private record Cached(Archive archive, String expected, String endpoint, String etag, String modified) {
        boolean setCondition(HttpURLConnection connection, URI uri, String digest) {
            if (!expected.equals(digest) || !endpoint.equals(urlKey(uri))) return false;
            if (!etag.isEmpty()) connection.setRequestProperty("If-None-Match", etag);
            else if (!modified.isEmpty()) connection.setRequestProperty("If-Modified-Since", modified);
            else return false;
            return true;
        }

        boolean confirms(HttpURLConnection connection) {
            long size = connection.getContentLengthLong();
            if (size >= 0 && size != archive.size()) return false;
            String validator = connection.getHeaderField(etag.isEmpty() ? "Last-Modified" : "ETag");
            return validator == null || validator.equals(etag.isEmpty() ? modified : etag);
        }
    }

    private RemoteJarCache() {}

    static boolean isHttp(String url) {
        return url.regionMatches(true, 0, "http://", 0, 7) || url.regionMatches(true, 0, "https://", 0, 8);
    }

    static Source source(String url) {
        URI uri = canonical(URI.create(url));
        return new Source(uri, urlKey(uri));
    }

    private static URI canonical(URI uri) {
        if (!isHttp(uri.toString()) || uri.getRawAuthority() == null) throw new IllegalArgumentException("Not an HTTP URL");
        String scheme = uri.getScheme().toLowerCase(Locale.ROOT);
        String authority = uri.getRawAuthority();
        if (uri.getHost() != null) {
            int port = uri.getPort();
            boolean defaultPort = port < 0 || port == (scheme.equals("http") ? 80 : 443);
            authority = (uri.getRawUserInfo() == null ? "" : uri.getRawUserInfo() + "@")
                    + uri.getHost().toLowerCase(Locale.ROOT) + (defaultPort ? "" : ":" + port);
        }
        // Invariant: preserve the raw path and query, including signed parameter order and escapes.
        return URI.create(scheme + "://" + authority + (uri.getRawPath().isEmpty() ? "/" : uri.getRawPath())
                + (uri.getRawQuery() == null ? "" : "?" + uri.getRawQuery()));
    }

    static File indexFile(File cacheDir, Source source) {
        return new File(cacheDir, "remote-" + source.key() + ".properties");
    }

    static File lastGoodFile(File cacheDir, Source source) {
        return new File(cacheDir, "good-" + source.key() + ".properties");
    }

    /** 记录该远端源最近一次通过转换并成功打开的缓存 JAR，供后续上游推坏包时自动回退。 */
    static void markGood(File cacheDir, Source source, File jarFile, WorkDir workDirs) {
        if (cacheDir == null || source == null || jarFile == null || !jarFile.isFile()) return;
        try {
            File parent = jarFile.getAbsoluteFile().getParentFile();
            if (parent == null || !parent.equals(cacheDir.getAbsoluteFile())) return;
            Archive archive = fingerprint(jarFile);
            File target = lastGoodFile(cacheDir, source);
            File existing = lastKnownGood(cacheDir, source, null);
            if (existing != null && existing.getAbsoluteFile().equals(jarFile.getAbsoluteFile())) return;
            Path work = workDirs.create(target.getName()).toPath();
            Path state = work.resolve("good.properties");
            try {
                Properties values = new Properties();
                values.setProperty("source", source.key());
                values.setProperty("archive", archive.file().getName());
                values.setProperty("size", Long.toString(archive.size()));
                values.setProperty("sha256", archive.sha256());
                values.setProperty("md5", archive.md5());
                values.setProperty("recordedAt", Long.toString(System.currentTimeMillis()));
                try (var out = Files.newOutputStream(state)) {
                    values.store(out, null);
                }
                Files.move(state, target.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            } finally {
                state.toFile().delete();
                work.toFile().delete();
            }
        } catch (IOException ignored) {
        }
    }

    /** 读取该远端源最近一次可用缓存 JAR（核验大小、SHA-256 及 ZIP 完整性，且排除当前已失败的文件）。 */
    static File lastKnownGood(File cacheDir, Source source, File excludeFile) {
        if (cacheDir == null || source == null) return null;
        File record = lastGoodFile(cacheDir, source);
        if (!record.isFile()) return null;
        try (InputStream in = Files.newInputStream(record.toPath())) {
            Properties values = new Properties();
            values.load(in);
            if (!source.key().equals(values.getProperty("source"))) return null;
            String name = values.getProperty("archive", "");
            String sha = values.getProperty("sha256", "");
            long size = Long.parseLong(values.getProperty("size", ""));
            if (name.isEmpty() || name.contains("/") || name.contains("\\") || !sha.matches("[0-9a-f]{64}")) {
                return null;
            }
            File file = new File(cacheDir, name);
            if (!file.isFile() || file.length() != size) return null;
            if (excludeFile != null && file.getAbsoluteFile().equals(excludeFile.getAbsoluteFile())) return null;
            Archive verified = fingerprint(file);
            if (verified.size() != size || !sha.equals(verified.sha256())) return null;
            validateZip(file);
            return file;
        } catch (IOException | IllegalArgumentException e) {
            return null;
        }
    }

    static File indexedOriginal(Source source, File index, String expected) {
        Cached cached = readIndex(index, source);
        return cached != null && expected.equals(cached.archive().md5()) ? cached.archive().file() : null;
    }
    /** The caller serializes downloads and index updates for a source in this JVM. */
    static Archive fetch(Source source, File index, String expected, File legacy, File rawLegacy, WorkDir workDirs)
            throws IOException {
        Cached cached = readIndex(index, source);
        Archive archive = cached != null ? cached.archive() : null;
        if (archive == null && !index.exists()) {
            archive = readLegacy(legacy);
            if (archive == null && !legacy.equals(rawLegacy)) archive = readLegacy(rawLegacy);
        }
        if (archive != null && !expected.isEmpty() && expected.equals(archive.md5())) {
            System.out.println(TAG + "JAR local digest hit: " + archive.file().getName());
            return archive;
        }
        try {
            return request(source, index, expected, cached, archive, workDirs);
        } catch (IOException e) {
            if (!expected.isEmpty() || archive == null || Thread.currentThread().isInterrupted()) throw e;
            System.err.println(TAG + "JAR revalidation failed, using verified unpinned cache: "
                    + archive.file().getName() + " (" + e.getClass().getSimpleName() + ")");
            return archive;
        }
    }

    private static Archive request(Source source, File index, String expected, Cached cached, Archive archive,
                                   WorkDir workDirs) throws IOException {
        URI uri = source.uri();
        boolean subscriptionClient = false;
        for (int redirects = 0; redirects <= 10;) {
            HttpURLConnection connection = (HttpURLConnection) uri.toURL().openConnection();
            try {
                connection.setConnectTimeout(15000);
                connection.setReadTimeout(60000);
                connection.setInstanceFollowRedirects(false);
                connection.setUseCaches(false);
                connection.setRequestProperty("Cache-Control", "no-cache");
                connection.setRequestProperty("Accept-Encoding", "identity");
                if (subscriptionClient) connection.setRequestProperty("User-Agent", SUBSCRIPTION_USER_AGENT);
                boolean conditional = !subscriptionClient && cached != null && cached.setCondition(connection, uri, expected);
                int status = connection.getResponseCode();
                if (status == 304 && conditional) {
                    if (cached.confirms(connection)) {
                        System.out.println(TAG + "JAR cache revalidated (HTTP 304): " + archive.file().getName());
                        return archive;
                    }
                    cached = null;
                    continue;
                }
                if (status == 200) {
                    try {
                        return receive(source, index, expected, uri, connection, archive, workDirs, subscriptionClient);
                    } catch (ZipException invalid) {
                        String type = connection.getContentType();
                        if (subscriptionClient || !expected.matches("[0-9a-f]{32}") || type == null
                                || !type.split(";", 2)[0].trim().equalsIgnoreCase("text/html")) throw invalid;
                        // Some publishers serve a landing page to other clients. Re-negotiate at the entry URL.
                        subscriptionClient = true;
                        uri = source.uri();
                        redirects = 0;
                        continue;
                    }
                }
                if (status != 301 && status != 302 && status != 303 && status != 307 && status != 308) {
                    throw new IOException("JAR HTTP " + status);
                }
                String location = connection.getHeaderField("Location");
                if (location == null) throw new IOException("JAR redirect has no Location");
                URI next;
                try {
                    next = canonical(uri.resolve(location));
                } catch (IllegalArgumentException e) {
                    throw new IOException("Invalid JAR redirect", e);
                }
                if (uri.getScheme().equals("https") && !next.getScheme().equals("https")) {
                    throw new IOException("JAR redirect would downgrade HTTPS");
                }
                uri = next;
                redirects++;
            } finally {
                connection.disconnect();
            }
        }
        throw new IOException("Too many JAR redirects");
    }

    private static Archive receive(Source source, File index, String expected, URI endpoint,
                                   HttpURLConnection connection, Archive previous, WorkDir workDirs,
                                   boolean requireDigestMatch) throws IOException {
        Path work = workDirs.create(index.getName()).toPath();
        Path part = work.resolve("download.jar");
        Path state = work.resolve("index.properties");
        try {
            long length = connection.getContentLengthLong();
            long copied;
            try (InputStream in = connection.getInputStream()) {
                copied = Files.copy(in, part);
            }
            if (length >= 0 && copied != length) throw new EOFException("Incomplete JAR: " + copied + "/" + length);
            validateZip(part.toFile());
            Archive fresh = fingerprint(part.toFile());
            if (requireDigestMatch && !expected.equals(fresh.md5())) throw new IOException("Subscription JAR digest mismatch");
            Archive saved = previous;
            if (saved == null || !saved.sha256().equals(fresh.sha256())) {
                File file = new File(index.getParentFile(), archiveName(source, fresh.sha256()));
                saved = new Archive(file, fresh.size(), fresh.sha256(), fresh.md5());
                if (!fresh.sha256().equals(file.isFile() ? fingerprint(file).sha256() : "")) {
                    Files.move(part, file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
                }
            }
            // Invariant: publish only a complete archive; the index can never name a partial download.
            try {
                Properties values = new Properties();
                values.setProperty("source", source.key());
                values.setProperty("archive", saved.file().getName());
                values.setProperty("size", Long.toString(saved.size()));
                values.setProperty("sha256", saved.sha256());
                values.setProperty("expectedMd5", expected);
                values.setProperty("endpoint", urlKey(endpoint));
                values.setProperty("etag", strongEtag(connection.getHeaderField("ETag")));
                values.setProperty("modified", httpDate(connection.getHeaderField("Last-Modified")));
                try (var out = Files.newOutputStream(state)) {
                    values.store(out, null);
                }
                Files.move(state, index.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            } catch (IOException e) {
                System.err.println(TAG + "JAR cache index not saved: " + index.getName() + " (" + e.getClass().getSimpleName() + ")");
            }
            System.out.println(TAG + "JAR body received (HTTP 200): " + copied + " bytes -> " + saved.file().getName());
            return saved;
        } finally {
            // The loader also sweeps stale work directories after interruption or unsuccessful cleanup.
            part.toFile().delete();
            state.toFile().delete();
            work.toFile().delete();
        }
    }

    private static Cached readIndex(File index, Source source) {
        if (!index.isFile()) return null;
        try (InputStream in = Files.newInputStream(index.toPath())) {
            Properties values = new Properties();
            values.load(in);
            if (!source.key().equals(values.getProperty("source"))) return null;
            String hash = values.getProperty("sha256", "");
            String name = values.getProperty("archive", "");
            if (!hash.matches("[0-9a-f]{64}") || !(name.equals(archiveName(source, hash)) || name.matches("[0-9a-f]{32}\\.jar"))) {
                return null;
            }
            File file = new File(index.getParentFile(), name);
            long size = Long.parseLong(values.getProperty("size", ""));
            if (!file.isFile() || file.length() != size) return null;
            Archive archive = fingerprint(file);
            if (archive.size() != size || !hash.equals(archive.sha256())) return null;
            return new Cached(archive, values.getProperty("expectedMd5", ""), values.getProperty("endpoint", ""),
                    strongEtag(values.getProperty("etag")), httpDate(values.getProperty("modified")));
        } catch (IOException | IllegalArgumentException e) {
            return null;
        }
    }

    private static Archive readLegacy(File file) {
        if (!file.isFile()) return null;
        try {
            validateZip(file);
            return fingerprint(file);
        } catch (IOException e) {
            return null;
        }
    }

    private static void validateZip(File file) throws IOException {
        try (ZipFile zip = new ZipFile(file)) {
            if (zip.size() == 0) throw new IOException("Empty JAR/ZIP");
            byte[] buffer = new byte[8192];
            var entries = zip.entries();
            while (entries.hasMoreElements()) {
                var entry = entries.nextElement();
                if (entry.isDirectory()) continue;
                CRC32 crc = new CRC32();
                long length = 0;
                try (InputStream in = zip.getInputStream(entry)) {
                    for (int n; (n = in.read(buffer)) != -1;) {
                        crc.update(buffer, 0, n);
                        length += n;
                    }
                }
                if (entry.getSize() != length || entry.getCrc() != crc.getValue()) throw new IOException("Damaged JAR/ZIP entry");
            }
        }
    }

    private static Archive fingerprint(File file) throws IOException {
        MessageDigest sha = digest("SHA-256");
        MessageDigest md5 = digest("MD5");
        long size = 0;
        try (InputStream in = Files.newInputStream(file.toPath())) {
            byte[] buffer = new byte[8192];
            for (int n; (n = in.read(buffer)) != -1;) {
                sha.update(buffer, 0, n);
                md5.update(buffer, 0, n);
                size += n;
            }
        }
        return new Archive(file, size, HexFormat.of().formatHex(sha.digest()), HexFormat.of().formatHex(md5.digest()));
    }

    private static String strongEtag(String value) {
        return value != null && value.matches("\"[\\x21\\x23-\\x7E\\x80-\\xFF]*\"") ? value : "";
    }

    private static String httpDate(String value) {
        if (value != null) {
            try {
                var timestamp = ZonedDateTime.parse(value, DateTimeFormatter.RFC_1123_DATE_TIME);
                if (!timestamp.toInstant().isAfter(Instant.now())) return value;
            } catch (DateTimeParseException ignored) {
            }
        }
        return "";
    }

    private static String archiveName(Source source, String hash) {
        return "remote-" + source.key() + "-" + hash + ".jar";
    }

    private static String urlKey(URI uri) {
        return HexFormat.of().formatHex(digest("SHA-256").digest(uri.toString().getBytes(StandardCharsets.UTF_8)));
    }

    private static MessageDigest digest(String algorithm) {
        try {
            return MessageDigest.getInstance(algorithm);
        } catch (NoSuchAlgorithmException e) {
            throw new AssertionError(e);
        }
    }
}
