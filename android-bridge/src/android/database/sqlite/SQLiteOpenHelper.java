package android.database.sqlite;

import android.content.Context;

import java.io.IOException;
import java.nio.file.FileAlreadyExistsException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.NoSuchFileException;
import java.nio.file.Path;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.Locale;
import java.util.Objects;

/** Android helper lifecycle for private desktop databases; a null name is per-helper memory. */
public abstract class SQLiteOpenHelper implements AutoCloseable {
    private final String name;
    private final int version;
    private HelperDatabase database;
    private boolean opening;

    public SQLiteOpenHelper(Context context, String name, SQLiteDatabase.CursorFactory factory, int version) {
        if (version < 1) throw new IllegalArgumentException("Database version must be positive");
        if (factory != null) throw new UnsupportedOperationException("Custom SQLite cursor factories are not supported");
        if (name != null) Objects.requireNonNull(context, "context");
        this.name = name;
        this.version = version;
    }

    public String getDatabaseName() { return name; }

    public SQLiteDatabase getReadableDatabase() { return getWritableDatabase(); }

    public synchronized SQLiteDatabase getWritableDatabase() {
        if (database != null && database.isOpen()) return database;
        if (opening) throw new IllegalStateException("Recursive database initialization");
        opening = true;
        HelperDatabase next = null;
        try {
            next = new HelperDatabase(name == null ? null : databaseFile(name));
            onConfigure(next);
            HelperDatabase db = next;
            db.migrate(() -> {
                int oldVersion = db.getVersion();
                if (oldVersion == version) return;
                if (oldVersion == 0) onCreate(db);
                else if (oldVersion < version) onUpgrade(db, oldVersion, version);
                else onDowngrade(db, oldVersion, version);
                db.setVersion(version);
            });
            onOpen(next);
            if (!next.isOpen()) throw new IllegalStateException("Database closed during initialization");
            database = next;
            return next;
        } catch (RuntimeException | Error failure) {
            if (next != null) HelperDatabase.suppress(failure, next::close);
            throw failure;
        } finally {
            opening = false;
        }
    }

    private static Path databaseFile(String name) {
        if (name.isBlank() || name.endsWith(".") || name.endsWith(" ")
                || name.chars().anyMatch(c -> c < 32 || "<>:\"/\\|?*".indexOf(c) >= 0)
                || name.toUpperCase(Locale.ROOT).split("\\.", 2)[0].stripTrailing()
                        .matches("CON|PRN|AUX|NUL|CONIN\\$|CONOUT\\$|(?:COM|LPT)[1-9\u00B9\u00B2\u00B3]")) {
            throw new SQLiteException("Expected a private database file name, not a path");
        }
        try {
            // Same app directory as Context.getDatabasePath, without importing legacy files or
            // calling mkdirs through a link before the directories have been checked.
            Path home = Path.of(System.getProperty("user.home", ".")).toRealPath();
            Path app = privateDirectory(home.resolve(".xiugou_tv_companion"));
            Path files = privateDirectory(app.resolve("files"));
            Path directory = privateDirectory(files.resolve("databases"));
            Path db = directory.resolve(name);
            for (String suffix : new String[]{"", "-journal", "-wal", "-shm"}) {
                Path file = directory.resolve(name + suffix);
                BasicFileAttributes attrs;
                try {
                    attrs = Files.readAttributes(file, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
                } catch (NoSuchFileException absent) {
                    continue;
                }
                if (!attrs.isRegularFile() || !file.equals(file.toRealPath())) {
                    throw new SQLiteException("Database and sidecars must be regular files in the app databases directory");
                }
            }
            return db;
        } catch (IOException failure) {
            throw new SQLiteException("Cannot resolve private database", failure);
        }
    }

    private static Path privateDirectory(Path path) throws IOException {
        try {
            Files.createDirectory(path);
        } catch (FileAlreadyExistsException exists) {
            // Existing components are checked below, including Windows junctions.
        }
        if (!Files.isDirectory(path, LinkOption.NOFOLLOW_LINKS) || !path.equals(path.toRealPath())) {
            throw new SQLiteException("Expected a real app databases directory");
        }
        return path;
    }

    public void onConfigure(SQLiteDatabase db) {}
    public abstract void onCreate(SQLiteDatabase db);
    public abstract void onUpgrade(SQLiteDatabase db, int oldVersion, int newVersion);
    public void onDowngrade(SQLiteDatabase db, int oldVersion, int newVersion) {
        throw new SQLiteException("Cannot downgrade database from " + oldVersion + " to " + newVersion);
    }
    public void onOpen(SQLiteDatabase db) {}

    @Override public void close() {
        HelperDatabase previous;
        synchronized (this) {
            if (opening) throw new IllegalStateException("Cannot close a helper during initialization");
            previous = database;
            database = null;
        }
        if (previous != null) previous.close();
    }
}
