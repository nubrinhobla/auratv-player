package com.auratv.kitkat;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.DialogInterface;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.graphics.Typeface;
import android.media.MediaPlayer;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.AdapterView;
import android.widget.BaseAdapter;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.ProgressBar;
import android.widget.SeekBar;
import android.widget.TextView;
import android.widget.Toast;
import android.widget.VideoView;
import com.google.android.exoplayer2.C;
import com.google.android.exoplayer2.ExoPlayer;
import com.google.android.exoplayer2.MediaItem;
import com.google.android.exoplayer2.PlaybackException;
import com.google.android.exoplayer2.Player;
import com.google.android.exoplayer2.SimpleExoPlayer;
import com.google.android.exoplayer2.source.DefaultMediaSourceFactory;
import com.google.android.exoplayer2.ui.PlayerView;
import com.google.android.exoplayer2.upstream.DefaultHttpDataSource;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

public class PlayerActivity extends Activity {
    public static final String HISTORY_PREFS = "auratv_kitkat_history";
    private static final String MAIN_PREFS = "auratv_kitkat_prefs";

    private VideoView videoView;
    private MediaPlayer activeMediaPlayer;
    private PlayerView livePlayerView;
    private SimpleExoPlayer livePlayer;
    private DefaultHttpDataSource.Factory liveDataSourceFactory;
    private FrameLayout videoHost;
    private LinearLayout topBar;
    private LinearLayout bottomDock;
    private LinearLayout zappingDrawer;
    private ListView zappingListView;
    private ProgressBar loadingSpinner;

    private TextView titleView;
    private TextView badgeView;
    private TextView resView;
    private TextView clockView;
    private TextView posTimeView;
    private TextView durTimeView;
    private SeekBar progressBar;
    private boolean isUserSeeking = false;

    private Button btnPlayPause;
    private Button btnAspect;
    private Button btnFav;

    private ArrayList<String> ids;
    private ArrayList<String> urls;
    private ArrayList<String> titles;
    private ArrayList<String> seriesIds;
    private ArrayList<String> contentTypes;
    private boolean usingLivePlayer = false;
    private boolean resumeLiveAfterPause = false;
    private int liveRetryAttempt = 0;
    private int livePlayGeneration = 0;
    private long lastLivePositionMs = C.TIME_UNSET;
    private int stalledLiveTicks = 0;
    private final Runnable liveWatchdog = new Runnable() {
        @Override public void run() {
            if (usingLivePlayer && livePlayer != null && livePlayer.getPlayWhenReady() &&
                    livePlayer.getPlaybackState() == Player.STATE_READY) {
                long position = livePlayer.getCurrentPosition();
                if (lastLivePositionMs != C.TIME_UNSET && position == lastLivePositionMs) {
                    stalledLiveTicks++;
                    if (stalledLiveTicks >= 3) {
                        recoverLiveStream("A transmissão parou de avançar");
                    }
                } else {
                    stalledLiveTicks = 0;
                    lastLivePositionMs = position;
                }
            } else {
                stalledLiveTicks = 0;
                lastLivePositionMs = C.TIME_UNSET;
            }
            handler.postDelayed(this, 5000);
        }
    };
    private boolean startFromBeginning = false;
    private int currentIndex = 0;
    private boolean osdVisible = true;
    private boolean zappingVisible = false;
    private boolean stretchFill = false;

    private SharedPreferences historyPrefs;
    private SharedPreferences mainPrefs;
    private final Set<String> favoriteIds = new HashSet<>();
    private final Handler handler = new Handler();

    private final Runnable hideOsd = new Runnable() {
        @Override public void run() {
            if (!zappingVisible) {
                osdVisible = false;
                topBar.setVisibility(View.GONE);
                bottomDock.setVisibility(View.GONE);
            }
        }
    };

    private final Runnable tickTask = new Runnable() {
        @Override public void run() {
            updateProgressUi();
            if (clockView != null) {
                clockView.setText(new SimpleDateFormat("HH:mm", Locale.getDefault()).format(new Date()));
            }
            saveCurrentPosition();
            handler.postDelayed(this, 1500);
        }
    };

    private int dp(int v) {
        return (int) (v * getResources().getDisplayMetrics().density + 0.5f);
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        historyPrefs = getSharedPreferences(HISTORY_PREFS, MODE_PRIVATE);
        mainPrefs = getSharedPreferences(MAIN_PREFS, MODE_PRIVATE);
        stretchFill = mainPrefs.getBoolean("stretch_fill", false);
        loadFavorites();

        ids = getIntent().getStringArrayListExtra("ids");
        urls = getIntent().getStringArrayListExtra("urls");
        titles = getIntent().getStringArrayListExtra("titles");
        seriesIds = getIntent().getStringArrayListExtra("seriesIds");
        contentTypes = getIntent().getStringArrayListExtra("contentTypes");
        startFromBeginning = getIntent().getBooleanExtra("startFromBeginning", false);
        currentIndex = getIntent().getIntExtra("index", 0);
        if (urls == null || urls.isEmpty()) { finish(); return; }

        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);

        videoHost = new FrameLayout(this);
        videoHost.setBackgroundColor(Color.BLACK);
        videoView = new VideoView(this);
        videoHost.addView(videoView, makeVideoLayoutParams());
        root.addView(videoHost, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        // Spinner central durante carregamento/buffering
        loadingSpinner = new ProgressBar(this);
        FrameLayout.LayoutParams slp = new FrameLayout.LayoutParams(dp(48), dp(48), Gravity.CENTER);
        root.addView(loadingSpinner, slp);

        livePlayerView = new PlayerView(this);
        livePlayerView.setUseController(false);
        livePlayerView.setVisibility(View.GONE);
        videoHost.addView(livePlayerView, makeVideoLayoutParams());
        liveDataSourceFactory = new DefaultHttpDataSource.Factory()
                .setUserAgent("AuraTV/3.0 AndroidTV")
                .setAllowCrossProtocolRedirects(true)
                .setConnectTimeoutMs(15000)
                .setReadTimeoutMs(30000);
        livePlayer = new SimpleExoPlayer.Builder(this)
                .setMediaSourceFactory(new DefaultMediaSourceFactory(liveDataSourceFactory))
                .build();
        livePlayerView.setPlayer(livePlayer);
        livePlayer.addListener(new Player.Listener() {
            @Override public void onPlaybackStateChanged(int playbackState) {
                if (!usingLivePlayer) return;
                loadingSpinner.setVisibility(playbackState == Player.STATE_BUFFERING ? View.VISIBLE : View.GONE);
                if (playbackState == Player.STATE_READY) {
                    liveRetryAttempt = 0;
                    updateProgressUi();
                }
                updatePlayPauseLabel();
            }

            @Override public void onPlayerError(PlaybackException error) {
                if (usingLivePlayer) recoverLiveStream("Reconectando transmissão ao vivo");
            }

            @Override public void onIsPlayingChanged(boolean isPlaying) {
                updatePlayPauseLabel();
            }
        });
        handler.postDelayed(liveWatchdog, 5000);

        // --- TOP GLASS BAR (Estilo Apple TV+ / CinemaPlayer) ---
        topBar = new LinearLayout(this);
        topBar.setOrientation(LinearLayout.HORIZONTAL);
        topBar.setGravity(Gravity.CENTER_VERTICAL);
        topBar.setBackgroundResource(R.drawable.tv_panel_bg);
        topBar.setPadding(dp(16), dp(12), dp(16), dp(12));

        Button btnBack = makeOsdButton("◀ Voltar", new View.OnClickListener() {
            @Override public void onClick(View v) { saveCurrentPosition(); finish(); }
        });
        topBar.addView(btnBack);

        badgeView = new TextView(this);
        badgeView.setText("● AO VIVO");
        badgeView.setTextColor(Color.WHITE);
        badgeView.setTextSize(11);
        badgeView.setTypeface(null, Typeface.BOLD);
        badgeView.setBackgroundColor(Color.parseColor("#FFE50914"));
        badgeView.setPadding(dp(8), dp(4), dp(8), dp(4));
        LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        blp.leftMargin = dp(12);
        topBar.addView(badgeView, blp);

        titleView = new TextView(this);
        titleView.setTextColor(Color.WHITE);
        titleView.setTextSize(17);
        titleView.setTypeface(null, Typeface.BOLD);
        titleView.setSingleLine(true);
        titleView.setEllipsize(TextUtils.TruncateAt.END);
        LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        tlp.leftMargin = dp(12);
        tlp.rightMargin = dp(12);
        topBar.addView(titleView, tlp);

        resView = new TextView(this);
        resView.setTextColor(Color.parseColor("#FF5AC8FA"));
        resView.setTextSize(12);
        resView.setTypeface(null, Typeface.BOLD);
        resView.setPadding(dp(8), 0, dp(10), 0);
        topBar.addView(resView);

        clockView = new TextView(this);
        clockView.setTextColor(Color.WHITE);
        clockView.setTextSize(14);
        clockView.setTypeface(null, Typeface.BOLD);
        clockView.setText(new SimpleDateFormat("HH:mm", Locale.getDefault()).format(new Date()));
        topBar.addView(clockView);

        FrameLayout.LayoutParams topLp = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP);
        topLp.setMargins(dp(28), dp(18), dp(28), 0);
        root.addView(topBar, topLp);

        // --- BOTTOM CINEMA OSD DOCK ---
        bottomDock = new LinearLayout(this);
        bottomDock.setOrientation(LinearLayout.VERTICAL);
        bottomDock.setBackgroundResource(R.drawable.tv_panel_bg);
        bottomDock.setPadding(dp(18), dp(14), dp(18), dp(14));

        // Linha de tempo + barra de progresso
        LinearLayout timeRow = new LinearLayout(this);
        timeRow.setOrientation(LinearLayout.HORIZONTAL);
        timeRow.setGravity(Gravity.CENTER_VERTICAL);

        posTimeView = new TextView(this);
        posTimeView.setText("00:00");
        posTimeView.setTextColor(Color.WHITE);
        posTimeView.setTextSize(12);
        posTimeView.setTypeface(null, Typeface.BOLD);
        timeRow.addView(posTimeView);

        progressBar = new SeekBar(this);
        progressBar.setMax(1000);
        progressBar.setFocusable(true);
        progressBar.setOnKeyListener(new View.OnKeyListener() {
            @Override public boolean onKey(View view, int keyCode, KeyEvent event) {
                if (event.getAction() != KeyEvent.ACTION_DOWN) return false;
                if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT) {
                    seekBy(-5 * 60 * 1000);
                    return true;
                }
                if (keyCode == KeyEvent.KEYCODE_DPAD_RIGHT) {
                    seekBy(5 * 60 * 1000);
                    return true;
                }
                return false;
            }
        });
        progressBar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override public void onProgressChanged(SeekBar bar, int progress, boolean fromUser) {
                if (fromUser && videoView != null) {
                    int duration = getCurrentDurationMs();
                    if (duration > 0) {
                        posTimeView.setText(formatMs((int) ((duration * (long) progress) / 1000L)));
                    }
                }
            }
            @Override public void onStartTrackingTouch(SeekBar bar) { isUserSeeking = true; }
            @Override public void onStopTrackingTouch(SeekBar bar) {
                isUserSeeking = false;
                int duration = getCurrentDurationMs();
                if (duration > 0) {
                    seekToMs((int) ((duration * (long) bar.getProgress()) / 1000L));
                    updateProgressUi();
                    scheduleHideOsd();
                }
            }
        });
        LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(0, dp(8), 1f);
        plp.leftMargin = dp(12);
        plp.rightMargin = dp(12);
        timeRow.addView(progressBar, plp);

        durTimeView = new TextView(this);
        durTimeView.setText("--:--");
        durTimeView.setTextColor(Color.parseColor("#B3E5E9F2"));
        durTimeView.setTextSize(12);
        durTimeView.setTypeface(null, Typeface.BOLD);
        timeRow.addView(durTimeView);
        bottomDock.addView(timeRow);

        // Linha de botões interativos 100% controle remoto
        LinearLayout btnRow = new LinearLayout(this);
        btnRow.setOrientation(LinearLayout.HORIZONTAL);
        btnRow.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams rowLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        rowLp.topMargin = dp(12);

        if (urls.size() > 1) {
            btnRow.addView(makeOsdButton("⏮", new View.OnClickListener() {
                @Override public void onClick(View v) { playAt(currentIndex - 1); }
            }));
        }
        btnRow.addView(makeOsdButton(isCurrentLive() ? "⏪ -10s" : "⏪ -5m", new View.OnClickListener() {
            @Override public void onClick(View v) { seekBy(isCurrentLive() ? -10000 : -5 * 60 * 1000); }
        }));
        btnPlayPause = makeOsdButton("⏸ Pausar", new View.OnClickListener() {
            @Override public void onClick(View v) { togglePlayPause(); }
        });
        btnRow.addView(btnPlayPause);
        btnRow.addView(makeOsdButton(isCurrentLive() ? "⏩ +10s" : "⏩ +5m", new View.OnClickListener() {
            @Override public void onClick(View v) { seekBy(isCurrentLive() ? 10000 : 5 * 60 * 1000); }
        }));
        if (urls.size() > 1) {
            btnRow.addView(makeOsdButton("⏭", new View.OnClickListener() {
                @Override public void onClick(View v) { playAt(currentIndex + 1); }
            }));
        }

        View flex = new View(this);
        btnRow.addView(flex, new LinearLayout.LayoutParams(0, 1, 1f));

        btnRow.addView(makeOsdButton("🔊 Áudio", new View.OnClickListener() {
            @Override public void onClick(View v) { showTrackPicker(MediaPlayer.TrackInfo.MEDIA_TRACK_TYPE_AUDIO, "Faixas de Áudio"); }
        }));
        btnRow.addView(makeOsdButton("💬 Legenda", new View.OnClickListener() {
            @Override public void onClick(View v) { showTrackPicker(MediaPlayer.TrackInfo.MEDIA_TRACK_TYPE_TIMEDTEXT, "Legendas"); }
        }));
        btnAspect = makeOsdButton(stretchFill ? "📐 Preencher" : "📐 Ajustar", new View.OnClickListener() {
            @Override public void onClick(View v) {
                stretchFill = !stretchFill;
                mainPrefs.edit().putBoolean("stretch_fill", stretchFill).apply();
                btnAspect.setText(stretchFill ? "📐 Preencher" : "📐 Ajustar");
                videoView.setLayoutParams(makeVideoLayoutParams());
                livePlayerView.setLayoutParams(makeVideoLayoutParams());
                showOsd(false);
            }
        });
        btnRow.addView(btnAspect);

        btnFav = makeOsdButton("♡", new View.OnClickListener() {
            @Override public void onClick(View v) {
                toggleFavoriteCurrent();
                showOsd(false);
            }
        });
        btnRow.addView(btnFav);

        if (urls.size() > 1) {
            btnRow.addView(makeOsdButton("📺 Lista", new View.OnClickListener() {
                @Override public void onClick(View v) { toggleZappingDrawer(); }
            }));
        }

        bottomDock.addView(btnRow, rowLp);

        FrameLayout.LayoutParams botLp = new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM);
        botLp.setMargins(dp(28), 0, dp(28), dp(20));
        root.addView(bottomDock, botLp);

        // --- ZAPPING DRAWER LATERAL (troca rápida de canal/episódio sobre o vídeo) ---
        zappingDrawer = new LinearLayout(this);
        zappingDrawer.setOrientation(LinearLayout.VERTICAL);
        zappingDrawer.setBackgroundResource(R.drawable.tv_panel_bg);
        zappingDrawer.setPadding(dp(12), dp(14), dp(12), dp(14));
        zappingDrawer.setVisibility(View.GONE);

        TextView zTitle = new TextView(this);
        zTitle.setText("ZAPPING • CANAIS / EPISÓDIOS");
        zTitle.setTextColor(Color.parseColor("#FF5AC8FA"));
        zTitle.setTextSize(11);
        zTitle.setTypeface(null, Typeface.BOLD);
        zTitle.setPadding(dp(6), 0, dp(6), dp(10));
        zappingDrawer.addView(zTitle);

        zappingListView = new ListView(this);
        zappingListView.setDivider(null);
        zappingListView.setDividerHeight(dp(4));
        zappingListView.setSelector(android.R.color.transparent);
        zappingListView.setAdapter(new ZappingAdapter());
        zappingListView.setOnItemClickListener(new AdapterView.OnItemClickListener() {
            @Override public void onItemClick(AdapterView<?> p, View v, int pos, long id) {
                zappingVisible = false;
                zappingDrawer.setVisibility(View.GONE);
                playAt(pos);
            }
        });
        zappingDrawer.addView(zappingListView, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        FrameLayout.LayoutParams zlp = new FrameLayout.LayoutParams(
                dp(320), ViewGroup.LayoutParams.MATCH_PARENT, Gravity.LEFT);
        zlp.setMargins(dp(24), dp(20), 0, dp(20));
        root.addView(zappingDrawer, zlp);

        setContentView(root);
        btnPlayPause.post(new Runnable() {
            @Override public void run() {
                if (btnPlayPause != null && btnPlayPause.isShown()) btnPlayPause.requestFocus();
            }
        });

        videoView.setOnPreparedListener(new MediaPlayer.OnPreparedListener() {
            @Override public void onPrepared(MediaPlayer mp) {
                activeMediaPlayer = mp;
                loadingSpinner.setVisibility(View.GONE);
                int w = mp.getVideoWidth();
                int h = mp.getVideoHeight();
                if (w > 0 && h > 0) {
                    String tag = h >= 2160 ? "4K UHD" : (h >= 1080 ? "Full HD" : (h >= 720 ? "HD" : "SD"));
                    resView.setText(tag + " • " + w + "×" + h);
                } else {
                    resView.setText("");
                }
                int duration = videoView.getDuration();
                if (duration > 15000) {
                    badgeView.setText("VOD");
                    badgeView.setBackgroundColor(Color.parseColor("#FF0A84FF"));
                    if (!startFromBeginning) {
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
                } else {
                    badgeView.setText("● AO VIVO");
                    badgeView.setBackgroundColor(Color.parseColor("#FFE50914"));
                }
                startFromBeginning = false;
                updatePlayPauseLabel();
                updateProgressUi();
            }
        });

        videoView.setOnInfoListener(new MediaPlayer.OnInfoListener() {
            @Override public boolean onInfo(MediaPlayer mp, int what, int extra) {
                if (what == MediaPlayer.MEDIA_INFO_BUFFERING_START) {
                    loadingSpinner.setVisibility(View.VISIBLE);
                } else if (what == MediaPlayer.MEDIA_INFO_BUFFERING_END) {
                    loadingSpinner.setVisibility(View.GONE);
                }
                return false;
            }
        });

        videoView.setOnErrorListener(new MediaPlayer.OnErrorListener() {
            @Override public boolean onError(MediaPlayer mp, int what, int extra) {
                loadingSpinner.setVisibility(View.GONE);
                Toast.makeText(PlayerActivity.this, "Erro ao reproduzir stream (" + what + ")", Toast.LENGTH_SHORT).show();
                return true;
            }
        });

        playAt(currentIndex);
        handler.postDelayed(tickTask, 1500);
    }

    private FrameLayout.LayoutParams makeVideoLayoutParams() {
        if (stretchFill) {
            return new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT, Gravity.FILL);
        }
        return new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT, Gravity.CENTER);
    }

    private Button makeOsdButton(String label, View.OnClickListener listener) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        b.setTextSize(12);
        b.setTypeface(null, Typeface.BOLD);
        b.setTextColor(Color.WHITE);
        b.setPadding(dp(11), dp(7), dp(11), dp(7));
        b.setMinimumHeight(dp(36));
        b.setMinHeight(dp(36));
        b.setMinimumWidth(dp(42));
        b.setMinWidth(dp(42));
        b.setBackgroundResource(R.drawable.tv_item_selector);
        b.setOnFocusChangeListener(new View.OnFocusChangeListener() {
            @Override public void onFocusChange(View v, boolean hasFocus) {
                ((Button) v).setTextColor(hasFocus ? Color.parseColor("#111114") : Color.WHITE);
                if (hasFocus) scheduleHideOsd();
            }
        });
        b.setOnClickListener(listener);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.rightMargin = dp(6);
        b.setLayoutParams(lp);
        return b;
    }

    private void showTrackPicker(final int trackType, String dialogTitle) {
        if (activeMediaPlayer == null) {
            Toast.makeText(this, "Aguarde o vídeo iniciar", Toast.LENGTH_SHORT).show();
            return;
        }
        try {
            MediaPlayer.TrackInfo[] tracks = activeMediaPlayer.getTrackInfo();
            final List<Integer> indices = new ArrayList<>();
            final List<String> labels = new ArrayList<>();
            int num = 1;
            for (int i = 0; i < tracks.length; i++) {
                if (tracks[i].getTrackType() == trackType) {
                    String lang = tracks[i].getLanguage();
                    if (lang == null || lang.isEmpty() || "und".equalsIgnoreCase(lang)) {
                        lang = "Faixa " + num;
                    }
                    indices.add(i);
                    labels.add(num + ". " + lang.toUpperCase(Locale.ROOT));
                    num++;
                }
            }
            if (indices.isEmpty()) {
                Toast.makeText(this, "Nenhuma faixa alternativa disponível neste stream", Toast.LENGTH_SHORT).show();
                return;
            }
            new AlertDialog.Builder(this)
                    .setTitle(dialogTitle)
                    .setItems(labels.toArray(new String[0]), new DialogInterface.OnClickListener() {
                        @Override public void onClick(DialogInterface d, int which) {
                            try {
                                activeMediaPlayer.selectTrack(indices.get(which));
                                Toast.makeText(PlayerActivity.this, "Selecionado: " + labels.get(which), Toast.LENGTH_SHORT).show();
                            } catch (Exception e) {
                                Toast.makeText(PlayerActivity.this, "Não foi possível trocar a faixa", Toast.LENGTH_SHORT).show();
                            }
                        }
                    })
                    .setNegativeButton("Fechar", null)
                    .show();
        } catch (Exception e) {
            Toast.makeText(this, "Faixas não suportadas por este formato", Toast.LENGTH_SHORT).show();
        }
    }

    private void toggleZappingDrawer() {
        zappingVisible = !zappingVisible;
        if (zappingVisible) {
            osdVisible = false;
            topBar.setVisibility(View.GONE);
            bottomDock.setVisibility(View.GONE);
            zappingDrawer.setVisibility(View.VISIBLE);
            ((BaseAdapter) zappingListView.getAdapter()).notifyDataSetChanged();
            zappingListView.setSelection(currentIndex);
            zappingListView.requestFocus();
        } else {
            zappingDrawer.setVisibility(View.GONE);
            showOsd(true);
        }
    }

    private void loadFavorites() {
        favoriteIds.clear();
        String raw = mainPrefs.getString("favorites_csv", "");
        if (!raw.isEmpty()) {
            for (String s : raw.split(",")) {
                if (!s.trim().isEmpty()) favoriteIds.add(s.trim());
            }
        }
    }

    private String favTargetId() {
        if (seriesIds != null && currentIndex < seriesIds.size()) {
            String sid = seriesIds.get(currentIndex);
            if (sid != null && !sid.isEmpty()) return "ser_" + sid;
        }
        return currentItemId();
    }

    private void toggleFavoriteCurrent() {
        String id = favTargetId();
        if (favoriteIds.contains(id)) {
            favoriteIds.remove(id);
            Toast.makeText(this, "Removido dos Favoritos", Toast.LENGTH_SHORT).show();
        } else {
            favoriteIds.add(id);
            Toast.makeText(this, "Adicionado aos Favoritos ♥", Toast.LENGTH_SHORT).show();
        }
        StringBuilder sb = new StringBuilder();
        for (String f : favoriteIds) {
            if (sb.length() > 0) sb.append(',');
            sb.append(f);
        }
        mainPrefs.edit().putString("favorites_csv", sb.toString()).apply();
        updateFavButton();
    }

    private void updateFavButton() {
        if (btnFav == null) return;
        boolean fav = favoriteIds.contains(favTargetId());
        btnFav.setText(fav ? "♥ Favorito" : "♡ Favoritar");
    }

    private void togglePlayPause() {
        if (isCurrentPlaying()) {
            saveCurrentPosition();
            if (usingLivePlayer) livePlayer.pause(); else videoView.pause();
        } else {
            if (usingLivePlayer) livePlayer.play(); else videoView.start();
        }
        updatePlayPauseLabel();
        showOsd(false);
    }

    private void updatePlayPauseLabel() {
        if (btnPlayPause != null) {
            btnPlayPause.setText(isCurrentPlaying() ? "⏸ Pausar" : "▶ Play");
        }
    }

    private void seekBy(int deltaMs) {
        try {
            int dur = getCurrentDurationMs();
            if (dur > 0) {
                int target = Math.max(0, Math.min(dur, getCurrentPositionMs() + deltaMs));
                seekToMs(target);
                updateProgressUi();
            }
        } catch (Exception ignored) {}
        showOsd(false);
    }

    private String currentItemId() {
        if (ids != null && currentIndex >= 0 && currentIndex < ids.size()) {
            return ids.get(currentIndex);
        }
        return String.valueOf(urls.get(currentIndex).hashCode());
    }

    private void updateProgressUi() {
        if (videoView == null || isUserSeeking) return;
        try {
            int pos = getCurrentPositionMs();
            int dur = getCurrentDurationMs();
            if (dur > 0) {
                progressBar.setVisibility(View.VISIBLE);
                progressBar.setProgress((int) ((pos * 1000L) / dur));
                posTimeView.setText(formatMs(pos));
                durTimeView.setText(formatMs(dur));
            } else {
                progressBar.setVisibility(View.GONE);
                posTimeView.setText("AO VIVO");
                durTimeView.setText("");
            }
        } catch (Exception ignored) {}
    }

    private void saveCurrentPosition() {
        if (videoView == null || urls == null || urls.isEmpty()) return;
        try {
            String key = currentItemId();
            int pos = getCurrentPositionMs();
            int dur = getCurrentDurationMs();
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

    private boolean isCurrentLive() {
        if (contentTypes != null && currentIndex >= 0 && currentIndex < contentTypes.size()) {
            return "live".equalsIgnoreCase(contentTypes.get(currentIndex));
        }
        String url = urls != null && currentIndex < urls.size() ? urls.get(currentIndex) : "";
        return url.toLowerCase(Locale.ROOT).contains("/live/");
    }

    private int getCurrentDurationMs() {
        if (usingLivePlayer && livePlayer != null) {
            long duration = livePlayer.getDuration();
            return duration == C.TIME_UNSET || duration < 0 ? 0 : (int) Math.min(duration, Integer.MAX_VALUE);
        }
        try { return videoView != null ? videoView.getDuration() : 0; }
        catch (Exception ignored) { return 0; }
    }

    private int getCurrentPositionMs() {
        if (usingLivePlayer && livePlayer != null) {
            return (int) Math.max(0, Math.min(livePlayer.getCurrentPosition(), Integer.MAX_VALUE));
        }
        try { return videoView != null ? videoView.getCurrentPosition() : 0; }
        catch (Exception ignored) { return 0; }
    }

    private boolean isCurrentPlaying() {
        if (usingLivePlayer && livePlayer != null) return livePlayer.isPlaying();
        try { return videoView != null && videoView.isPlaying(); }
        catch (Exception ignored) { return false; }
    }

    private void seekToMs(int positionMs) {
        if (usingLivePlayer && livePlayer != null) livePlayer.seekTo(positionMs);
        else if (videoView != null) videoView.seekTo(positionMs);
    }

    private void recoverLiveStream(String message) {
        if (!usingLivePlayer || livePlayer == null || isFinishing()) return;
        liveRetryAttempt++;
        stalledLiveTicks = 0;
        lastLivePositionMs = C.TIME_UNSET;
        final int retryForIndex = currentIndex;
        final int retryGeneration = livePlayGeneration;
        final long delayMs = Math.min(30000L, 1500L * (1L << Math.min(liveRetryAttempt - 1, 4)));
        loadingSpinner.setVisibility(View.VISIBLE);
        if (liveRetryAttempt == 1 || liveRetryAttempt % 4 == 0) {
            Toast.makeText(this, message + "…", Toast.LENGTH_SHORT).show();
        }
        handler.postDelayed(new Runnable() {
            @Override public void run() {
                if (!usingLivePlayer || livePlayer == null || isFinishing() ||
                        currentIndex != retryForIndex || livePlayGeneration != retryGeneration) return;
                try {
                    livePlayer.seekToDefaultPosition();
                    livePlayer.prepare();
                    livePlayer.setPlayWhenReady(true);
                    stalledLiveTicks = 0;
                    lastLivePositionMs = C.TIME_UNSET;
                } catch (Exception ignored) {
                    recoverLiveStream("Tentando reconectar ao canal");
                }
            }
        }, delayMs);
    }

    private void playAt(int idx) {
        if (urls.isEmpty()) return;
        saveCurrentPosition();
        activeMediaPlayer = null;
        currentIndex = (idx % urls.size() + urls.size()) % urls.size();
        livePlayGeneration++;
        usingLivePlayer = isCurrentLive();
        liveRetryAttempt = 0;
        stalledLiveTicks = 0;
        lastLivePositionMs = C.TIME_UNSET;
        titleView.setText(titles != null && currentIndex < titles.size() ? titles.get(currentIndex) : "AuraTV");
        resView.setText("");
        loadingSpinner.setVisibility(View.VISIBLE);
        updateFavButton();
        videoView.stopPlayback();
        livePlayer.stop();

        String rawUrl = urls.get(currentIndex);
        String resolvedUrl = XtreamM3uLoader.resolveStreamUrlIfNeeded(rawUrl);
        Uri streamUri = Uri.parse(resolvedUrl);
        livePlayerView.setVisibility(usingLivePlayer ? View.VISIBLE : View.GONE);
        videoView.setVisibility(usingLivePlayer ? View.GONE : View.VISIBLE);

        if (usingLivePlayer) {
            Map<String, String> headers = new HashMap<>();
            headers.put("User-Agent", "VLC/3.0.20 LibVLC/3.0.20");
            liveDataSourceFactory.setDefaultRequestProperties(headers);
            MediaItem.Builder mediaItem = new MediaItem.Builder().setUri(streamUri);
            String lower = resolvedUrl.toLowerCase(Locale.ROOT);
            if (lower.contains(".m3u8")) {
                mediaItem.setMimeType("application/x-mpegURL");
            }
            livePlayer.setMediaItem(mediaItem.build());
            livePlayer.prepare();
            livePlayer.setPlayWhenReady(true);
        } else {
            if (Build.VERSION.SDK_INT >= 21) {
                Map<String, String> headers = new HashMap<>();
                headers.put("User-Agent", "VLC/3.0.20 LibVLC/3.0.20");
                videoView.setVideoURI(streamUri, headers);
            } else {
                videoView.setVideoURI(streamUri);
            }
            videoView.start();
        }
        showOsd(true);
    }

    private void showOsd(boolean focusPlay) {
        osdVisible = true;
        topBar.setVisibility(View.VISIBLE);
        bottomDock.setVisibility(View.VISIBLE);
        updatePlayPauseLabel();
        updateProgressUi();
        if (focusPlay && btnPlayPause != null) {
            btnPlayPause.requestFocus();
        }
        scheduleHideOsd();
    }

    private void scheduleHideOsd() {
        handler.removeCallbacks(hideOsd);
        handler.postDelayed(hideOsd, 6000);
    }

    @Override
    public boolean onKeyDown(int keyCode, KeyEvent event) {
        if (keyCode == KeyEvent.KEYCODE_BUTTON_A) {
            if (event.getRepeatCount() > 0) return true;
            if (!osdVisible && !zappingVisible) {
                showOsd(true);
                return true;
            }
            if (zappingVisible && zappingListView != null && zappingListView.hasFocus()) {
                int position = zappingListView.getSelectedItemPosition();
                if (position >= 0) {
                    zappingListView.performItemClick(
                            zappingListView.getSelectedView(), position,
                            zappingListView.getSelectedItemId());
                }
                return true;
            }
            View focused = getCurrentFocus();
            if (focused != null && focused.isShown() && focused.isClickable()) {
                focused.performClick();
                scheduleHideOsd();
                return true;
            }
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_BACK || keyCode == KeyEvent.KEYCODE_BUTTON_B) {
            if (keyCode == KeyEvent.KEYCODE_BUTTON_B && event.getRepeatCount() > 0) return true;
            if (zappingVisible) {
                zappingVisible = false;
                zappingDrawer.setVisibility(View.GONE);
                return true;
            }
            if (osdVisible) {
                osdVisible = false;
                topBar.setVisibility(View.GONE);
                bottomDock.setVisibility(View.GONE);
                return true;
            }
            saveCurrentPosition();
            finish();
            return true;
        }
        if (zappingVisible) {
            return super.onKeyDown(keyCode, event);
        }
        if (!osdVisible) {
            if (keyCode == KeyEvent.KEYCODE_CHANNEL_UP) {
                if (urls.size() > 1) playAt(currentIndex + 1);
                return true;
            }
            if (keyCode == KeyEvent.KEYCODE_CHANNEL_DOWN) {
                if (urls.size() > 1) playAt(currentIndex - 1);
                return true;
            }
            if (keyCode == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE) {
                togglePlayPause();
                return true;
            }
            showOsd(true);
            return true;
        }
        scheduleHideOsd();
        if (keyCode == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE) {
            togglePlayPause();
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_CHANNEL_UP && urls.size() > 1) {
            playAt(currentIndex + 1);
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_CHANNEL_DOWN && urls.size() > 1) {
            playAt(currentIndex - 1);
            return true;
        }
        return super.onKeyDown(keyCode, event);
    }

    @Override
    protected void onPause() {
        saveCurrentPosition();
        resumeLiveAfterPause = usingLivePlayer && livePlayer != null && livePlayer.getPlayWhenReady();
        if (resumeLiveAfterPause) livePlayer.setPlayWhenReady(false);
        super.onPause();
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (resumeLiveAfterPause && usingLivePlayer && livePlayer != null) {
            resumeLiveAfterPause = false;
            livePlayer.setPlayWhenReady(true);
        }
    }

    @Override
    protected void onDestroy() {
        saveCurrentPosition();
        handler.removeCallbacks(hideOsd);
        handler.removeCallbacks(tickTask);
        handler.removeCallbacks(liveWatchdog);
        if (videoView != null) videoView.stopPlayback();
        if (livePlayerView != null) livePlayerView.setPlayer(null);
        if (livePlayer != null) livePlayer.release();
        super.onDestroy();
    }

    private class ZappingAdapter extends BaseAdapter {
        @Override public int getCount() { return titles != null ? titles.size() : 0; }
        @Override public Object getItem(int pos) { return titles.get(pos); }
        @Override public long getItemId(int pos) { return pos; }
        @Override public View getView(int pos, View cv, ViewGroup parent) {
            TextView tv = new TextView(PlayerActivity.this);
            boolean active = pos == currentIndex;
            tv.setText((active ? "▶ " : "") + titles.get(pos));
            tv.setTextColor(active ? Color.parseColor("#FF5AC8FA") : Color.WHITE);
            tv.setTextSize(13);
            tv.setTypeface(null, active ? Typeface.BOLD : Typeface.NORMAL);
            tv.setSingleLine(true);
            tv.setEllipsize(TextUtils.TruncateAt.END);
            tv.setPadding(dp(10), dp(9), dp(10), dp(9));
            tv.setBackgroundResource(R.drawable.tv_item_selector);
            tv.setSelected(active);
            return tv;
        }
    }
}
