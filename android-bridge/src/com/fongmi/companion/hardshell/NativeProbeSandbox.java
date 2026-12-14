package com.fongmi.companion.hardshell;

import com.sun.jna.*;
import com.sun.jna.platform.win32.Advapi32Util;
import com.sun.jna.platform.win32.Kernel32;
import com.sun.jna.platform.win32.WinBase.PROCESS_INFORMATION;
import com.sun.jna.platform.win32.WinNT.PSID;
import com.sun.jna.ptr.IntByReference;
import com.sun.jna.ptr.PointerByReference;
import com.sun.jna.win32.StdCallLibrary;
import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.lang.ref.Reference;
import java.nio.file.Path;
import java.nio.file.LinkOption;
import java.util.Comparator;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.TimeUnit;
import java.util.zip.ZipFile;
import static java.nio.charset.StandardCharsets.UTF_8;

/** Disposable Windows x64 AppContainer. No capabilities, inherited handles or account environment. */
final class NativeProbeSandbox {
    private interface Profiles extends StdCallLibrary {
        int CreateAppContainerProfile(WString name, WString title, WString description, Pointer capabilities,
                                      int count, PointerByReference sid);
        int DeleteAppContainerProfile(WString name);
    }
    private interface Processes extends StdCallLibrary {
        boolean InitializeProcThreadAttributeList(Pointer list, int count, int flags, Pointer size);
        boolean UpdateProcThreadAttribute(Pointer list, int flags, long key, Pointer data, long size, Pointer prev, Pointer result);
        void DeleteProcThreadAttributeList(Pointer list);
        boolean CreateProcessW(WString exe, char[] command, Pointer processSecurity, Pointer threadSecurity,
                boolean inherit, int flags, Pointer environment, WString cwd, Pointer startup, PROCESS_INFORMATION info);
    }
    private interface Tokens extends StdCallLibrary {
        Pointer FreeSid(Pointer sid);
        boolean GetTokenInformation(Pointer token, int type, IntByReference result, int size, IntByReference used);
    }

    static void requireContainer() throws IOException {
        // Current process token pseudo-handle and TokenIsAppContainer.
        var flag = new IntByReference();
        if (!Native.load("Advapi32", Tokens.class).GetTokenInformation(Pointer.createConstant(-4L), 29, flag, 4,
                new IntByReference()) || flag.getValue() != 1) throw new IOException("原生检测需要 Windows 应用容器");
    }

    static int probe(File jar, String id, String so, NativeContract contract) throws IOException {
        if (!Platform.isWindows() || Native.POINTER_SIZE != 8) throw new IOException("动态检测需要 Windows x64");
        Path root = Files.createTempDirectory("native-probe-");
        Path app = Files.createDirectory(root.resolve("app"));
        Path work = Files.createDirectory(root.resolve("work"));
        WString name = new WString("Xiugou.Probe." + UUID.randomUUID());
        var profiles = Native.load("userenv", Profiles.class);
        PointerByReference sid = new PointerByReference();
        try {
            stage(app, jar);
            if (profiles.CreateAppContainerProfile(name, name, name, null, 0, sid) != 0) {
                throw new IOException("创建原生检测容器失败");
            }
            String principal = "*" + Advapi32Util.convertSidToStringSid(new PSID(sid.getValue()));
            grant(app, principal + ":(OI)(CI)(RX)");
            grant(work, principal + ":(OI)(CI)(M)");
            return run(app, work, id, so, contract, sid.getValue());
        } catch (InterruptedException interrupted) {
            Thread.currentThread().interrupt();
            throw new IOException("原生检测已取消");
        } finally {
            if (sid.getValue() != null) {
                Native.load("Advapi32", Tokens.class).FreeSid(sid.getValue());
                if (profiles.DeleteAppContainerProfile(name) != 0) System.err.println("[NativeProbe] 检测容器清理失败");
            }
            try (var files = Files.walk(root)) {
                for (Path file : files.sorted(Comparator.reverseOrder()).toList()) Files.deleteIfExists(file);
            } catch (IOException e) { System.err.println("[NativeProbe] 临时检测目录清理失败"); }
        }
    }

    private static void grant(Path path, String permission) throws IOException, InterruptedException {
        var process = new ProcessBuilder(Path.of(System.getenv("SystemRoot"), "System32", "icacls.exe").toString(),
                path.toString(), "/grant", permission).redirectOutput(ProcessBuilder.Redirect.DISCARD)
                .redirectError(ProcessBuilder.Redirect.DISCARD).start();
        try {
            if (!process.waitFor(10, TimeUnit.SECONDS) || process.exitValue() != 0) throw new IOException("检测目录授权失败");
        } finally { if (process.isAlive()) process.destroyForcibly(); }
    }

    private static void stage(Path app, File jar) throws IOException {
        Path java = Path.of(System.getProperty("java.home"));
        // A developer's JDK may contain source, tools and demos. Only stage the runtime.
        for (String part : List.of("bin", "lib", "conf")) {
            Path dir = java.resolve(part);
            try (var files = Files.walk(dir)) {
                for (Path path : files.toList()) {
                    if (Files.isSymbolicLink(path) || path.endsWith("src.zip")) continue;
                    Path out = app.resolve("jre").resolve(java.relativize(path));
                    if (Files.isDirectory(path)) Files.createDirectories(out);
                    else Files.copy(path, out);
                }
            }
        }
        Files.copy(jar.toPath(), app.resolve("candidate.jar"));
        Files.copy(NativeProvisioner.selfClasspath().toPath(), app.resolve("companion-service.jar"));
        Path libs = Files.createDirectory(app.resolve("lib-unidbg"));
        try (var files = Files.newDirectoryStream(NativeProvisioner.distDir().toPath().resolve("lib-unidbg"), "*.jar")) {
            for (Path path : files) Files.copy(path, libs.resolve(path.getFileName()));
        }
        // AppContainer cannot query the volume root for File.createTempFile. Stage packaged DLL resources read-only.
        Path win = Files.createDirectory(app.resolve("win32-x86-64"));
        extract(libs, "jna-5.14.0.jar", "com/sun/jna/win32-x86-64/jnidispatch.dll", win);
        extract(libs, "capstone-3.1.8.jar", "win32-x86-64/capstone.dll", win);
        extract(libs, "keystone-0.9.7.jar", "win32-x86-64/keystone.dll", win);
        byte[] unicorn = extract(libs, "unicorn-1.0.15.jar", "natives/windows_64/unicorn_java.dll", win);
        Path cache = app.resolve(".xiugou_tv_companion/native").resolve(FishNativeService.hash(unicorn,"SHA-256").substring(0,16));
        Files.createDirectories(cache);
        Files.move(win.resolve("unicorn_java.dll"), cache.resolve("unicorn_java.dll"));
    }

    private static byte[] extract(Path libs, String jar, String resource, Path dest) throws IOException {
        try (var zip = new ZipFile(libs.resolve(jar).toFile()); var in = zip.getInputStream(zip.getEntry(resource))) {
            byte[] bytes = in.readAllBytes();
            Files.write(dest.resolve(Path.of(resource).getFileName()), bytes);
            return bytes;
        }
    }

    private static int run(Path app, Path work, String id, String so, NativeContract contract, Pointer sid) throws IOException, InterruptedException {
        var kernel = Native.load("kernel32", Processes.class);
        var win = Kernel32.INSTANCE;
        Path java = app.resolve("jre/bin/java.exe");
        String cp = app + ";" + app.resolve("companion-service.jar") + ";" + app.resolve("lib-unidbg") + "\\*";
        String command = "\"" + java + "\" -Xverify:all -Xmx512m -Dfile.encoding=UTF-8 \"-Duser.home=" + app
                + "\" \"-Djava.io.tmpdir=" + work + "\" \"-Djna.boot.library.path=" + app.resolve("win32-x86-64")
                + "\" -cp \"" + cp + "\" com.fongmi.companion.hardshell.NativeProbe " + id + " " + so + " " + contract.name();
        String system = System.getenv("SystemRoot");
        String env = "APPDATA=" + work + "\0LOCALAPPDATA=" + work + "\0PATH=" + system + "\\System32\0SystemRoot=" + system
                + "\0TEMP=" + work + "\0TMP=" + work + "\0USERPROFILE=" + work + "\0WINDIR=" + system + "\0";
        Memory environment = new Memory((env.length() + 1L) * 2);
        environment.setWideString(0, env);
        Memory size = new Memory(8);
        kernel.InitializeProcThreadAttributeList(null, 1, 0, size);
        Memory list = new Memory(size.getLong(0));
        if (!kernel.InitializeProcThreadAttributeList(list, 1, 0, size)) throw new IOException("检测隔离初始化失败");
        try {
            Memory caps = new Memory(24); // SECURITY_CAPABILITIES, zero capabilities
            caps.clear(); caps.setPointer(0, sid);
            if (!kernel.UpdateProcThreadAttribute(list, 0, 0x20009, caps, caps.size(), null, null)) throw new IOException("检测隔离设置失败");
            Memory startup = new Memory(112); // Win64 STARTUPINFOEXW
            startup.clear(); startup.setInt(0, 112); startup.setPointer(104, list);
            var info = new PROCESS_INFORMATION();
            if (!kernel.CreateProcessW(new WString(java.toString()), Native.toCharArray(command), null, null,
                    false, 0x08080400, environment, new WString(work.toString()), startup, info)) {
                throw new IOException("启动隔离检测失败 " + win.GetLastError());
            }
            Reference.reachabilityFence(caps);
            win.CloseHandle(info.hThread);
            try {
                long until = System.nanoTime() + TimeUnit.SECONDS.toNanos(60);
                while (win.WaitForSingleObject(info.hProcess, 200) == 258) {
                    if (Thread.interrupted()) throw new InterruptedException();
                    if (System.nanoTime() >= until) throw new IOException("原生检测超时");
                }
                IntByReference status = new IntByReference();
                if (!win.GetExitCodeProcess(info.hProcess, status) || status.getValue() != 0) {
                    throw new IOException("隔离检测未通过，阶段 " + status.getValue());
                }
                try (var in = Files.newInputStream(work.resolve("version"), LinkOption.NOFOLLOW_LINKS)) {
                    String version = new String(in.readNBytes(12), UTF_8);
                    if (!version.matches("[1-9][0-9]{0,8}")) throw new IOException("原生版本响应无效");
                    return Integer.parseInt(version);
                }
            } finally {
                if (win.WaitForSingleObject(info.hProcess, 0) == 258) {
                    win.TerminateProcess(info.hProcess, 1);
                    win.WaitForSingleObject(info.hProcess, 3000);
                }
                win.CloseHandle(info.hProcess);
            }
        } finally { kernel.DeleteProcThreadAttributeList(list); }
    }
}
