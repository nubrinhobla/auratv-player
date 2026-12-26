package com.nexotv.kitkat;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.Handler;
import android.os.Looper;
import android.util.LruCache;
import android.widget.ImageView;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.lang.ref.WeakReference;
import java.net.HttpURLConnection;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class ImageLoader {
    private static final LruCache<String, Bitmap> cache;
    // Menos concorrência de decode e prioridade baixa evitam que capas disputem CPU com o foco/controle.
    private static final ExecutorService pool = Executors.newFixedThreadPool(2);
    private static final Handler mainHandler = new Handler(Looper.getMainLooper());
    private static final Object requestLock = new Object();
    private static final Map<String, List<WeakReference<ImageView>>> inFlight = new HashMap<>();

    static {
        int maxKb = (int) (Runtime.getRuntime().maxMemory() / 1024);
        int cacheSize = Math.max(4096, maxKb / 8); // seguro para receptores 1GB/2GB
        cache = new LruCache<String, Bitmap>(cacheSize) {
            @Override
            protected int sizeOf(String key, Bitmap value) {
                return value.getByteCount() / 1024;
            }
        };
    }

    public static void load(final String url, final ImageView target, final int reqW, final int reqH) {
        if (target == null) return;
        if (url == null || url.trim().isEmpty()) {
            target.setTag(null);
            target.setImageBitmap(null);
            return;
        }

        final String cleanUrl = url.trim();
        // O tamanho faz parte da chave: um thumbnail não deve substituir o poster em cache.
        final String cacheKey = cleanUrl + "|" + Math.max(1, reqW) + "x" + Math.max(1, reqH);
        target.setTag(cacheKey);
        Bitmap cached = cache.get(cacheKey);
        if (cached != null && !cached.isRecycled()) {
            target.setImageBitmap(cached);
            return;
        }
        target.setImageBitmap(null);

        synchronized (requestLock) {
            List<WeakReference<ImageView>> waiting = inFlight.get(cacheKey);
            if (waiting != null) {
                waiting.add(new WeakReference<>(target));
                return;
            }
            waiting = new ArrayList<>();
            waiting.add(new WeakReference<>(target));
            inFlight.put(cacheKey, waiting);
        }

        pool.execute(new Runnable() {
            @Override
            public void run() {
                android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND);
                HttpURLConnection conn = null;
                Bitmap bmp = null;
                try {
                    conn = XtreamM3uLoader.openConnectionWithFallback(cleanUrl, 7000, 9000);
                    InputStream is = conn.getInputStream();
                    ByteArrayOutputStream bos = new ByteArrayOutputStream();
                    byte[] buf = new byte[8192];
                    int n;
                    int total = 0;
                    while ((n = is.read(buf)) > 0 && total < 2 * 1024 * 1024) {
                        bos.write(buf, 0, n);
                        total += n;
                    }
                    is.close();
                    byte[] data = bos.toByteArray();
                    if (data.length > 0) {
                        BitmapFactory.Options opts = new BitmapFactory.Options();
                        opts.inJustDecodeBounds = true;
                        BitmapFactory.decodeByteArray(data, 0, data.length, opts);
                        int sample = 1;
                        int targetW = Math.max(1, reqW);
                        int targetH = Math.max(1, reqH);
                        while (opts.outWidth / sample > targetW * 2 ||
                                opts.outHeight / sample > targetH * 2) {
                            sample *= 2;
                        }
                        opts.inJustDecodeBounds = false;
                        opts.inSampleSize = sample;
                        opts.inPreferredConfig = Bitmap.Config.RGB_565; // metade da RAM no KitKat!
                        bmp = BitmapFactory.decodeByteArray(data, 0, data.length, opts);
                        if (bmp != null) cache.put(cacheKey, bmp);
                    }
                } catch (Exception ignored) {
                } finally {
                    if (conn != null) conn.disconnect();
                }

                final Bitmap result = bmp;
                final List<WeakReference<ImageView>> targets;
                synchronized (requestLock) {
                    targets = inFlight.remove(cacheKey);
                }
                if (result != null && targets != null) {
                    mainHandler.post(new Runnable() {
                        @Override
                        public void run() {
                            for (WeakReference<ImageView> ref : targets) {
                                ImageView view = ref.get();
                                if (view != null && cacheKey.equals(view.getTag())) {
                                    view.setImageBitmap(result);
                                }
                            }
                        }
                    });
                }
            }
        });
    }
}
