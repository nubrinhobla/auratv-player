package com.auratv.kitkat;

import android.app.Activity;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.media.MediaPlayer;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import android.widget.Toast;
import android.widget.VideoView;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Map;

public class PlayerActivity extends Activity {
    public static final String HISTORY_PREFS = "auratv_kitkat_history";
    private VideoView videoView;
    private LinearLayout osdBar;
    private TextView titleView;
    private TextView timeView;
    private TextView hintView;
    private ProgressBar progressBar;
    private ArrayList<String> ids;
    private ArrayList<String> urls;
    private ArrayList<String> titles;
    private ArrayList<String> seriesIds;
    private boolean startFromBeginning = false;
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

    private final Runnable tickTask = new Runnable() {
        @Override public void run() {
            updateProgressUi();
            saveCurrentPosition();
            handler.postDelayed(this, 2000);
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        historyPrefs = getSharedPreferences(HISTORY_PREFS, MODE_PRIVATE);
        ids = getIntent().getStringArrayListExtra("ids");
        urls = getIntent().getStringArrayListExtra("urls");
        titles = getIntent().getStringArrayListExtra("titles");
        seriesIds = getIntent().getStringArrayListExtra("seriesIds");
        startFromBeginning = getIntent().getBooleanExtra("startFromBeginning", false);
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
        osdBar.setBackgroundResource(R.drawable.tv_panel_bg);
        osdBar.setPadding(32, 20, 32, 20);

        titleView = new TextView(this);
        titleView.setTextColor(Color.WHITE);
        titleView.setTextSize(19);
        osdBar.addView(titleView);

        progressBar = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        progressBar.setMax(1000);
        LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, 10);
        plp.topMargin = 10;
        plp.bottomMargin = 6;
        osdBar.addView(progressBar, plp);

        timeView = new TextView(this);
        timeView.setTextColor(Color.parseColor("#FF5AC8FA"));
        timeView.setTextSize(13);
        timeView.setText("Carregando...");
        osdBar.addView(timeView);

        hintView = new TextView(this);
        hintView.setTextColor(Color.parseColor("#B3E5E9F2"));
        hintView.setTextSize(12);
        hintView.setText("OK: Pausar/Play  •  ◀ / ▶: -10s / +10s  •  ▲ / ▼: Trocar Canal/Ep  •  Voltar: Ocultar/Sair");
        LinearLayout.LayoutParams hlp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        hlp.topMargin = 6;
        osdBar.addView(hintView, hlp);

        FrameLayout.LayoutParams olp = new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM);
        olp.setMargins(36, 0, 36, 26);
        root.addView(osdBar, olp);
        setContentView(root);

        videoView.setOnPreparedListener(new MediaPlayer.OnPreparedListener() {
            @Override public void onPrepared(MediaPlayer mp) {
                int duration = videoView.getDuration();
                if (!startFromBeginning && duration > 15000) {
                    String key = currentItemId();
                    int savedMs = historyPrefs.getInt("pos_" + key, 0);
                    boolean done = historyPrefs.getBoolean("done_" + key, false);
                    if (!done && savedMs >= 5000 && savedMs < duration - 5000) {
                        videoView.seekTo(savedMs);
                        Toast.makeText(
                                PlayerActivity.this,
                                "Retomando de " + formatMs(savedMs),
                                Toast.LENGTH_SHORT
                        ).show();
                    }
                }
                startFromBeginning = false;
                updateProgressUi();
            }
        });

        videoView.setOnErrorListener(new MediaPlayer.OnErrorListener() {
            @Override public boolean onError(MediaPlayer mp, int what, int extra) {
                Toast.makeText(PlayerActivity.this, "Erro ao reproduzir stream (" + what + ")", Toast.LENGTH_SHORT).show();
                return true;
            }
        });

        playAt(currentIndex);
        handler.postDelayed(tickTask, 2000);
    }

    private String currentItemId() {
        if (ids != null && currentIndex >= 0 && currentIndex < ids.size()) {
            return ids.get(currentIndex);
        }
        return String.valueOf(urls.get(currentIndex).hashCode());
    }

    private void updateProgressUi() {
        if (videoView == null) return;
        try {
            int pos = videoView.getCurrentPosition();
            int dur = videoView.getDuration();
            if (dur > 0) {
                progressBar.setVisibility(View.VISIBLE);
                progressBar.setProgress((int) ((pos * 1000L) / dur));
                timeView.setText(formatMs(pos) + " / " + formatMs(dur));
            } else {
                progressBar.setVisibility(View.GONE);
                timeView.setText("● AO VIVO");
            }
        } catch (Exception ignored) {}
    }

    private void saveCurrentPosition() {
        if (videoView == null || urls == null || urls.isEmpty()) return;
        try {
            String key = currentItemId();
            int pos = videoView.getCurrentPosition();
            int dur = videoView.getDuration();
            SharedPreferences.Editor ed = historyPrefs.edit();
            long now = System.currentTimeMillis();
            if (dur > 15000 && pos >= 3000) {
                boolean done = pos >= (int) (dur * 0.94);
                ed.putInt("pos_" + key, done ? dur : pos);
                ed.putInt("dur_" + key, dur);
                ed.putBoolean("done_" + key, done);
                ed.putLong("ts_" + key, now);
                if (seriesIds != null && currentIndex < seriesIds.size()) {
                    String sid = seriesIds.get(currentIndex);
                    if (sid != null && !sid.isEmpty()) {
                        ed.putLong("ts_ser_" + sid, now);
                        ed.putInt("pos_ser_" + sid, done ? dur : pos);
                        ed.putInt("dur_ser_" + sid, dur);
                        ed.putBoolean("done_ser_" + sid, done);
                        String epTitle = titles != null && currentIndex < titles.size() ? titles.get(currentIndex) : "";
                        ed.putString("ep_ser_" + sid, epTitle);
                    }
                }
                ed.apply();
            } else if (dur <= 0) {
                // Canal ao vivo: registra no histórico de canais
                ed.putLong("ts_" + key, now);
                ed.apply();
            }
        } catch (Exception ignored) {}
    }

    public static String formatMs(int ms) {
        if (ms <= 0) return "00:00";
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
        timeView.setText("Conectando...");
        videoView.stopPlayback();
        String rawUrl = urls.get(currentIndex);
        String resolvedUrl = XtreamM3uLoader.resolveStreamUrlIfNeeded(rawUrl);
        Uri streamUri = Uri.parse(resolvedUrl);
        if (Build.VERSION.SDK_INT >= 21) {
            Map<String, String> headers = new HashMap<>();
            headers.put("User-Agent", "VLC/3.0.20 LibVLC/3.0.20");
            videoView.setVideoURI(streamUri, headers);
        } else {
            videoView.setVideoURI(streamUri);
        }
        videoView.start();
        showOsd();
    }

    private void showOsd() {
        osdVisible = true;
        osdBar.setVisibility(View.VISIBLE);
        updateProgressUi();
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
            updateProgressUi();
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_DPAD_RIGHT) {
            videoView.seekTo(videoView.getCurrentPosition() + 10000);
            updateProgressUi();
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
        handler.removeCallbacks(tickTask);
        if (videoView != null) videoView.stopPlayback();
        super.onDestroy();
    }
}
