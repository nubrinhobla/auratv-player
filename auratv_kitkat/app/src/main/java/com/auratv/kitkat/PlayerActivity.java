package com.auratv.kitkat;

import android.app.Activity;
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
    private VideoView videoView;
    private LinearLayout osdBar;
    private TextView titleView;
    private TextView hintView;
    private ArrayList<String> urls;
    private ArrayList<String> titles;
    private int currentIndex = 0;
    private boolean osdVisible = true;
    private final Handler handler = new Handler();
    private final Runnable hideOsd = new Runnable() {
        @Override public void run() {
            osdVisible = false;
            osdBar.setVisibility(View.GONE);
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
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
        hintView.setText("OK: Pausar/Play  •  ◀ / ▶: -10s / +10s  •  ▲ / ▼: Trocar Canal  •  Voltar: Ocultar/Sair");
        osdBar.addView(hintView);

        FrameLayout.LayoutParams olp = new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM);
        root.addView(osdBar, olp);
        setContentView(root);

        videoView.setOnErrorListener(new MediaPlayer.OnErrorListener() {
            @Override public boolean onError(MediaPlayer mp, int what, int extra) {
                Toast.makeText(PlayerActivity.this, "Erro ao reproduzir stream (" + what + ")", Toast.LENGTH_SHORT).show();
                return true;
            }
        });

        playAt(currentIndex);
    }

    private void playAt(int idx) {
        if (urls.isEmpty()) return;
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
            finish();
            return true;
        }
        showOsd();
        if (keyCode == KeyEvent.KEYCODE_DPAD_CENTER || keyCode == KeyEvent.KEYCODE_ENTER || keyCode == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE) {
            if (videoView.isPlaying()) videoView.pause(); else videoView.start();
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
    protected void onDestroy() {
        handler.removeCallbacks(hideOsd);
        if (videoView != null) videoView.stopPlayback();
        super.onDestroy();
    }
}
