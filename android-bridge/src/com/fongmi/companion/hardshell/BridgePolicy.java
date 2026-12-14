package com.fongmi.companion.hardshell;

import java.io.*;
import java.net.URI;
import java.nio.file.*;
import java.security.*;
import java.security.spec.X509EncodedKeySpec;
import java.util.*;
import java.util.jar.JarFile;
import javax.net.ssl.HttpsURLConnection;
import static java.nio.charset.StandardCharsets.UTF_8;

/** A rule authorizes bytes or a signing key, never a site, download host or class name. */
record BridgePolicy(long revision, Set<String> pairs, Set<String> signers, Set<String> denied) {
    private static final int MAX = 65536;
    private static final BridgePolicy EMPTY = new BridgePolicy(0, Set.of(), Set.of(), Set.of());
    private static final String SHA = "[0-9a-f]{64}";
    // AOSP publishes this test key's private half. Its signature cannot establish authorship.
    private static final String PUBLIC_TEST_KEY = "ef57b690165cb561b5026922c00d2d6574e8b184fa7d161e076f06e06e6d35db";
    private static long nextRefresh;

    boolean permits(File jar, NativeContract contract, String id, String library) throws IOException {
        if (denied.contains(id) || denied.contains(library)) return false;
        if (pairs.contains(contract.name() + " " + id + " " + library)) return true;
        if (signers.isEmpty()) return false;
        // JAR verification only completes after reading every entry. No unsigned additions or mixed signers.
        try (JarFile signed = new JarFile(jar, true)) {
            var entries = signed.entries();
            Set<String> common = new HashSet<>(signers);
            boolean verifiedContent = false;
            while (entries.hasMoreElements()) {
                var entry = entries.nextElement();
                if (entry.isDirectory() || entry.getName().matches("(?i)META-INF/(MANIFEST\\.MF|[^/]+\\.(SF|RSA|DSA|EC))")) continue;
                try (var in = signed.getInputStream(entry)) { in.transferTo(OutputStream.nullOutputStream()); }
                var authors = entry.getCodeSigners();
                verifiedContent = true;
                if (authors == null) return false;
                Set<String> present = new HashSet<>();
                for (var author : authors) {
                    PublicKey key = author.getSignerCertPath().getCertificates().get(0).getPublicKey();
                    String digest = FishNativeService.hash(key.getEncoded(), "SHA-256");
                    if (!denied.contains(digest)) present.add(contract.name() + " " + digest);
                }
                common.retainAll(present);
                if (common.isEmpty()) return false;
            }
            return verifiedContent && !common.isEmpty();
        } catch (SecurityException invalid) { return false; }
    }

    static BridgePolicy verify(PublicKey key, byte[] bytes) throws IOException {
        try {
            if (bytes.length > MAX) throw new IOException("兼容规则过大");
            int split = 0;
            while (split < bytes.length && bytes[split] != '\n') split++;
            if (split != 88 || split >= bytes.length) throw new IOException("兼容规则签名缺失");
            Signature signature = Signature.getInstance("Ed25519");
            signature.initVerify(key);
            signature.update(bytes, split + 1, bytes.length - split - 1);
            if (!signature.verify(Base64.getDecoder().decode(Arrays.copyOf(bytes, split)))) throw new IOException("兼容规则签名无效");
            String[] lines = new String(bytes, split + 1, bytes.length - split - 1, UTF_8).split("\n");
            if (lines.length < 1 || !lines[0].matches("bridge-v1 [1-9][0-9]{0,14}")) throw new IOException("兼容规则版本无效");
            Set<String> pairs = new HashSet<>(), signers = new HashSet<>(), denied = new HashSet<>();
            for (int i = 1; i < lines.length; i++) {
                String line = lines[i];
                if (line.matches("allow [A-Z0-9_]+ " + SHA + " " + SHA)) pairs.add(line.substring(6));
                else if (line.matches("signer [A-Z0-9_]+ " + SHA)) {
                    if (!line.endsWith(" " + PUBLIC_TEST_KEY)) signers.add(line.substring(7));
                }
                else if (line.matches("deny " + SHA)) denied.add(line.substring(5));
                else throw new IOException("兼容规则内容无效");
            }
            return new BridgePolicy(Long.parseLong(lines[0].substring(10)), Set.copyOf(pairs), Set.copyOf(signers), Set.copyOf(denied));
        } catch (GeneralSecurityException | IllegalArgumentException e) { throw new IOException("兼容规则验证失败", e); }
    }

    static synchronized BridgePolicy load(Path dist, Path cache, boolean online) throws IOException {
        Path trust = dist.resolve("compatibility.pub");
        if (!Files.exists(trust)) return EMPTY;
        PublicKey key;
        try {
            key = KeyFactory.getInstance("Ed25519").generatePublic(new X509EncodedKeySpec(read(trust, 256)));
        } catch (GeneralSecurityException e) { throw new IOException("兼容规则公钥无效", e); }
        Path accepted = cache.resolve(FishNativeService.hash(key.getEncoded(), "SHA-256") + ".rules");
        BridgePolicy current = Files.exists(accepted) ? verify(key, read(accepted, MAX)) : EMPTY;
        for (String name : List.of("compatibility.rules", "compatibility.rules.url")) {
            Path source = dist.resolve(name);
            if (!Files.isRegularFile(source, LinkOption.NOFOLLOW_LINKS)) continue;
            byte[] data;
            BridgePolicy candidate;
            try {
                if (name.endsWith(".url")) {
                    if (!online || System.currentTimeMillis() < nextRefresh) continue;
                    nextRefresh = System.currentTimeMillis() + 300_000;
                    data = download(URI.create(new String(read(source, 2048), UTF_8).trim()));
                } else data = read(source, MAX);
                candidate = verify(key, data);
            } catch (IOException | IllegalArgumentException invalid) {
                System.err.println("[BridgePolicy] 规则不可用，保留上次通过验证的版本");
                continue;
            }
            if (candidate.revision > current.revision) {
                publish(accepted, data);
                current = candidate;
            }
        }
        return current;
    }

    private static byte[] download(URI uri) throws IOException {
        if (!"https".equals(uri.getScheme()) || uri.getHost() == null || uri.getRawUserInfo() != null
                || uri.getRawFragment() != null) throw new IOException("兼容规则需要 HTTPS");
        var connection = (HttpsURLConnection) uri.toURL().openConnection();
        try {
            connection.setInstanceFollowRedirects(false);
            connection.setConnectTimeout(5000);
            connection.setReadTimeout(5000);
            connection.setUseCaches(false);
            if (connection.getResponseCode() != 200) throw new IOException("规则下载失败");
            try (var input = connection.getInputStream()) { return input.readNBytes(MAX + 1); }
        } finally { connection.disconnect(); }
    }

    static byte[] read(Path path, int limit) throws IOException {
        try (var in = Files.newInputStream(path, LinkOption.NOFOLLOW_LINKS)) {
            byte[] data = in.readNBytes(limit + 1);
            if (data.length > limit) throw new IOException("记录过大");
            return data;
        }
    }

    static void publish(Path target, byte[] bytes) throws IOException {
        Files.createDirectories(target.getParent());
        Path temp = Files.createTempFile(target.getParent(), "bridge-", ".part");
        try {
            Files.write(temp, bytes);
            Files.move(temp, target, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
        } finally { Files.deleteIfExists(temp); }
    }
}
