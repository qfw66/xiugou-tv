package android.database.sqlite;

import android.database.Cursor;

import java.sql.ResultSet;
import java.sql.ResultSetMetaData;
import java.sql.SQLException;
import java.util.ArrayList;
import java.util.List;

/** Bounded snapshot that supports navigation after the JDBC statement closes. */
final class HelperCursor implements Cursor {
    private static final int MAX_ROWS = 65_536;
    private static final long MAX_BYTES = 32L * 1024 * 1024;
    private final String[] columns;
    private final List<Object[]> rows = new ArrayList<>();
    private int position = -1;
    private boolean closed;

    HelperCursor(ResultSet result) throws SQLException {
        ResultSetMetaData metadata = result.getMetaData();
        columns = new String[metadata.getColumnCount()];
        for (int i = 0; i < columns.length; i++) columns[i] = metadata.getColumnLabel(i + 1);
        long bytes = 0;
        while (result.next()) {
            if (rows.size() == MAX_ROWS) throw tooLarge();
            Object[] row = new Object[columns.length];
            bytes += 32;
            for (int i = 0; i < row.length; i++) {
                Object value = row[i] = result.getObject(i + 1);
                bytes += 24L + (value instanceof byte[] b ? b.length : value instanceof String s ? 2L * s.length() : 0);
                if (bytes > MAX_BYTES) throw tooLarge();
            }
            rows.add(row);
        }
    }

    private static SQLiteException tooLarge() { return new SQLiteException("SQLite result is too large; use pagination"); }

    @Override public int getCount() { requireOpen(); return rows.size(); }
    @Override public int getPosition() { return position; }
    @Override public boolean moveToPosition(int target) {
        int count = getCount();
        position = Math.max(-1, Math.min(count, target));
        return position >= 0 && position < count;
    }
    @Override public boolean moveToFirst() { return moveToPosition(0); }
    @Override public boolean moveToLast() { return moveToPosition(getCount() - 1); }
    @Override public boolean moveToNext() { return moveToPosition(position + 1); }
    @Override public boolean moveToPrevious() { return moveToPosition(position - 1); }
    @Override public boolean isFirst() { return getCount() != 0 && position == 0; }
    @Override public boolean isLast() { return getCount() != 0 && position == rows.size() - 1; }
    @Override public boolean isAfterLast() { return getCount() == 0 || position >= rows.size(); }
    @Override public boolean isBeforeFirst() { return getCount() == 0 || position < 0; }
    @Override public boolean isClosed() { return closed; }

    @Override public int getColumnIndex(String name) {
        if (name == null) return -1;
        int dot = name.lastIndexOf('.');
        if (dot >= 0) name = name.substring(dot + 1);
        for (int i = 0; i < columns.length; i++) if (columns[i].equalsIgnoreCase(name)) return i;
        return -1;
    }
    @Override public int getColumnIndexOrThrow(String name) {
        int index = getColumnIndex(name);
        if (index < 0) throw new IllegalArgumentException("No such column: " + name);
        return index;
    }
    @Override public String getColumnName(int index) { return columns[index]; }
    @Override public String[] getColumnNames() { return columns.clone(); }
    @Override public int getColumnCount() { return columns.length; }

    private void requireOpen() {
        if (closed) throw new IllegalStateException("Cursor is closed");
    }
    private Object value(int index) {
        requireOpen();
        if (position < 0 || position >= rows.size()) throw new IndexOutOfBoundsException("No row at " + position);
        return rows.get(position)[index];
    }
    @Override public int getType(int index) {
        Object value = value(index);
        if (value == null) return FIELD_TYPE_NULL;
        if (value instanceof byte[]) return FIELD_TYPE_BLOB;
        if (value instanceof Double || value instanceof Float) return FIELD_TYPE_FLOAT;
        if (value instanceof Number) return FIELD_TYPE_INTEGER;
        return FIELD_TYPE_STRING;
    }
    @Override public String getString(int index) {
        Object value = value(index);
        if (value instanceof byte[]) throw new SQLiteException("Cannot read a BLOB as text");
        return value == null ? null : value.toString();
    }
    @Override public short getShort(int index) { return (short) getLong(index); }
    @Override public int getInt(int index) { return (int) getLong(index); }
    @Override public long getLong(int index) {
        Object value = value(index);
        return value == null ? 0 : value instanceof Number number ? number.longValue() : Long.parseLong(value.toString());
    }
    @Override public float getFloat(int index) { return (float) getDouble(index); }
    @Override public double getDouble(int index) {
        Object value = value(index);
        return value == null ? 0 : value instanceof Number number ? number.doubleValue() : Double.parseDouble(value.toString());
    }
    @Override public byte[] getBlob(int index) {
        byte[] bytes = (byte[]) value(index);
        return bytes == null ? null : bytes.clone();
    }
    @Override public boolean isNull(int index) { return value(index) == null; }
    @Override public void close() {
        closed = true;
        rows.clear();
    }
}
