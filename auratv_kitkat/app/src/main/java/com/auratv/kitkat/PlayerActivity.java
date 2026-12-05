package com.auratv.kitkat;

import android.app.Activity;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.media.MediaPlayer;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;
import android.widget.VideoView;
import java.util.ArrayList;

public class PlayerActivity extends Activity {
    private static final String HISTORY_PREFS = "auratv_kitkat_history";
    private VideoView videoView;
    private LinearLayout osdBar;
    private TextView titleView;
    private TextView hintView;
    private ArrayList<String> urls;
    private ArrayList<String> titles;
    private int currentIndex = 0;
    private boolean osdVisible = true;
    private SharedPreferences historyPrefs;
    private final Handler handler = new Handler();

    private final Runnable hideOsd = new Runnable() {
        @Override public void run() {
            osdVisible = false;
            osdBar.setVisibility(View.GONE);
        }
    };

    private final Runnable saveProgressTask = new Runnable() {
        @Override public void run() {
            saveCurrentPosition();
            handler.postDelayed(this, 5000);
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        historyPrefs = getSharedPreferences(HISTORY_PREFS, MODE_PRIVATE);
        urls = getIntent().getStringArrayListExtra("urls");
        titles = getIntent().getStringArrayListExtra("titles");
        currentIndex = getIntent().getIntExtra("index", 0);
        if (urls == null || urls.isEmpty()) { finish(); return; }

        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);

        videoView = new VideoView(this);
        FrameLayout.LayoutParams vlp = new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT, Gravity.CENTER);
        root.addView(videoView, vlp);

        osdBar = new LinearLayout(this);
        osdBar.setOrientation(LinearLayout.VERTICAL);
        osdBar.setBackgroundColor(Color.parseColor("#CC0D0F15"));
        osdBar.setPadding(36, 20, 36, 20);

        titleView = new TextView(this);
        titleView.setTextColor(Color.WHITE);
        titleView.setTextSize(20);
        osdBar.addView(titleView);

        hintView = new TextView(this);
        hintView.setTextColor(Color.parseColor("#B3E5E9F2"));
        hintView.setTextSize(13);
        hintView.setText("OK: Pausar/Play  •  ◀ / ▶: -10s / +10s  •  ▲ / ▼: Trocar Canal/Ep  •  Voltar: Ocultar/Sair");
        osdBar.addView(hintView);

        FrameLayout.LayoutParams olp = new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM);
        root.addView(osdBar, olp);
        setContentView(root);

        videoView.setOnPreparedListener(new MediaPlayer.OnPreparedListener() {
            @Override public void onPrepared(MediaPlayer mp) {
                int duration = videoView.getDuration();
                if (duration > 15000) {
                    String key = currentKey();
                    int savedMs = historyPrefs.getInt("pos_" + key, 0);
                    if (savedMs >= 5000 && savedMs < duration - 5000) {
                        videoView.seekTo(savedMs);
                        Toast.makeText(
                                PlayerActivity.this,
                                "Retomando de " + formatMs(savedMs),
                                Toast.LENGTH_SHORT
                        ).show();
                    }
                }
            }
        });

        videoView.setOnErrorListener(new MediaPlayer.OnErrorListener() {
            @Override public boolean onError(MediaPlayer mp, int what, int extra) {
                Toast.makeText(PlayerActivity.this, "Erro ao reproduzir stream (" + what + ")", Toast.LENGTH_SHORT).show();
                return true;
            }
        });

        playAt(currentIndex);
        handler.postDelayed(saveProgressTask, 5000);
    }

    private String currentKey() {
        if (urls == null || currentIndex < 0 || currentIndex >= urls.size()) return "";
        return String.valueOf(urls.get(currentIndex).hashCode());
    }

    private void saveCurrentPosition() {
        if (videoView == null || urls == null || urls.isEmpty()) return;
        try {
            int pos = videoView.getCurrentPosition();
            int dur = videoView.getDuration();
            if (dur > 15000 && pos >= 3000) {
                String key = currentKey();
                SharedPreferences.Editor ed = historyPrefs.edit();
                if (pos >= (int) (dur * 0.94)) {
                    ed.putInt("pos_" + key, 0);
                    ed.putBoolean("done_" + key, true);
                } else {
                    ed.putInt("pos_" + key, pos);
                    ed.putBoolean("done_" + key, false);
                }
                ed.putInt("dur_" + key, dur);
                ed.putLong("ts_" + key, System.currentTimeMillis());
                ed.apply();
            }
        } catch (Exception ignored) {}
    }

    private static String formatMs(int ms) {
        int sec = ms / 1000;
        int h = sec / 3600;
        int m = (sec % 3600) / 60;
        int s = sec % 60;
        if (h > 0) return String.format("%d:%02d:%02d", h, m, s);
        return String.format("%02d:%02d", m, s);
    }

    private void playAt(int idx) {
        if (urls.isEmpty()) return;
        saveCurrentPosition();
        currentIndex = (idx % urls.size() + urls.size()) % urls.size();
        titleView.setText(titles != null && currentIndex < titles.size() ? titles.get(currentIndex) : "AuraTV");
        videoView.stopPlayback();
        videoView.setVideoURI(Uri.parse(urls.get(currentIndex)));
        videoView.start();
        showOsd();
    }

    private void showOsd() {
        osdVisible = true;
        osdBar.setVisibility(View.VISIBLE);
        handler.removeCallbacks(hideOsd);
        handler.postDelayed(hideOsd, 5000);
    }

    @Override
    public boolean onKeyDown(int keyCode, KeyEvent event) {
        if (keyCode == KeyEvent.KEYCODE_BACK) {
            if (osdVisible) {
                osdVisible = false;
                osdBar.setVisibility(View.GONE);
                return true;
            }
            saveCurrentPosition();
            finish();
            return true;
        }
        showOsd();
        if (keyCode == KeyEvent.KEYCODE_DPAD_CENTER || keyCode == KeyEvent.KEYCODE_ENTER || keyCode == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE) {
            if (videoView.isPlaying()) {
                saveCurrentPosition();
                videoView.pause();
            } else {
                videoView.start();
            }
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT) {
            videoView.seekTo(Math.max(0, videoView.getCurrentPosition() - 10000));
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_DPAD_RIGHT) {
            videoView.seekTo(videoView.getCurrentPosition() + 10000);
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_DPAD_UP || keyCode == KeyEvent.KEYCODE_CHANNEL_UP) {
            if (urls.size() > 1) playAt(currentIndex + 1);
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_DPAD_DOWN || keyCode == KeyEvent.KEYCODE_CHANNEL_DOWN) {
            if (urls.size() > 1) playAt(currentIndex - 1);
            return true;
        }
        return super.onKeyDown(keyCode, event);
    }

    @Override
    protected void onPause() {
        saveCurrentPosition();
        super.onPause();
    }

    @Override
    protected void onDestroy() {
        saveCurrentPosition();
        handler.removeCallbacks(hideOsd);
        handler.removeCallbacks(saveProgressTask);
        if (videoView != null) videoView.stopPlayback();
        super.onDestroy();
    }
}
