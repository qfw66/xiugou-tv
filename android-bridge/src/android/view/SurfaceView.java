package android.view;

import android.content.Context;
import android.util.AttributeSet;

public class SurfaceView extends View {
    // The holder is stable, but no native surface is created and no callbacks are fired.
    private final SurfaceHolder holder = new SurfaceHolder() {
        private final Surface surface = new Surface();
        @Override public Surface getSurface() { return surface; }
        @Override public void setFormat(int format) {}
        @Override public void addCallback(Callback callback) {}
        @Override public void removeCallback(Callback callback) {}
    };

    public SurfaceView(Context context) { super(context); }
    public SurfaceView(Context context, AttributeSet attrs) { super(context, attrs); }
    public SurfaceView(Context context, AttributeSet attrs, int defStyleAttr) { super(context, attrs, defStyleAttr); }
    public SurfaceHolder getHolder() { return holder; }
    public void setZOrderOnTop(boolean onTop) {}
}
