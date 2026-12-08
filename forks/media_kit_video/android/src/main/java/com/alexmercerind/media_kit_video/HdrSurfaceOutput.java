package com.alexmercerind.media_kit_video;

import android.content.Context;
import android.graphics.PixelFormat;
import android.opengl.EGL14;
import android.opengl.EGLDisplay;
import android.os.Build;
import android.view.Display;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.WindowManager;
import java.lang.reflect.Method;
import java.util.HashMap;
import java.util.Map;
import io.flutter.plugin.platform.PlatformView;

/** A real SurfaceView keeps the 10-bit EGL swapchain out of Flutter's SDR texture. */
final class HdrSurfaceOutput implements PlatformView, SurfaceHolder.Callback {
    private SurfaceView view;
    private TextureUpdateCallback callback;
    private long wid;
    private int width = 1, height = 1;
    private final long id;
    private final float peak;
    private boolean disposed;

    static float supportedPeak(Context context) {
        if (Build.VERSION.SDK_INT < 28) return 0;
        try { if ((int) helper("hdrOutputVersion", new Class<?>[]{}) != 1) return 0; }
        catch (Throwable ignored) { return 0; }
        Display display = ((WindowManager) context.getSystemService(Context.WINDOW_SERVICE)).getDefaultDisplay();
        boolean pq = false;
        for (int type : display.getHdrCapabilities().getSupportedHdrTypes())
            if (type == Display.HdrCapabilities.HDR_TYPE_HDR10) pq = true;
        if (!pq) return 0;
        EGLDisplay egl = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
        int[] version = new int[2];
        if (!EGL14.eglInitialize(egl, version, 0, version, 1)) return 0;
        android.opengl.EGLConfig[] configs = new android.opengl.EGLConfig[1];
        int[] count = new int[1];
        int[] attrs = {EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT,
            EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
            EGL14.EGL_RED_SIZE, 10, EGL14.EGL_GREEN_SIZE, 10,
            EGL14.EGL_BLUE_SIZE, 10, EGL14.EGL_ALPHA_SIZE, 2, EGL14.EGL_NONE};
        if (!EGL14.eglChooseConfig(egl, attrs, 0, configs, 0, 1, count, 0) || count[0] == 0) return 0;
        String extensions = EGL14.eglQueryString(egl, EGL14.EGL_EXTENSIONS);
        // Do not terminate a display shared with Flutter or mpv.
        if (extensions == null || !extensions.contains("EGL_EXT_gl_colorspace_bt2020_pq")) return 0;
        float peak = display.getHdrCapabilities().getDesiredMaxLuminance();
        return peak > 203 && Float.isFinite(peak) ? peak : 0;
    }

    HdrSurfaceOutput(long handle, float peak) { id = handle; this.peak = peak; }

    void initialize(TextureUpdateCallback callback) {
        this.callback = callback;
        notifySurface();
    }

    void attach(Context context) {
        detach();
        view = new SurfaceView(context);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            view.getHolder().setFormat(PixelFormat.RGBA_1010102);
        }
        view.getHolder().setFixedSize(width, height);
        view.getHolder().addCallback(this);
    }

    void setSize(int width, int height) {
        this.width = Math.max(1, width); this.height = Math.max(1, height);
        if (view != null) view.getHolder().setFixedSize(this.width, this.height);
        notifySurface();
    }

    private void notifySurface() {
        if (callback != null && !disposed) callback.onTextureUpdate(id, wid, width, height);
    }

    private static Object helper(String method, Class<?>[] types, Object... args) {
        try {
            Class<?> cls = Class.forName("com.alexmercerind.mediakitandroidhelper.MediaKitAndroidHelper");
            Method fn = cls.getDeclaredMethod(method, types); fn.setAccessible(true);
            return fn.invoke(null, args);
        } catch (Exception e) { throw new IllegalStateException(e); }
    }

    @Override public void surfaceCreated(SurfaceHolder holder) {
        releaseReference();
        wid = (long) helper("newGlobalObjectRef", new Class<?>[]{Object.class}, holder.getSurface());
        notifySurface();
    }
    @Override public void surfaceChanged(SurfaceHolder holder, int format, int width, int height) { notifySurface(); }
    @Override public void surfaceDestroyed(SurfaceHolder holder) { releaseReference(); notifySurface(); }

    private void releaseReference() {
        if (wid == 0) return;
        long previous = wid; wid = 0;
        notifySurface();
        // Match the existing renderer's deferred JNI release while Dart clears wid.
        new android.os.Handler(android.os.Looper.getMainLooper()).postDelayed(() ->
            helper("deleteGlobalObjectRef", new Class<?>[]{long.class}, previous), 5000);
    }

    Map<String, Object> status() {
        Map<String, Object> status = new HashMap<>();
        status.put("nativeSurface", true);
        boolean attached = view != null
            && (Build.VERSION.SDK_INT < Build.VERSION_CODES.KITKAT || view.isAttachedToWindow())
            && wid != 0;
        status.put("attachedToWindow", attached);
        status.put("headroom", peak / 203.0);
        status.put("floatingPoint", false);
        status.put("tenBit", true);
        status.put("eglPqRequired", true);
        // mpv's EGL context exports the actual swapchain dataspace through its
        // native window. Do not mistake display capability for HDR activation.
        int dataspace = 0;
        if (view != null && wid != 0) {
            try { dataspace = (int) helper("getSurfaceDataSpace", new Class<?>[]{Object.class}, view.getHolder().getSurface()); }
            catch (RuntimeException ignored) { }
        }
        status.put("dataspace", dataspace);
        status.put("hdrSignalled", dataspace == 0x09c60000); // ADATASPACE_BT2020_PQ
        status.put("renderer", "mpv / SurfaceView 10-bit PQ");
        return status;
    }
    @Override public View getView() { return view; }
    void detach() {
        if (view != null) view.getHolder().removeCallback(this);
        releaseReference(); view = null;
    }
    @Override public void dispose() { detach(); disposed = true; callback = null; }
}
