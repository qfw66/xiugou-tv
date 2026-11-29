package android.database.sqlite;

import android.content.ContentValues;
import android.database.Cursor;

import org.sqlite.JDBC;
import org.sqlite.SQLiteCommitListener;
import org.sqlite.SQLiteConfig;
import org.sqlite.SQLiteConnection;
import org.sqlite.SQLiteLimits;

import java.nio.file.Path;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Deque;
import java.util.List;
import java.util.Locale;
import java.util.Objects;
import java.util.Properties;
import java.util.Set;
import java.util.concurrent.locks.ReentrantLock;

/** JDBC backing only for SQLiteOpenHelper; never expose the JDBC connection to callers. */
final class HelperDatabase extends SQLiteDatabase {
    private static final int SQLITE_OPEN_NOFOLLOW = 0x01000000;
    private static final int MAX_SQL_LENGTH = 1024 * 1024;
    private static final String[] CONFLICT = {"", " OR ROLLBACK", " OR ABORT", " OR FAIL", " OR IGNORE", " OR REPLACE"};
    private static final Set<String> COMMANDS = Set.of("SELECT", "WITH", "CREATE", "ALTER", "DROP", "REINDEX",
            "ANALYZE", "DELETE", "INSERT", "UPDATE", "REPLACE", "PRAGMA");
    private static final Set<String> PRAGMAS = Set.of("USER_VERSION", "TABLE_INFO", "TABLE_XINFO", "INDEX_INFO",
            "INDEX_LIST", "INDEX_XINFO", "FOREIGN_KEYS", "FOREIGN_KEY_LIST", "FOREIGN_KEY_CHECK", "INTEGRITY_CHECK",
            "QUICK_CHECK", "SCHEMA_VERSION");

    private final SQLiteConnection connection;
    private final ReentrantLock lock = new ReentrantLock();
    private final Deque<Transaction> transactions = new ArrayDeque<>();
    private boolean rolledBack;
    private volatile boolean open = true;

    private static final class Transaction {
        final boolean migration;
        boolean successful, childFailed;
        Transaction(boolean migration) { this.migration = migration; }
    }

    HelperDatabase(Path file) {
        super(file == null ? ":memory:" : file.toString());
        SQLiteConfig config = new SQLiteConfig();
        config.enableLoadExtension(false);
        config.setSharedCache(false);
        config.setBusyTimeout(5000);
        config.setTempStore(SQLiteConfig.TempStore.MEMORY);
        config.setPragma(SQLiteConfig.Pragma.JDBC_GET_GENERATED_KEYS, "false");
        Properties properties = config.toProperties();
        // The pinned driver passes this flag through but does not list it in SQLiteOpenMode.
        properties.setProperty("open_mode", Integer.toString(config.getOpenModeFlags() | SQLITE_OPEN_NOFOLLOW));
        SQLiteConnection opened = null;
        try {
            opened = JDBC.createConnection("jdbc:sqlite:" + (file == null ? ":memory:" : file.toUri().toASCIIString()), properties);
            opened.setLimit(SQLiteLimits.SQLITE_LIMIT_ATTACHED, 0);
            opened.setLimit(SQLiteLimits.SQLITE_LIMIT_LENGTH, 16 * 1024 * 1024);
            opened.setLimit(SQLiteLimits.SQLITE_LIMIT_SQL_LENGTH, MAX_SQL_LENGTH);
            opened.getDatabase().exec("PRAGMA trusted_schema=OFF", false);
            opened.addCommitListener(new SQLiteCommitListener() {
                @Override public void onCommit() {}
                @Override public void onRollback() {
                    if (!transactions.isEmpty()) rolledBack = true;
                }
            });
        } catch (SQLException | RuntimeException | Error failure) {
            if (opened != null) closeConnection(opened, failure);
            if (failure instanceof SQLException sql) throw error(sql);
            if (failure instanceof RuntimeException runtime) throw runtime;
            throw (Error) failure;
        }
        connection = opened;
    }

    private static SQLiteException error(SQLException cause) {
        if ((cause.getErrorCode() & 0xff) == 19) {
            SQLiteConstraintException constraint = new SQLiteConstraintException("SQLite constraint failed");
            constraint.initCause(cause);
            return constraint;
        }
        return new SQLiteException("SQLite operation failed (" + cause.getErrorCode() + ")", cause);
    }

    private static void closeConnection(SQLiteConnection connection, Throwable failure) {
        suppress(failure, () -> {
            try { connection.close(); } catch (SQLException cleanup) { throw error(cleanup); }
        });
    }

    static void suppress(Throwable failure, Runnable cleanup) {
        try { cleanup.run(); } catch (RuntimeException | Error error) {
            if (error != failure) failure.addSuppressed(error);
        }
    }

    private interface Operation<T> { T run() throws SQLException; }
    private <T> T locked(Operation<T> operation) {
        lock.lock();
        try {
            requireOpen();
            if (rolledBack) throw new SQLiteException("SQLite has already rolled back this transaction");
            return operation.run();
        } catch (SQLException failure) {
            throw error(failure);
        } finally {
            lock.unlock();
        }
    }

    private void requireOpen() {
        if (!open) throw new IllegalStateException("Database is closed");
    }

    @Override public boolean isOpen() { return open; }
    @Override public void close() {
        lock.lock();
        try {
            if (!open) return;
            if (!transactions.isEmpty() && transactions.getLast().migration) {
                throw new IllegalStateException("Cannot close during database migration");
            }
            try {
                connection.close();
            } catch (SQLException failure) {
                throw error(failure);
            } finally {
                open = false;
                while (!transactions.isEmpty()) {
                    transactions.pop();
                    lock.unlock();
                }
                rolledBack = false;
            }
        } finally {
            lock.unlock();
        }
    }

    @Override public int getVersion() {
        try (Cursor cursor = rawQuery("PRAGMA user_version", null)) {
            if (!cursor.moveToFirst()) throw new SQLiteException("Cannot read SQLite user_version");
            return cursor.getInt(0);
        }
    }

    @Override public void setVersion(int version) { execSQL("PRAGMA user_version=" + version); }

    @Override public void setForeignKeyConstraintsEnabled(boolean enabled) {
        locked(() -> {
            if (!transactions.isEmpty()) throw new IllegalStateException("Cannot change foreign keys during a transaction");
            connection.getDatabase().exec("PRAGMA foreign_keys=" + (enabled ? "ON" : "OFF"), false);
            return null;
        });
    }

    @Override public boolean inTransaction() { return lock.isHeldByCurrentThread() && !transactions.isEmpty(); }

    @Override public void beginTransaction() { begin(false); }

    private void begin(boolean migration) {
        lock.lock();
        try {
            requireOpen();
            if (rolledBack || (!transactions.isEmpty() && (migration || transactions.peek().successful))) {
                throw new IllegalStateException("Cannot begin a transaction in the current state");
            }
            if (transactions.isEmpty()) {
                // Xerial's commit()/rollback() start a new transaction; keep transaction lifetime
                // aligned with the bridge lock instead and disable JDBC's implicit auto-commit.
                connection.getDatabase().exec("BEGIN IMMEDIATE", false);
                connection.getConnectionConfig().setAutoCommit(false);
            }
            transactions.push(new Transaction(migration));
        } catch (SQLException failure) {
            lock.unlock();
            throw error(failure);
        } catch (RuntimeException | Error failure) {
            lock.unlock();
            throw failure;
        }
    }

    private Transaction current(boolean migration) {
        if (!inTransaction() || transactions.peek().migration != migration) {
            throw new IllegalStateException("No matching transaction on this thread");
        }
        return transactions.peek();
    }

    @Override public void setTransactionSuccessful() {
        Transaction current = current(false);
        if (current.successful) throw new IllegalStateException("Transaction already marked successful");
        current.successful = true;
    }

    @Override public void endTransaction() { finish(false); }

    private void finish(boolean migration) {
        Transaction current = current(migration);
        transactions.pop();
        boolean commit = current.successful && !current.childFailed && !rolledBack;
        try {
            if (!transactions.isEmpty()) {
                if (!commit) transactions.peek().childFailed = true;
                return;
            }
            if (!rolledBack) connection.getDatabase().exec(commit ? "COMMIT" : "ROLLBACK", false);
            if (current.successful && !commit) throw new SQLiteException("SQLite transaction rolled back");
        } catch (SQLException failure) {
            // After a failed COMMIT (e.g. deferred constraint), closing also rolls back.
            open = false;
            closeConnection(connection, failure);
            throw error(failure);
        } finally {
            if (transactions.isEmpty()) {
                connection.getConnectionConfig().setAutoCommit(true);
                rolledBack = false;
            }
            lock.unlock();
        }
    }

    void migrate(Runnable migration) {
        begin(true);
        try {
            migration.run();
            current(true).successful = true;
        } catch (RuntimeException | Error failure) {
            while (!transactions.peek().migration) suppress(failure, this::endTransaction);
            suppress(failure, () -> finish(true));
            throw failure;
        }
        finish(true);
    }

    @Override public void execSQL(String sql) {
        List<String> statements = statements(sql);
        locked(() -> {
            for (String part : statements) {
                try (PreparedStatement statement = prepare(part, null)) { statement.execute(); }
            }
            return null;
        });
    }

    @Override public void execSQL(String sql, Object[] args) {
        String part = singleStatement(sql);
        locked(() -> {
            try (PreparedStatement statement = prepare(part, args)) { statement.execute(); }
            return null;
        });
    }

    private PreparedStatement prepare(String sql, Object[] args) throws SQLException {
        PreparedStatement statement = connection.prepareStatement(sql);
        try {
            int count = args == null ? 0 : args.length;
            if (statement.getParameterMetaData().getParameterCount() != count) {
                throw new IllegalArgumentException("Incorrect number of SQLite bind arguments");
            }
            for (int i = 0; i < count; i++) {
                Object value = args[i];
                if (value == null || value instanceof String || value instanceof byte[] || value instanceof Number) {
                    statement.setObject(i + 1, value);
                } else if (value instanceof Boolean flag) {
                    statement.setInt(i + 1, flag ? 1 : 0);
                } else {
                    throw new IllegalArgumentException("Unsupported SQLite bind value");
                }
            }
            return statement;
        } catch (SQLException | RuntimeException | Error failure) {
            try { statement.close(); } catch (SQLException cleanup) { failure.addSuppressed(cleanup); }
            throw failure;
        }
    }

    @Override public Cursor rawQuery(String sql, String[] args) {
        String part = singleStatement(sql);
        return locked(() -> {
            try (PreparedStatement statement = prepare(part, args); ResultSet rows = statement.executeQuery()) {
                return new HelperCursor(rows);
            }
        });
    }

    @Override public Cursor query(String table, String[] columns, String where, String[] args,
                                  String group, String having, String order) {
        return query(table, columns, where, args, group, having, order, null);
    }

    @Override public Cursor query(String table, String[] columns, String where, String[] args,
                                  String group, String having, String order, String limit) {
        String projection = columns == null || columns.length == 0 ? "*" : String.join(",", columns);
        return rawQuery("SELECT " + projection + " FROM " + table + clause(" WHERE ", where)
                + clause(" GROUP BY ", group) + clause(" HAVING ", having) + clause(" ORDER BY ", order)
                + clause(" LIMIT ", limit), args);
    }

    private static String clause(String prefix, String value) { return value == null || value.isBlank() ? "" : prefix + value; }
    private static String identifier(String value) { return '"' + value.replace("\"", "\"\"") + '"'; }

    @Override public long insert(String table, String nullColumn, ContentValues values) {
        try { return insertWithOnConflict(table, nullColumn, values, CONFLICT_NONE); }
        catch (SQLiteException failure) { return -1; }
    }
    @Override public long replace(String table, String nullColumn, ContentValues values) {
        try { return replaceOrThrow(table, nullColumn, values); }
        catch (SQLiteException failure) { return -1; }
    }
    @Override public long replaceOrThrow(String table, String nullColumn, ContentValues values) {
        return insertWithOnConflict(table, nullColumn, values, CONFLICT_REPLACE);
    }
    @Override public long insertWithOnConflict(String table, String nullColumn, ContentValues values, int conflict) {
        if (conflict < 0 || conflict >= CONFLICT.length) throw new IllegalArgumentException("Invalid SQLite conflict mode");
        List<String> columns = new ArrayList<>();
        List<Object> args = new ArrayList<>();
        if (values != null) for (var entry : values.valueSet()) {
            columns.add(identifier(entry.getKey()));
            args.add(entry.getValue());
        }
        String row = columns.isEmpty()
                ? nullColumn == null ? " DEFAULT VALUES" : " (" + identifier(nullColumn) + ") VALUES (NULL)"
                : " (" + String.join(",", columns) + ") VALUES (" + String.join(",", Collections.nCopies(args.size(), "?")) + ")";
        return locked(() -> {
            if (change("INSERT" + CONFLICT[conflict] + " INTO " + identifier(table) + row, args.toArray()) == 0) return -1L;
            try (Cursor cursor = rawQuery("SELECT last_insert_rowid()", null)) {
                if (!cursor.moveToFirst()) throw new SQLiteException("Cannot read SQLite row id");
                return cursor.getLong(0);
            }
        });
    }
    @Override public int delete(String table, String where, String[] args) {
        return change("DELETE FROM " + identifier(table) + clause(" WHERE ", where), args);
    }
    @Override public int update(String table, ContentValues values, String where, String[] args) {
        if (values == null || values.size() == 0) throw new IllegalArgumentException("Empty SQLite update");
        List<String> assignments = new ArrayList<>();
        List<Object> binds = new ArrayList<>();
        for (var entry : values.valueSet()) {
            assignments.add(identifier(entry.getKey()) + "=?");
            binds.add(entry.getValue());
        }
        if (args != null) Collections.addAll(binds, args);
        return change("UPDATE " + identifier(table) + " SET " + String.join(",", assignments) + clause(" WHERE ", where), binds.toArray());
    }

    private int change(String sql, Object[] args) {
        String part = singleStatement(sql);
        return locked(() -> {
            try (PreparedStatement statement = prepare(part, args)) { return statement.executeUpdate(); }
        });
    }

    private static String singleStatement(String sql) {
        List<String> result = statements(sql);
        if (result.size() != 1) throw new SQLiteException("Expected one SQLite statement");
        return result.get(0);
    }

    /** Only lex boundaries and leading keywords; SQLite still parses the statements. */
    private static List<String> statements(String sql) {
        Objects.requireNonNull(sql, "sql");
        if (sql.length() > MAX_SQL_LENGTH || sql.indexOf(0) >= 0) throw new SQLiteException("Invalid SQLite SQL length or NUL");
        List<String> result = new ArrayList<>();
        int start = -1;
        boolean pragma = false, create = false, trigger = false, bodyStatementEnded = false;
        for (int i = 0; i < sql.length();) {
            char ch = sql.charAt(i);
            if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' || ch == '\f' || ch == '\uFEFF') { i++; continue; }
            if (sql.startsWith("--", i)) {
                int end = sql.indexOf('\n', i + 2);
                i = end < 0 ? sql.length() : end + 1;
                continue;
            }
            if (sql.startsWith("/*", i)) {
                int end = sql.indexOf("*/", i + 2);
                i = end < 0 ? sql.length() : end + 2;
                continue;
            }
            if (ch == ';') {
                if (pragma) throw new SQLiteException("Expected a supported SQLite PRAGMA");
                if (trigger) bodyStatementEnded = true;
                else if (start >= 0) {
                    result.add(sql.substring(start, i));
                    start = -1;
                    create = false;
                }
                i++;
                continue;
            }
            int token = i++;
            if (ch == '\'' || ch == '"' || ch == '`' || ch == '[') {
                char end = ch == '[' ? ']' : ch;
                while (i < sql.length()) {
                    if (sql.charAt(i++) != end) continue;
                    if (end != ']' && i < sql.length() && sql.charAt(i) == end) i++;
                    else break;
                }
            } else if (word(ch)) {
                while (i < sql.length() && word(sql.charAt(i))) i++;
            }
            if (start < 0 || pragma || create || bodyStatementEnded) {
                String keyword = word(ch) ? sql.substring(token, i).toUpperCase(Locale.ROOT) : "";
                if (start < 0) {
                    // Deny ATTACH/DETACH, file VACUUM, JDBC backup/restore and SQL transaction control.
                    if (!COMMANDS.contains(keyword)) throw new SQLiteException("Unsupported SQLite command");
                    start = token;
                    pragma = keyword.equals("PRAGMA");
                    create = keyword.equals("CREATE");
                } else if (pragma) {
                    if (!PRAGMAS.contains(keyword)) throw new SQLiteException("Unsupported SQLite PRAGMA");
                    pragma = false;
                } else if (create && !keyword.equals("TEMP") && !keyword.equals("TEMPORARY")) {
                    trigger = keyword.equals("TRIGGER");
                    create = false;
                } else if (bodyStatementEnded) {
                    if (keyword.equals("END")) trigger = false;
                    bodyStatementEnded = false;
                }
            }
        }
        if (pragma) throw new SQLiteException("Expected a supported SQLite PRAGMA");
        if (start >= 0) result.add(sql.substring(start));
        if (result.isEmpty()) throw new SQLiteException("Expected a SQLite statement");
        return result;
    }

    private static boolean word(char ch) {
        return ch >= 0x80 || ch >= 'a' && ch <= 'z' || ch >= 'A' && ch <= 'Z' || ch >= '0' && ch <= '9' || ch == '_' || ch == '$';
    }
}
