package com.auratv.kitkat;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.Handler;
import android.os.Looper;
import android.util.LruCache;
import android.widget.ImageView;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class ImageLoader {
    private static final LruCache<String, Bitmap> cache;
    private static final ExecutorService pool = Executors.newFixedThreadPool(4);
    private static final Handler mainHandler = new Handler(Looper.getMainLooper());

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
        target.setTag(cleanUrl);
        Bitmap cached = cache.get(cleanUrl);
        if (cached != null && !cached.isRecycled()) {
            target.setImageBitmap(cached);
            return;
        }
        target.setImageBitmap(null);
        pool.execute(new Runnable() {
            @Override
            public void run() {
                try {
                    HttpURLConnection conn = XtreamM3uLoader.openConnectionWithFallback(cleanUrl, 7000, 9000);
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
                    conn.disconnect();
                    byte[] data = bos.toByteArray();
                    if (data.length == 0) return;

                    BitmapFactory.Options opts = new BitmapFactory.Options();
                    opts.inJustDecodeBounds = true;
                    BitmapFactory.decodeByteArray(data, 0, data.length, opts);
                    int sample = 1;
                    while (opts.outWidth / sample > reqW * 2 || opts.outHeight / sample > reqH * 2) {
                        sample *= 2;
                    }
                    opts.inJustDecodeBounds = false;
                    opts.inSampleSize = sample;
                    opts.inPreferredConfig = Bitmap.Config.RGB_565; // metade da RAM no KitKat!
                    final Bitmap bmp = BitmapFactory.decodeByteArray(data, 0, data.length, opts);
                    if (bmp != null) {
                        cache.put(cleanUrl, bmp);
                        mainHandler.post(new Runnable() {
                            @Override
                            public void run() {
                                if (cleanUrl.equals(target.getTag())) {
                                    target.setImageBitmap(bmp);
                                }
                            }
                        });
                    }
                } catch (Exception ignored) {}
            }
        });
    }
}
