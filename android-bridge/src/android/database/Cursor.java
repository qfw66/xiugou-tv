package android.database;

import java.io.Closeable;

/**
 * Minimal android.database.Cursor stub for standard JVM environment.
 * 方法子集按 Android 标准 API 定义，供加固载荷（merge.ME 等）的配置读取路径使用。
 */
public interface Cursor extends Closeable {
    int FIELD_TYPE_NULL = 0;
    int FIELD_TYPE_INTEGER = 1;
    int FIELD_TYPE_FLOAT = 2;
    int FIELD_TYPE_STRING = 3;
    int FIELD_TYPE_BLOB = 4;

    int getCount();

    int getPosition();

    boolean moveToPosition(int position);

    boolean moveToFirst();

    boolean moveToLast();

    boolean moveToNext();

    boolean moveToPrevious();

    boolean isFirst();

    boolean isLast();

    boolean isAfterLast();

    boolean isBeforeFirst();

    boolean isClosed();

    int getColumnIndex(String columnName);

    int getColumnIndexOrThrow(String columnName);

    String getColumnName(int columnIndex);

    String[] getColumnNames();

    int getColumnCount();

    String getString(int columnIndex);

    short getShort(int columnIndex);

    int getInt(int columnIndex);

    long getLong(int columnIndex);

    float getFloat(int columnIndex);

    double getDouble(int columnIndex);

    byte[] getBlob(int columnIndex);


    default int getType(int columnIndex) {
        return FIELD_TYPE_NULL;
    }
    boolean isNull(int columnIndex);

    @Override
    void close();
}
