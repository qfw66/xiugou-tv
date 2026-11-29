package android.system;

public final class Os {
    private Os() {}

    public static StructUtsname uname() {
        String machine = System.getProperty("os.arch", "unknown");
        if ("amd64".equalsIgnoreCase(machine)) machine = "x86_64";
        return new StructUtsname(System.getProperty("os.name", "unknown"), "localhost",
                System.getProperty("os.version", ""), "", machine);
    }
}
