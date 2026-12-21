/*
 * 모드 서버 시작기 (호스팅 패널용 server.jar)
 *
 * 호스팅 패널에 이 파일 하나(server.jar)만 올리고 켜면:
 *   1. GitHub 저장소의 pack.json 을 읽고, 새 팩이 있으면 pack.mrpack 을 받습니다 (해시 확인).
 *   2. 팩에 적힌 서버용 모드만 mods 폴더에 받습니다. 바뀌지 않은 모드는 다시 받지 않고,
 *      예전 팩에만 있던 모드는 지웁니다 (직접 넣은 모드는 건드리지 않음).
 *   3. 팩의 설정 파일(overrides, server-overrides)을 넣습니다. server.properties, 화이트리스트 등은 건드리지 않습니다.
 *   4. Fabric 서버 실행 파일을 받아, 패널이 준 메모리 설정으로 진짜 서버를 켭니다.
 *      패널 콘솔에 친 명령(stop, whitelist add ...)은 그대로 서버에 전달됩니다.
 * 인터넷이 안 되면 받아 둔 것으로 켭니다. EULA 동의는 직접 eula.txt 에서 합니다.
 *
 * 설정(선택): server.jar 옆의 mcpack.properties
 *   source=https://github.com/아이디/저장소   (기본값은 아래 DEFAULT_SOURCE)
 *   memoryPercent=80                          (컨테이너 메모리 중 서버 힙에 쓸 비율, 50~95)
 *   extraJvmArgs=                             (추가 JVM 옵션, 공백으로 구분)
 *   r2.accountId= / r2.bucket= / r2.accessKeyId= / r2.secretAccessKey=
 *                                             (넣으면 Just Enough Backups 의 전체 백업(full-*.zip)을 Cloudflare R2 에도 올림)
 *   r2.prefix=server   r2.keep=7   r2.maxGB=9  (R2 안 폴더 이름, 남길 개수, 남길 총 용량)
 *
 * 서버용 파일만 준비(패널이 시작 파일을 못 바꿀 때):  java -jar server.jar --prepare-only
 *   mods·config 를 이 폴더에 채우고 끝납니다. 서버를 켜지도, Fabric 을 받지도 않습니다.
 *   이 폴더의 mods·config 를 압축해 호스팅 파일 탭에 올리면 됩니다.
 *
 * 빌드: javac --release 17 McPackServer.java && jar cfe server.jar McPackServer *.class
 */
import java.io.*;
import java.lang.management.ManagementFactory;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.security.MessageDigest;
import java.time.Duration;
import java.util.*;
import java.util.concurrent.*;
import java.util.zip.ZipEntry;
import java.util.zip.ZipFile;

public class McPackServer {
    static final String VERSION = "1.3";
    static final String DEFAULT_SOURCE = "https://raw.githubusercontent.com/junginmi2020-cpu/mc-pack/main";
    static final Set<String> ALLOWED_HOSTS = Set.of("cdn.modrinth.com", "github.com", "raw.githubusercontent.com",
            "gitlab.com", "meta.fabricmc.net", "maven.fabricmc.net", "api.github.com");
    // 팩이 바뀌어도 덮어쓰지 않는 서버 파일 (친구 목록, 권한, 서버 설정)
    static final Set<String> KEEP = Set.of("server.properties", "eula.txt", "whitelist.json", "ops.json",
            "banned-players.json", "banned-ips.json", "usercache.json", "options.txt");
    static final String UA = "mc-modpack-server/" + VERSION + " (private server pack starter)";

    static Path base, state;
    static HttpClient http;
    static boolean allowLocalTest = Boolean.getBoolean("mcpack.allowLocalTest");

    public static void main(String[] args) throws Exception {
        base = Paths.get("").toAbsolutePath();
        state = base.resolve(".mcpack");
        say("모드 서버 시작기 " + VERSION);
        boolean prepareOnly = false;
        List<String> passArgs = new ArrayList<>();
        for (String a : args) { if (a.equalsIgnoreCase("--prepare-only")) prepareOnly = true; else passArgs.add(a); }

        int javaVer = Runtime.version().feature();
        if (javaVer < 25 && !allowLocalTest && !prepareOnly) {
            say("자바 " + javaVer + " 로 켜졌어요. 마인크래프트 26.4 서버는 자바 25 이상이 필요해요.");
            say("패널의 '서버시작(Startup)' 탭에서 Docker 이미지(자바 버전)를 25 로 바꾸고 다시 켜 주세요.");
            System.exit(1);
        }
        Files.createDirectories(state);
        Properties cfg = new Properties();
        Path cfgFile = base.resolve("mcpack.properties");
        if (Files.exists(cfgFile)) try (Reader r = Files.newBufferedReader(cfgFile, StandardCharsets.UTF_8)) { cfg.load(r); }
        String src = toRawBase(cfg.getProperty("source", DEFAULT_SOURCE).trim());

        http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(15))
                .followRedirects(HttpClient.Redirect.NORMAL).build();
        src = pinToLatestCommit(src);

        Path packFile = state.resolve("pack.mrpack");
        Map<String, Object> manifest = null;
        try {
            manifest = Json.obj(Json.parse(getText(src + "/pack.json?t=" + System.currentTimeMillis())));
            if (!"1".equals(str(manifest.get("formatVersion")))) throw new IOException("모르는 팩 정보 형식");
        } catch (Exception e) {
            say("인터넷에서 팩 정보를 받지 못했어요. 받아 둔 팩으로 켭니다. (" + e + ")");
        }
        boolean packChanged = false;
        if (manifest != null) {
            String want = str(manifest.get("mrpackSha512")).toLowerCase(Locale.ROOT);
            String have = Files.exists(packFile) ? sha(packFile, "SHA-512") : "";
            if (!want.equals(have)) {
                String name = str(manifest.get("mrpack"));
                if (name.isEmpty()) name = "pack.mrpack";
                if (!name.startsWith("https://") && (!safeRel(name) || name.matches(".*[?#%\\\\].*")))
                    throw new IOException("팩 정보의 파일 이름이 이상해요: " + name);
                String url = name.startsWith("https://") ? name : src + "/" + name;
                say("새 팩을 받는 중: " + str(manifest.get("version")));
                download(url, packFile, want, null);
                packChanged = true;
            }
        }
        if (!Files.exists(packFile)) {
            say("받아 둔 팩도 없어요. 인터넷이 되는지 확인하고 다시 켜 주세요.");
            System.exit(1);
        }
        String lastHashFile = "pack.sha512";
        String packSha = sha(packFile, "SHA-512");
        String lastSha = Files.exists(state.resolve(lastHashFile)) ? Files.readString(state.resolve(lastHashFile)).trim() : "";
        packChanged = packChanged || !packSha.equals(lastSha) || !Files.isDirectory(base.resolve("mods"));

        String mc, loader;
        try (ZipFile zip = new ZipFile(packFile.toFile())) {
            ZipEntry ie = zip.getEntry("modrinth.index.json");
            if (ie == null) throw new IOException("팩 안에 modrinth.index.json 이 없어요");
            Map<String, Object> index = Json.obj(Json.parse(new String(zip.getInputStream(ie).readAllBytes(), StandardCharsets.UTF_8)));
            Map<String, Object> deps = Json.obj(index.get("dependencies"));
            mc = str(deps.get("minecraft"));
            loader = str(deps.get("fabric-loader"));
            if (mc.isEmpty() || loader.isEmpty()) throw new IOException("팩에 마인크래프트·Fabric 버전이 없어요");
            say("팩: " + str(index.get("name")) + " " + str(index.get("versionId")) + " / 마인크래프트 " + mc + " / Fabric " + loader);
            syncFiles(index, packChanged);
            if (packChanged) applyOverrides(zip);
        }
        Files.writeString(state.resolve(lastHashFile), packSha);
        if (prepareOnly) {
            say("서버용 파일 준비를 마쳤어요: " + base.resolve("mods") + " 와 config 폴더를 압축해 호스팅에 올리면 됩니다.");
            return;
        }

        Path fabricJar = state.resolve("fabric-server-" + mc + "-" + loader + ".jar");
        if (!Files.exists(fabricJar)) {
            say("Fabric 서버 실행 파일을 받는 중");
            List<Object> inst = Json.arr(Json.parse(getText("https://meta.fabricmc.net/v2/versions/installer")));
            String installer = null;
            for (Object o : inst) { Map<String, Object> m = Json.obj(o); if (Boolean.TRUE.equals(m.get("stable"))) { installer = str(m.get("version")); break; } }
            if (installer == null && !inst.isEmpty()) installer = str(Json.obj(inst.get(0)).get("version"));
            if (installer == null || !installer.matches("[0-9A-Za-z.+-]+") || !mc.matches("[0-9A-Za-z.+-]+") || !loader.matches("[0-9A-Za-z.+-]+"))
                throw new IOException("Fabric 버전 정보가 이상해요");
            download("https://meta.fabricmc.net/v2/versions/loader/" + mc + "/" + loader + "/" + installer + "/server/jar", fabricJar, null, null);
            try (DirectoryStream<Path> ds = Files.newDirectoryStream(state, "fabric-server-*.jar")) {
                for (Path p : ds) if (!p.equals(fabricJar)) Files.deleteIfExists(p);
            }
        }

        Path eula = base.resolve("eula.txt");
        boolean eulaOk = Files.exists(eula) && Files.readString(eula).matches("(?s).*(^|\\n)\\s*eula\\s*=\\s*true.*");
        if (!eulaOk) {
            say("처음 켤 때는 마인크래프트 약관(EULA) 동의가 필요해요.");
            say("서버가 꺼지면 파일 탭에서 eula.txt 를 열어 eula=false 를 eula=true 로 바꾸고 다시 켜 주세요. (약관: https://aka.ms/MinecraftEULA)");
        }

        List<String> cmd = new ArrayList<>();
        cmd.add(ProcessHandle.current().info().command().orElse("java"));
        cmd.addAll(jvmArgs(cfg));
        cmd.add("-jar");
        cmd.add(fabricJar.toString());
        boolean nogui = false;
        for (String a : passArgs) { cmd.add(a); if (a.equalsIgnoreCase("nogui") || a.equals("--nogui")) nogui = true; }
        if (!nogui) cmd.add("nogui");
        say("서버를 켭니다. 메모리: " + cmd.stream().filter(s -> s.startsWith("-Xmx")).findFirst().orElse("기본값"));
        Process p = new ProcessBuilder(cmd).directory(base.toFile()).inheritIO().start();
        R2Backup.start(cfg, p);
        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            if (p.isAlive()) { p.destroy(); try { p.waitFor(60, TimeUnit.SECONDS); } catch (InterruptedException ignored) { } }
        }));
        int code = p.waitFor();
        System.exit(code);
    }

    // ---------------------------------------------------------------- 서버용 모드 맞추기
    static void syncFiles(Map<String, Object> index, boolean fullCheck) throws Exception {
        Path managedFile = state.resolve("managed-files.txt");
        Set<String> oldManaged = new LinkedHashSet<>();
        if (Files.exists(managedFile)) for (String l : Files.readAllLines(managedFile)) if (!l.isBlank()) oldManaged.add(l.trim());
        Set<String> newManaged = new LinkedHashSet<>();
        List<String[]> todo = new ArrayList<>();
        int kept = 0;
        for (Object o : Json.arr(index.get("files"))) {
            Map<String, Object> f = Json.obj(o);
            Map<String, Object> env = f.get("env") instanceof Map ? Json.obj(f.get("env")) : Map.of();
            if ("unsupported".equals(str(env.get("server")))) continue;
            String rel = str(f.get("path"));
            if (!safeRel(rel)) { say("이상한 경로라서 건너뜀: " + rel); continue; }
            Map<String, Object> h = Json.obj(f.get("hashes"));
            String sha512 = str(h.get("sha512")).toLowerCase(Locale.ROOT);
            if (sha512.isEmpty()) { say("해시가 없는 파일이라 건너뜀: " + rel); continue; }
            String url = null;
            for (Object d : Json.arr(f.get("downloads"))) if (allowed(str(d))) { url = str(d); break; }
            if (url == null) { say("허용된 받는 주소가 없어 건너뜀: " + rel); continue; }
            Path dest = base.resolve(rel).normalize();
            if (!dest.startsWith(base)) continue;
            newManaged.add(rel);
            boolean ok = false;
            if (Files.exists(dest)) {
                Object size = f.get("fileSize");
                if (fullCheck || !(size instanceof Number)) ok = sha(dest, "SHA-512").equals(sha512);
                else ok = Files.size(dest) == ((Number) size).longValue();
            }
            if (ok) { kept++; continue; }
            todo.add(new String[] { rel, url, dest.toString(), sha512 });
        }
        if (!todo.isEmpty()) {
            say("받을 파일 " + todo.size() + "개");
            ExecutorService ex = Executors.newFixedThreadPool(6);
            List<Future<?>> fs = new ArrayList<>();
            int[] done = { 0 };
            for (String[] t : todo) fs.add(ex.submit(() -> {
                download(t[1], Paths.get(t[2]), t[3], null);
                synchronized (done) { done[0]++; say("받음 " + done[0] + "/" + todo.size() + ": " + t[0]); }
                return null;
            }));
            ex.shutdown();
            Exception first = null;
            for (Future<?> fu : fs) try { fu.get(); } catch (ExecutionException e) { if (first == null) first = (Exception) e.getCause(); }
            if (first != null) throw first;
        }
        int removed = 0;
        for (String rel : oldManaged) {
            if (newManaged.contains(rel) || !safeRel(rel)) continue;
            Path p = base.resolve(rel).normalize();
            if (p.startsWith(base) && Files.deleteIfExists(p)) removed++;
        }
        Files.write(managedFile, newManaged);
        say("서버 모드: 새로 받음 " + todo.size() + ", 그대로 " + kept + ", 정리 " + removed);
    }

    static void applyOverrides(ZipFile zip) throws IOException {
        int copied = 0;
        for (String prefix : new String[] { "overrides/", "server-overrides/" }) {
            Enumeration<? extends ZipEntry> en = zip.entries();
            while (en.hasMoreElements()) {
                ZipEntry e = en.nextElement();
                String name = e.getName().replace('\\', '/');
                if (!name.startsWith(prefix) || e.isDirectory()) continue;
                String rel = name.substring(prefix.length());
                if (!safeRel(rel) || KEEP.contains(rel.toLowerCase(Locale.ROOT))) continue;
                Path dest = base.resolve(rel).normalize();
                if (!dest.startsWith(base)) continue;
                Files.createDirectories(dest.getParent());
                try (InputStream in = zip.getInputStream(e)) { Files.copy(in, dest, StandardCopyOption.REPLACE_EXISTING); }
                copied++;
            }
        }
        if (copied > 0) say("설정 파일 " + copied + "개 적용");
    }

    // ---------------------------------------------------------------- 메모리·JVM 옵션
    static List<String> jvmArgs(Properties cfg) {
        List<String> in = ManagementFactory.getRuntimeMXBean().getInputArguments();
        List<String> out = new ArrayList<>();
        long xmx = Runtime.getRuntime().maxMemory();
        long total = 0;
        try {
            java.lang.management.OperatingSystemMXBean os = ManagementFactory.getOperatingSystemMXBean();
            if (os instanceof com.sun.management.OperatingSystemMXBean sun) total = sun.getTotalMemorySize();
        } catch (Throwable ignored) { }
        int pct = 80;
        try { pct = Math.max(50, Math.min(95, Integer.parseInt(cfg.getProperty("memoryPercent", "80").trim()))); } catch (NumberFormatException ignored) { }
        // 패널이 컨테이너 메모리 전부를 힙으로 주면 자바가 쓰는 다른 메모리 때문에 강제 종료될 수 있어서 줄임
        long heap = xmx;
        if (total > 0) heap = Math.min(heap, total * pct / 100);
        long heapMb = Math.max(1024, heap / (1024 * 1024));
        boolean hasGc = false;
        for (String a : in) {
            if (a.startsWith("-Xmx") || a.startsWith("-Xms") || a.startsWith("-XX:MaxRAM") || a.startsWith("-javaagent")
                    || a.startsWith("-agentlib") || a.startsWith("-agentpath") || a.startsWith("-Dmcpack.")) continue;
            if (a.matches("-XX:\\+Use(G1|Z|Shenandoah|Parallel|Serial)GC")) hasGc = true;
            out.add(a);
        }
        out.add(0, "-Xmx" + heapMb + "M");
        out.add(0, "-Xms" + heapMb + "M");
        if (!hasGc) {
            // 마인크래프트 서버에 널리 쓰는 G1 설정 (Aikar). 힙이 12GB 이상이면 큰 메모리용 값을 씁니다.
            boolean big = heapMb >= 12 * 1024;
            out.addAll(List.of("-XX:+UseG1GC", "-XX:+ParallelRefProcEnabled", "-XX:MaxGCPauseMillis=200",
                    "-XX:+UnlockExperimentalVMOptions", "-XX:+DisableExplicitGC",
                    big ? "-XX:G1NewSizePercent=40" : "-XX:G1NewSizePercent=30",
                    big ? "-XX:G1MaxNewSizePercent=50" : "-XX:G1MaxNewSizePercent=40",
                    big ? "-XX:G1HeapRegionSize=16M" : "-XX:G1HeapRegionSize=8M",
                    big ? "-XX:G1ReservePercent=15" : "-XX:G1ReservePercent=20",
                    "-XX:G1HeapWastePercent=5", "-XX:G1MixedGCCountTarget=4",
                    big ? "-XX:InitiatingHeapOccupancyPercent=20" : "-XX:InitiatingHeapOccupancyPercent=15",
                    "-XX:G1MixedGCLiveThresholdPercent=90", "-XX:G1RSetUpdatingPauseTimePercent=5", "-XX:SurvivorRatio=32",
                    "-XX:+PerfDisableSharedMem", "-XX:MaxTenuringThreshold=1"));
        }
        String extra = cfg.getProperty("extraJvmArgs", "").trim();
        if (!extra.isEmpty()) out.addAll(Arrays.asList(extra.split("\\s+")));
        return out;
    }

    // ---------------------------------------------------------------- 받기
    static boolean allowed(String url) {
        try {
            URI u = URI.create(url);
            if (allowLocalTest && "http".equals(u.getScheme()) && "127.0.0.1".equals(u.getHost())) return true;
            return "https".equals(u.getScheme()) && u.getHost() != null && ALLOWED_HOSTS.contains(u.getHost().toLowerCase(Locale.ROOT));
        } catch (Exception e) { return false; }
    }

    static String getText(String url) throws Exception {
        if (!allowed(url)) throw new IOException("허용되지 않은 주소: " + url);
        HttpRequest rq = HttpRequest.newBuilder(URI.create(url)).header("User-Agent", UA).timeout(Duration.ofSeconds(30)).build();
        HttpResponse<byte[]> rs = http.send(rq, HttpResponse.BodyHandlers.ofByteArray());
        if (rs.statusCode() != 200) throw new IOException("HTTP " + rs.statusCode());
        String s = new String(rs.body(), StandardCharsets.UTF_8);
        return s.startsWith("\uFEFF") ? s.substring(1) : s;
    }

    static void download(String url, Path dest, String sha512, String unused) throws Exception {
        if (!allowed(url)) throw new IOException("허용되지 않은 주소: " + url);
        Files.createDirectories(dest.getParent());
        Path tmp = dest.resolveSibling(dest.getFileName() + ".part");
        Exception last = null;
        for (int t = 1; t <= 3; t++) {
            try {
                HttpRequest rq = HttpRequest.newBuilder(URI.create(url)).header("User-Agent", UA).timeout(Duration.ofMinutes(5)).build();
                HttpResponse<Path> rs = http.send(rq, HttpResponse.BodyHandlers.ofFile(tmp));
                if (rs.statusCode() != 200) throw new IOException("HTTP " + rs.statusCode());
                if (sha512 != null && !sha(tmp, "SHA-512").equals(sha512)) throw new IOException("파일 해시가 맞지 않음");
                Files.move(tmp, dest, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
                return;
            } catch (Exception e) {
                last = e;
                Files.deleteIfExists(tmp);
                if (t < 3) Thread.sleep(2000L * t);
            }
        }
        throw new IOException("받기 실패 (" + dest.getFileName() + "): " + last.getMessage());
    }

    // ---------------------------------------------------------------- 도우미
    // GitHub raw 의 브랜치 주소는 몇 분 동안 예전 파일을 줄 수 있음.
    // 브랜치의 최신 커밋 번호를 GitHub API 로 물어서 그 커밋 주소로 받으면 항상 최신 파일을 받음. 실패하면 브랜치 주소 그대로.
    static String pinToLatestCommit(String rawBase) {
        java.util.regex.Matcher m = java.util.regex.Pattern
                .compile("^https://raw\\.githubusercontent\\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)$").matcher(rawBase);
        if (!m.matches() || m.group(3).matches("[0-9a-f]{40}")) return rawBase;
        try {
            String api = "https://api.github.com/repos/" + m.group(1) + "/" + m.group(2) + "/commits/" + m.group(3);
            HttpRequest rq = HttpRequest.newBuilder(URI.create(api)).header("User-Agent", UA)
                    .header("Accept", "application/vnd.github.sha").timeout(Duration.ofSeconds(10)).build();
            HttpResponse<String> rs = http.send(rq, HttpResponse.BodyHandlers.ofString());
            String sha = rs.body() == null ? "" : rs.body().trim();
            if (rs.statusCode() == 200 && sha.matches("[0-9a-f]{40}")) {
                say("최신 팩 확인: 커밋 " + sha.substring(0, 7));
                return "https://raw.githubusercontent.com/" + m.group(1) + "/" + m.group(2) + "/" + sha;
            }
            say("최신 커밋을 확인하지 못해 기본 주소로 받아요. (HTTP " + rs.statusCode() + ")");
        } catch (Exception e) {
            say("최신 커밋을 확인하지 못해 기본 주소로 받아요. (" + e + ")");
        }
        return rawBase;
    }

    static String toRawBase(String s) throws IOException {
        s = s.replaceAll("/+$", "");
        if (!s.contains("..")) {
            java.util.regex.Matcher m = java.util.regex.Pattern
                    .compile("^https://github\\.com/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+?)(\\.git)?(/tree/([A-Za-z0-9_./-]+))?$").matcher(s);
            if (m.matches()) return "https://raw.githubusercontent.com/" + m.group(1) + "/" + m.group(2) + "/" + (m.group(5) != null ? m.group(5) : "main");
            if (s.matches("^https://raw\\.githubusercontent\\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_./-]+$")) return s;
            if (allowLocalTest && s.startsWith("http://127.0.0.1:")) return s;
        }
        throw new IOException("mcpack.properties 의 source 주소 형식이 이상해요: " + s);
    }

    static boolean safeRel(String rel) {
        if (rel == null || rel.isBlank()) return false;
        if (rel.matches("(^|.*[\\\\/])\\.\\.([\\\\/].*|$)")) return false;
        return !(rel.startsWith("/") || rel.startsWith("\\") || rel.contains(":"));
    }

    static String sha(Path p, String alg) throws Exception {
        MessageDigest md = MessageDigest.getInstance(alg);
        try (InputStream in = Files.newInputStream(p)) {
            byte[] b = new byte[1 << 16]; int n;
            while ((n = in.read(b)) > 0) md.update(b, 0, n);
        }
        StringBuilder sb = new StringBuilder();
        for (byte x : md.digest()) sb.append(String.format("%02x", x));
        return sb.toString();
    }

    static String str(Object o) { return o == null ? "" : String.valueOf(o).trim(); }

    // 컨테이너 기본 문자셋이 ASCII 여도 한글이 깨지지 않게 UTF-8 로 씀
    static final PrintStream OUT = new PrintStream(new FileOutputStream(FileDescriptor.out), true, StandardCharsets.UTF_8);
    static void say(String s) { OUT.println("[모드 서버 시작기] " + s); OUT.flush(); }

    // ---------------------------------------------------------------- 바깥 백업 (Cloudflare R2)
    /**
     * Just Enough Backups 가 backups/<월드>/full-*.zip 을 다 만들면(임시 파일을 옮겨 완성됨) 그 파일을 R2 에 올리고,
     * R2 에는 최근 r2.keep 개, 합쳐서 r2.maxGB 이하만 남긴다 (가장 최근 1개는 항상 남김).
     * 서버(자식 프로세스)와 따로 도는 데몬 스레드라서, 열쇠가 없거나 올리기가 실패해도 서버에는 영향이 없다.
     * 실패한 파일은 다음 확인(10분 뒤) 때 다시 올린다. 올린 파일 목록: .mcpack/r2-uploaded.txt
     */
    static final class R2Backup {
        final String host, bucket, keyId, secret, prefix;
        String scheme = "https://";
        final int keep;
        final long maxBytes;
        final Path backups, record;
        final HttpClient client;
        static final java.time.format.DateTimeFormatter AMZ =
                java.time.format.DateTimeFormatter.ofPattern("yyyyMMdd'T'HHmmss'Z'").withZone(java.time.ZoneOffset.UTC);

        R2Backup(String host, String bucket, String keyId, String secret, String prefix, int keep, long maxBytes,
                 Path backups, Path record, HttpClient client) {
            this.host = host; this.bucket = bucket; this.keyId = keyId; this.secret = secret; this.prefix = prefix;
            this.keep = keep; this.maxBytes = maxBytes; this.backups = backups; this.record = record; this.client = client;
        }

        static void start(Properties cfg, Process server) {
            try {
                R2Backup r = fromConfig(cfg, base, state);
                if (r == null) return;
                Thread t = new Thread(() -> r.loop(server), "r2-backup");
                t.setDaemon(true);
                t.setPriority(Thread.MIN_PRIORITY);
                t.start();
            } catch (Throwable e) {
                say("바깥 백업(R2)을 켜지 못했어요: " + e.getMessage());
            }
        }

        static R2Backup fromConfig(Properties cfg, Path base, Path state) {
            String acct = cfg.getProperty("r2.accountId", "").trim();
            String bucket = cfg.getProperty("r2.bucket", "").trim();
            String keyId = cfg.getProperty("r2.accessKeyId", "").trim();
            String secret = cfg.getProperty("r2.secretAccessKey", "").trim();
            if (acct.isEmpty() && bucket.isEmpty() && keyId.isEmpty() && secret.isEmpty()) return null;
            if (!acct.matches("[0-9a-f]{32}") || !bucket.matches("[a-z0-9][a-z0-9-]{1,61}[a-z0-9]")
                    || keyId.isEmpty() || secret.isEmpty() || !keyId.matches("[\\x21-\\x7e]+") || !secret.matches("[\\x21-\\x7e]+")) {
                say("바깥 백업(R2) 설정이 비었거나 모양이 이상해서 끔. mcpack.properties 의 r2.accountId(32자리), r2.bucket, r2.accessKeyId, r2.secretAccessKey 를 확인해 주세요.");
                return null;
            }
            String prefix = cfg.getProperty("r2.prefix", "server").trim().replaceAll("^/+|/+$", "");
            if (!prefix.matches("[A-Za-z0-9._-]{1,64}")) prefix = "server";
            int keep = 7;
            try { keep = Math.max(1, Math.min(60, Integer.parseInt(cfg.getProperty("r2.keep", "7").trim()))); } catch (NumberFormatException ignored) { }
            double gb = 9;
            try { gb = Math.max(0.001, Double.parseDouble(cfg.getProperty("r2.maxGB", "9").trim())); } catch (NumberFormatException ignored) { }
            String host = cfg.getProperty("r2.testHost", "").trim();
            if (host.isEmpty() || !allowLocalTest) host = acct + ".r2.cloudflarestorage.com";
            HttpClient c = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(20)).build();
            say("바깥 백업(R2) 켬: " + bucket + "/" + prefix + "/ 에 전체 백업을 최근 " + keep + "개, " + gb + "GB 이하로 보관");
            R2Backup r = new R2Backup(host, bucket, keyId, secret, prefix, keep, (long) (gb * 1024 * 1024 * 1024),
                    base.resolve("backups"), state.resolve("r2-uploaded.txt"), c);
            if (allowLocalTest && !cfg.getProperty("r2.testHost", "").isBlank()) r.scheme = "http://";
            return r;
        }

        void loop(Process server) {
            try { Thread.sleep(Long.getLong("mcpack.r2.firstDelayMs", 120_000L)); } catch (InterruptedException e) { return; }
            long every = Long.getLong("mcpack.r2.everyMs", 600_000L);
            while (server == null || server.isAlive()) {
                try { runOnce(); } catch (Throwable e) { say("바깥 백업(R2) 확인 중 오류 (10분 뒤 다시 시도): " + (e.getMessage() == null ? e.toString() : e.getMessage())); }
                try { Thread.sleep(every); } catch (InterruptedException e) { return; }
            }
        }

        /** 올릴 전체 백업을 찾아 올리고, 올린 게 있으면 오래된 것을 정리. 올린 개수를 돌려줌. */
        int runOnce() throws Exception {
            if (!Files.isDirectory(backups)) return 0;
            Set<String> done = new HashSet<>();
            if (Files.exists(record)) for (String l : Files.readAllLines(record, StandardCharsets.UTF_8)) if (!l.isBlank()) done.add(l.trim());
            List<Path> zips = new ArrayList<>();
            try (DirectoryStream<Path> worlds = Files.newDirectoryStream(backups)) {
                for (Path w : worlds) {
                    if (!Files.isDirectory(w) || !w.getFileName().toString().matches("[A-Za-z0-9._ -]{1,64}")) continue;
                    try (DirectoryStream<Path> ds = Files.newDirectoryStream(w, "full-*.zip")) { for (Path z : ds) zips.add(z); }
                }
            }
            zips.sort(Comparator.comparing(z -> z.getFileName().toString()));
            int uploaded = 0;
            long now = System.currentTimeMillis();
            for (Path z : zips) {
                String key = prefix + "/" + safeName(z.getParent().getFileName().toString()) + "/" + z.getFileName();
                if (done.contains(key)) continue;
                // 완성된 지 2분이 안 된 파일은 다음에 (복원·정리 중일 수 있음)
                if (now - Files.getLastModifiedTime(z).toMillis() < Long.getLong("mcpack.r2.settleMs", 120_000L)) continue;
                long size = Files.size(z);
                say("바깥 백업(R2) 올리는 중: " + z.getFileName() + " (" + (size / (1024 * 1024)) + "MB)");
                long t0 = System.nanoTime();
                put(key, z);
                Files.writeString(record, key + System.lineSeparator(), StandardCharsets.UTF_8,
                        StandardOpenOption.CREATE, StandardOpenOption.APPEND);
                done.add(key);
                uploaded++;
                say("바깥 백업(R2) 올림: " + key + " (" + ((System.nanoTime() - t0) / 1_000_000_000L) + "초)");
            }
            if (uploaded > 0) prune();
            return uploaded;
        }

        static String safeName(String s) { return s.replaceAll("[^A-Za-z0-9._-]", "_"); }

        /** 최근 것부터 keep 개, 합계 maxBytes 이하만 남기고 지움. 가장 최근 1개는 크기와 상관없이 남김. */
        List<String> prune() throws Exception {
            List<String[]> objs = list(prefix + "/");   // {key, size}
            objs.removeIf(o -> !o[0].substring(o[0].lastIndexOf('/') + 1).startsWith("full-") || !o[0].endsWith(".zip"));
            objs.sort((a, b) -> b[0].substring(b[0].lastIndexOf('/') + 1).compareTo(a[0].substring(a[0].lastIndexOf('/') + 1)));
            List<String> deleted = new ArrayList<>();
            long total = 0;
            boolean full = false;   // 한 번 넘치면 그보다 오래된 것은 모두 지움 (중간이 비지 않게)
            for (int i = 0; i < objs.size(); i++) {
                long sz = Long.parseLong(objs.get(i)[1]);
                boolean keepIt = i == 0 || (!full && i < keep && total + sz <= maxBytes);
                if (keepIt) { total += sz; continue; }
                full = true;
                delete(objs.get(i)[0]);
                deleted.add(objs.get(i)[0]);
            }
            if (!deleted.isEmpty()) say("바깥 백업(R2) 오래된 " + deleted.size() + "개 지움, 남은 용량 " + (total / (1024 * 1024)) + "MB");
            if (total > maxBytes) say("바깥 백업(R2) 가장 최근 백업 하나가 " + (total / (1024 * 1024)) + "MB 라서 설정한 용량을 넘어요.");
            return deleted;
        }

        // ---- S3 API (R2 는 S3 호환, region=auto, 경로형 주소)
        void put(String key, Path file) throws Exception {
            String path = "/" + bucket + "/" + uriEncode(key, false);
            HttpRequest.Builder b = HttpRequest.newBuilder(URI.create(scheme + host + path))
                    .timeout(Duration.ofHours(3))
                    .PUT(HttpRequest.BodyPublishers.ofFile(file));
            sign(b, "PUT", path, "", "UNSIGNED-PAYLOAD", nowInstant());
            HttpResponse<String> r = client.send(b.build(), HttpResponse.BodyHandlers.ofString());
            if (r.statusCode() / 100 != 2) throw new IOException("올리기 실패 HTTP " + r.statusCode() + " " + brief(r.body()));
        }

        void delete(String key) throws Exception {
            String path = "/" + bucket + "/" + uriEncode(key, false);
            HttpRequest.Builder b = HttpRequest.newBuilder(URI.create(scheme + host + path))
                    .timeout(Duration.ofMinutes(2)).DELETE();
            sign(b, "DELETE", path, "", sha256Hex(new byte[0]), nowInstant());
            HttpResponse<String> r = client.send(b.build(), HttpResponse.BodyHandlers.ofString());
            if (r.statusCode() / 100 != 2) throw new IOException("지우기 실패 HTTP " + r.statusCode() + " " + brief(r.body()));
        }

        List<String[]> list(String pfx) throws Exception {
            List<String[]> out = new ArrayList<>();
            String token = null;
            for (int page = 0; page < 100; page++) {
                TreeMap<String, String> q = new TreeMap<>();
                q.put("list-type", "2");
                q.put("prefix", pfx);
                if (token != null) q.put("continuation-token", token);
                StringBuilder qs = new StringBuilder();
                for (Map.Entry<String, String> e : q.entrySet()) {
                    if (qs.length() > 0) qs.append('&');
                    qs.append(uriEncode(e.getKey(), true)).append('=').append(uriEncode(e.getValue(), true));
                }
                String path = "/" + bucket;
                HttpRequest.Builder b = HttpRequest.newBuilder(URI.create(scheme + host + path + "?" + qs))
                        .timeout(Duration.ofMinutes(2)).GET();
                sign(b, "GET", path, qs.toString(), sha256Hex(new byte[0]), nowInstant());
                HttpResponse<String> r = client.send(b.build(), HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
                if (r.statusCode() / 100 != 2) throw new IOException("목록 실패 HTTP " + r.statusCode() + " " + brief(r.body()));
                String xml = r.body();
                java.util.regex.Matcher m = java.util.regex.Pattern.compile("<Contents>(.*?)</Contents>", java.util.regex.Pattern.DOTALL).matcher(xml);
                while (m.find()) {
                    String k = xmlTag(m.group(1), "Key"), sz = xmlTag(m.group(1), "Size");
                    if (k != null && sz != null && sz.matches("\\d{1,19}")) out.add(new String[] { k, sz });
                }
                String trunc = xmlTag(xml, "IsTruncated");
                token = xmlTag(xml, "NextContinuationToken");
                if (!"true".equals(trunc) || token == null) break;
            }
            return out;
        }

        static String xmlTag(String xml, String tag) {
            int a = xml.indexOf("<" + tag + ">");
            if (a < 0) return null;
            int b = xml.indexOf("</" + tag + ">", a);
            if (b < 0) return null;
            return xml.substring(a + tag.length() + 2, b).replace("&lt;", "<").replace("&gt;", ">")
                    .replace("&quot;", "\"").replace("&apos;", "'").replace("&amp;", "&");
        }

        static String brief(String s) { s = s == null ? "" : s.replaceAll("\\s+", " "); return s.length() > 200 ? s.substring(0, 200) : s; }

        java.time.Instant nowInstant() { return java.time.Instant.now(); }

        /** AWS Signature Version 4 (서명할 헤더: host, x-amz-content-sha256, x-amz-date). */
        void sign(HttpRequest.Builder b, String method, String canonicalPath, String canonicalQuery, String payloadHash,
                  java.time.Instant when) throws Exception {
            String auth = authorization(method, canonicalPath, canonicalQuery, payloadHash, when);
            b.header("x-amz-date", AMZ.format(when));
            b.header("x-amz-content-sha256", payloadHash);
            b.header("Authorization", auth);
        }

        String authorization(String method, String canonicalPath, String canonicalQuery, String payloadHash,
                             java.time.Instant when) throws Exception {
            String amzDate = AMZ.format(when), day = amzDate.substring(0, 8);
            String region = "auto", service = "s3";
            String signedHeaders = "host;x-amz-content-sha256;x-amz-date";
            String canonicalRequest = method + "\n" + canonicalPath + "\n" + canonicalQuery + "\n"
                    + "host:" + host + "\n" + "x-amz-content-sha256:" + payloadHash + "\n" + "x-amz-date:" + amzDate + "\n"
                    + "\n" + signedHeaders + "\n" + payloadHash;
            String scope = day + "/" + region + "/" + service + "/aws4_request";
            String toSign = "AWS4-HMAC-SHA256\n" + amzDate + "\n" + scope + "\n" + sha256Hex(canonicalRequest.getBytes(StandardCharsets.UTF_8));
            byte[] k = hmac(("AWS4" + secret).getBytes(StandardCharsets.UTF_8), day);
            k = hmac(k, region); k = hmac(k, service); k = hmac(k, "aws4_request");
            String sig = hex(hmac(k, toSign));
            return "AWS4-HMAC-SHA256 Credential=" + keyId + "/" + scope + ", SignedHeaders=" + signedHeaders + ", Signature=" + sig;
        }

        static byte[] hmac(byte[] key, String data) throws Exception {
            javax.crypto.Mac mac = javax.crypto.Mac.getInstance("HmacSHA256");
            mac.init(new javax.crypto.spec.SecretKeySpec(key, "HmacSHA256"));
            return mac.doFinal(data.getBytes(StandardCharsets.UTF_8));
        }

        static String sha256Hex(byte[] data) throws Exception { return hex(MessageDigest.getInstance("SHA-256").digest(data)); }

        static String hex(byte[] b) {
            StringBuilder sb = new StringBuilder();
            for (byte x : b) sb.append(String.format("%02x", x));
            return sb.toString();
        }

        /** S3 규칙의 URI 인코딩: 영문·숫자·-_.~ 는 그대로, 나머지는 %XX. 경로의 / 는 그대로 둠. */
        static String uriEncode(String s, boolean encodeSlash) {
            StringBuilder sb = new StringBuilder();
            for (byte bt : s.getBytes(StandardCharsets.UTF_8)) {
                int c = bt & 0xff;
                if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.' || c == '~') sb.append((char) c);
                else if (c == '/' && !encodeSlash) sb.append('/');
                else sb.append('%').append(String.format("%02X", c));
            }
            return sb.toString();
        }
    }

    // ---------------------------------------------------------------- 아주 작은 JSON 읽기
    static final class Json {
        private final String s; private int i;
        private Json(String s) { this.s = s; }
        static Object parse(String s) { Json j = new Json(s); j.ws(); Object v = j.val(); j.ws(); if (j.i != s.length()) throw j.err(); return v; }
        @SuppressWarnings("unchecked") static Map<String, Object> obj(Object o) { if (o instanceof Map) return (Map<String, Object>) o; throw new IllegalArgumentException("JSON 객체가 아님"); }
        @SuppressWarnings("unchecked") static List<Object> arr(Object o) { if (o instanceof List) return (List<Object>) o; if (o == null) return List.of(); throw new IllegalArgumentException("JSON 배열이 아님"); }
        private IllegalArgumentException err() { return new IllegalArgumentException("JSON 형식 오류 (" + i + ")"); }
        private void ws() { while (i < s.length() && Character.isWhitespace(s.charAt(i))) i++; }
        private Object val() {
            if (i >= s.length()) throw err();
            char c = s.charAt(i);
            if (c == '{') { i++; Map<String, Object> m = new LinkedHashMap<>(); ws();
                if (s.charAt(i) == '}') { i++; return m; }
                while (true) { ws(); String k = strv(); ws(); if (s.charAt(i++) != ':') throw err(); ws(); m.put(k, val()); ws();
                    char d = s.charAt(i++); if (d == '}') return m; if (d != ',') throw err(); } }
            if (c == '[') { i++; List<Object> l = new ArrayList<>(); ws();
                if (s.charAt(i) == ']') { i++; return l; }
                while (true) { ws(); l.add(val()); ws(); char d = s.charAt(i++); if (d == ']') return l; if (d != ',') throw err(); } }
            if (c == '"') return strv();
            if (s.startsWith("true", i)) { i += 4; return Boolean.TRUE; }
            if (s.startsWith("false", i)) { i += 5; return Boolean.FALSE; }
            if (s.startsWith("null", i)) { i += 4; return null; }
            int st = i; while (i < s.length() && "+-0123456789.eE".indexOf(s.charAt(i)) >= 0) i++;
            if (st == i) throw err();
            String n = s.substring(st, i);
            if (n.contains(".") || n.contains("e") || n.contains("E")) return Double.parseDouble(n);
            return Long.parseLong(n);
        }
        private String strv() {
            if (s.charAt(i) != '"') throw err(); i++;
            StringBuilder b = new StringBuilder();
            while (true) {
                char c = s.charAt(i++);
                if (c == '"') return b.toString();
                if (c == '\\') { char e = s.charAt(i++);
                    switch (e) { case 'n': b.append('\n'); break; case 't': b.append('\t'); break; case 'r': b.append('\r'); break;
                        case 'b': b.append('\b'); break; case 'f': b.append('\f'); break;
                        case 'u': b.append((char) Integer.parseInt(s.substring(i, i + 4), 16)); i += 4; break;
                        default: b.append(e); } }
                else b.append(c);
            }
        }
    }
}
