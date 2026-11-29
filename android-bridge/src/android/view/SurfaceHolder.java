package android.view;

public interface SurfaceHolder {
    interface Callback {
        void surfaceCreated(SurfaceHolder holder);
        void surfaceChanged(SurfaceHolder holder, int format, int width, int height);
        void surfaceDestroyed(SurfaceHolder holder);
    }

    Surface getSurface();
    void addCallback(Callback callback);
    void removeCallback(Callback callback);
    void setFormat(int format);
}
