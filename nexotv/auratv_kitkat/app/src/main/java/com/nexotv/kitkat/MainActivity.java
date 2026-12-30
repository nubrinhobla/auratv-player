package com.nexotv.kitkat;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.graphics.Typeface;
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
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.GridView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.graphics.drawable.GradientDrawable;
import android.widget.HorizontalScrollView;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;
import android.util.JsonReader;
import android.util.JsonToken;
import java.io.BufferedInputStream;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStreamReader;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.Date;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class MainActivity extends Activity {
    private static final String PREFS = "nexotv_kitkat_prefs";
    private static final String CACHE_FILE = "nexotv_kitkat_cache_v2.json";

    private static final String K_FAV = "__fav__";
    private static final String K_CONTINUE = "__continue__";
    private static final String K_HISTORY = "__history__";
    private static final String K_RECENT_ADDED = "__recent_added__";
    private static final String K_RELEASES = "__releases__";
    private static final String K_ALL = "__all__";

    private List<IptvModel> allItems = new ArrayList<>();
    private final List<GroupEntry> currentGroups = new ArrayList<>();
    private final GroupAdapter groupAdapter = new GroupAdapter();
    private List<IptvModel> currentItems = new ArrayList<>();
    private String activeTab = "home"; // home, live, movie, series
    private int heroIndex = 0;
    private String activeGroupKey = K_ALL;
    private String searchQuery = "";
    private int sortMode = 0; // 0=Mais novos, 1=Mais antigos, 2=A-Z, 3=Z-A
    private boolean showingEpisodes = false;
    private IptvModel activeSeriesShow = null;
    private long lastBackPressMs = 0;

    private ListView groupListView;
    private ListView liveListView;
    private GridView posterGridView;
    private LiveListAdapter liveAdapter;
    private PosterGridAdapter posterAdapter;
    private TextView headerTitle;
    private TextView headerSub;
    private TextView clockView;
    private Button btnSort;
    private Button btnSearch;
    private Button btnSeriesFav;
    private Button navHome, navLive, navMovies, navSeries;
    private LinearLayout groupWrap;
    private LinearLayout rightCol;
    private ScrollView homeScroll;
    private LinearLayout homeContainer;
    private SharedPreferences prefs;
    private SharedPreferences histPrefs;
    private final Set<String> favoriteIds = new HashSet<>();
    private final Handler clockHandler = new Handler();
    private final ExecutorService catalogWorker = Executors.newSingleThreadExecutor();
    private volatile int groupsRequestId = 0;
    private volatile int contentRequestId = 0;
    private volatile int homeRequestId = 0;
    private HomeShelfData cachedHomeData;

    private static class GroupEntry {
        final String key;
        final String label;
        final int count;
        GroupEntry(String k, String l, int c) { key = k; label = l; count = c; }
    }

    private static class HomeShelfData {
        final List<IptvModel> movies;
        final List<IptvModel> series;
        final List<IptvModel> continueMovies;
        final List<IptvModel> continueSeries;
        final List<IptvModel> recentLive;
        final List<IptvModel> releaseMovies;
        final List<IptvModel> releaseSeries;
        final List<IptvModel> heroPool;

        HomeShelfData(List<IptvModel> movies, List<IptvModel> series,
                List<IptvModel> continueMovies, List<IptvModel> continueSeries,
                List<IptvModel> recentLive, List<IptvModel> releaseMovies,
                List<IptvModel> releaseSeries, List<IptvModel> heroPool) {
            this.movies = movies;
            this.series = series;
            this.continueMovies = continueMovies;
            this.continueSeries = continueSeries;
            this.recentLive = recentLive;
            this.releaseMovies = releaseMovies;
            this.releaseSeries = releaseSeries;
            this.heroPool = heroPool;
        }
    }

    private final Runnable clockTick = new Runnable() {
        @Override public void run() {
            if (clockView != null) {
                clockView.setText(new SimpleDateFormat("HH:mm", Locale.getDefault()).format(new Date()));
            }
            clockHandler.postDelayed(this, 30000);
        }
    };

    private int dp(int v) {
        return (int) (v * getResources().getDisplayMetrics().density + 0.5f);
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        prefs = getSharedPreferences(PREFS, MODE_PRIVATE);
        histPrefs = getSharedPreferences(PlayerActivity.HISTORY_PREFS, MODE_PRIVATE);
        loadFavorites();

        // Raiz OLED Black com margem de segurança contra overscan de TV
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.HORIZONTAL);
        root.setBackgroundColor(Color.parseColor("#050608"));
        root.setPadding(dp(28), dp(18), dp(28), dp(18));

        // COLUNA 1: Menu Principal (Apple TV+ Dark Glass Rail)
        LinearLayout navCol = new LinearLayout(this);
        navCol.setOrientation(LinearLayout.VERTICAL);
        navCol.setBackgroundResource(R.drawable.tv_panel_bg);
        navCol.setPadding(dp(12), dp(14), dp(12), dp(14));

        LinearLayout brandRow = new LinearLayout(this);
        brandRow.setOrientation(LinearLayout.HORIZONTAL);
        brandRow.setGravity(Gravity.CENTER_VERTICAL);
        brandRow.setPadding(dp(6), dp(2), dp(6), dp(14));

        TextView brand = new TextView(this);
        brand.setText("Nexo TV");
        brand.setTextColor(Color.WHITE);
        brand.setTextSize(19);
        brand.setTypeface(null, Typeface.BOLD);
        brandRow.addView(brand, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));

        clockView = new TextView(this);
        clockView.setTextColor(Color.parseColor("#FF5AC8FA"));
        clockView.setTextSize(12);
        clockView.setTypeface(null, Typeface.BOLD);
        brandRow.addView(clockView);
        navCol.addView(brandRow);

        navHome = makeNavButton("🏠  Início", new View.OnClickListener() {
            @Override public void onClick(View v) { switchTab("home"); }
        });
        navLive = makeNavButton("📺  TV ao Vivo", new View.OnClickListener() {
            @Override public void onClick(View v) { switchTab("live"); }
        });
        navMovies = makeNavButton("🎬  Filmes", new View.OnClickListener() {
            @Override public void onClick(View v) { switchTab("movie"); }
        });
        navSeries = makeNavButton("🎞  Séries", new View.OnClickListener() {
            @Override public void onClick(View v) { switchTab("series"); }
        });
        navCol.addView(navHome);
        navCol.addView(makeNavButton("🔍  Busca Global", new View.OnClickListener() {
            @Override public void onClick(View v) { showGlobalSearchDialog(); }
        }));
        navCol.addView(navLive);
        navCol.addView(navMovies);
        navCol.addView(navSeries);

        View spacer = new View(this);
        navCol.addView(spacer, new LinearLayout.LayoutParams(1, 0, 1f));

        navCol.addView(makeNavButton("📋  Listas IPTV", new View.OnClickListener() {
            @Override public void onClick(View v) { showPlaylistDialog(); }
        }));
        navCol.addView(makeNavButton("⚙  Ajustes", new View.OnClickListener() {
            @Override public void onClick(View v) { showSettingsDialog(); }
        }));
        navCol.addView(makeNavButton("🔄  Atualizar", new View.OnClickListener() {
            @Override public void onClick(View v) { loadSavedPlaylist(true); }
        }));

        root.addView(navCol, new LinearLayout.LayoutParams(dp(178), ViewGroup.LayoutParams.MATCH_PARENT));

        // COLUNA 2: Barra de Grupos da Categoria
        groupWrap = new LinearLayout(this);
        groupWrap.setOrientation(LinearLayout.VERTICAL);
        groupWrap.setBackgroundResource(R.drawable.tv_panel_bg);
        groupWrap.setPadding(dp(8), dp(10), dp(8), dp(10));
        LinearLayout.LayoutParams glp = new LinearLayout.LayoutParams(dp(218), ViewGroup.LayoutParams.MATCH_PARENT);
        glp.leftMargin = dp(12);

        TextView grpHeader = new TextView(this);
        grpHeader.setText("CATEGORIAS");
        grpHeader.setTextColor(Color.parseColor("#88FFFFFF"));
        grpHeader.setTextSize(10);
        grpHeader.setTypeface(null, Typeface.BOLD);
        grpHeader.setPadding(dp(10), dp(2), dp(10), dp(8));
        groupWrap.addView(grpHeader);

        groupListView = new ListView(this);
        groupListView.setDivider(null);
        groupListView.setDividerHeight(dp(4));
        groupListView.setSelector(android.R.color.transparent);
        groupWrap.addView(groupListView, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));
        root.addView(groupWrap, glp);

        // COLUNA 3: Área de Conteúdo (Top Bar + Grade de Capas / Lista de Canais)
        rightCol = new LinearLayout(this);
        rightCol.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f);
        rlp.leftMargin = dp(14);

        // Top Bar
        LinearLayout topBar = new LinearLayout(this);
        topBar.setOrientation(LinearLayout.HORIZONTAL);
        topBar.setGravity(Gravity.CENTER_VERTICAL);
        topBar.setPadding(dp(4), 0, dp(4), dp(10));

        LinearLayout titleBox = new LinearLayout(this);
        titleBox.setOrientation(LinearLayout.VERTICAL);
        headerTitle = new TextView(this);
        headerTitle.setText("Nexo TV 4.4");
        headerTitle.setTextColor(Color.WHITE);
        headerTitle.setTextSize(19);
        headerTitle.setTypeface(null, Typeface.BOLD);
        headerTitle.setSingleLine(true);
        headerTitle.setEllipsize(TextUtils.TruncateAt.END);
        titleBox.addView(headerTitle);

        headerSub = new TextView(this);
        headerSub.setText("Configure sua lista em Listas IPTV");
        headerSub.setTextColor(Color.parseColor("#99E5E9F2"));
        headerSub.setTextSize(12);
        headerSub.setSingleLine(true);
        titleBox.addView(headerSub);
        topBar.addView(titleBox, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));

        btnSeriesFav = makeSmallPill("♡ Favoritar", new View.OnClickListener() {
            @Override public void onClick(View v) {
                if (activeSeriesShow != null) {
                    toggleFavorite(activeSeriesShow.id);
                    updateSeriesFavButton();
                }
            }
        });
        btnSeriesFav.setVisibility(View.GONE);
        topBar.addView(btnSeriesFav);

        btnSort = makeSmallPill("⇅ Mais novos", new View.OnClickListener() {
            @Override public void onClick(View v) {
                sortMode = (sortMode + 1) % 4;
                String[] labels = {"⇅ Mais novos", "⇅ Mais antigos", "⇅ A → Z", "⇅ Z → A"};
                btnSort.setText(labels[sortMode]);
                refreshContent();
            }
        });
        topBar.addView(btnSort);

        btnSearch = makeSmallPill("🔍 Buscar", new View.OnClickListener() {
            @Override public void onClick(View v) { showSearchDialog(); }
        });
        topBar.addView(btnSearch);
        rightCol.addView(topBar);

        // Container que alterna entre ListView (TV ao Vivo / Episódios) e GridView (Filmes / Séries)
        FrameLayout contentHost = new FrameLayout(this);

        liveListView = new ListView(this);
        liveListView.setDivider(null);
        liveListView.setDividerHeight(dp(6));
        liveListView.setSelector(android.R.color.transparent);
        contentHost.addView(liveListView, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        posterGridView = new GridView(this);
        posterGridView.setNumColumns(4);
        posterGridView.setHorizontalSpacing(dp(10));
        posterGridView.setVerticalSpacing(dp(10));
        posterGridView.setSelector(android.R.color.transparent);
        posterGridView.setVisibility(View.GONE);
        contentHost.addView(posterGridView, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        rightCol.addView(contentHost, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));
        root.addView(rightCol, rlp);

        // Tela Início estilo Apple TV+ (Hero + Prateleiras Horizontais)
        homeScroll = new ScrollView(this);
        homeScroll.setFillViewport(true);
        homeContainer = new LinearLayout(this);
        homeContainer.setOrientation(LinearLayout.VERTICAL);
        homeContainer.setPadding(dp(4), 0, dp(4), dp(24));
        homeScroll.addView(homeContainer, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        LinearLayout.LayoutParams hlpRoot = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f);
        hlpRoot.leftMargin = dp(14);
        root.addView(homeScroll, hlpRoot);

        setContentView(root);
        navHome.post(new Runnable() {
            @Override public void run() { navHome.requestFocus(); }
        });
        clockTick.run();

        groupListView.setOnItemClickListener(new AdapterView.OnItemClickListener() {
            @Override public void onItemClick(AdapterView<?> parent, View view, int pos, long id) {
                if (pos >= 0 && pos < currentGroups.size()) {
                    activeGroupKey = currentGroups.get(pos).key;
                    showingEpisodes = false;
                    activeSeriesShow = null;
                    btnSeriesFav.setVisibility(View.GONE);
                    refreshContent();
                    if (posterGridView.getVisibility() == View.VISIBLE) {
                        posterGridView.requestFocus();
                    } else {
                        liveListView.requestFocus();
                    }
                }
            }
        });

        AdapterView.OnItemClickListener itemClick = new AdapterView.OnItemClickListener() {
            @Override public void onItemClick(AdapterView<?> parent, View view, int pos, long id) {
                if (pos < 0 || pos >= currentItems.size()) return;
                IptvModel item = currentItems.get(pos);
                if ("series".equals(item.type) && !item.seriesId.isEmpty()) {
                    loadEpisodes(item);
                } else if ("movie".equals(item.type) && !showingEpisodes) {
                    showMovieDetailDialog(item, pos);
                } else {
                    openPlayer(pos, false);
                }
            }
        };
        liveListView.setOnItemClickListener(itemClick);
        posterGridView.setOnItemClickListener(itemClick);

        // Long-press em canal/filme/série favorita rapidamente!
        AdapterView.OnItemLongClickListener longFav = new AdapterView.OnItemLongClickListener() {
            @Override public boolean onItemLongClick(AdapterView<?> parent, View view, int pos, long id) {
                if (pos >= 0 && pos < currentItems.size()) {
                    IptvModel item = currentItems.get(pos);
                    toggleFavorite(item.id);
                    refreshGroups();
                    return true;
                }
                return false;
            }
        };
        liveListView.setOnItemLongClickListener(longFav);
        posterGridView.setOnItemLongClickListener(longFav);

        updateNavHighlight();

        if (prefs.getString("url", "").isEmpty()) {
            showPlaylistDialog();
        } else {
            loadFromCacheThenOptionalRefresh();
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (!allItems.isEmpty() && !showingEpisodes) {
            cachedHomeData = null; // histórico pode ter mudado durante a reprodução.
            refreshGroups();
        }
    }

    private void switchTab(String tab) {
        activeTab = tab;
        activeGroupKey = K_ALL;
        searchQuery = "";
        showingEpisodes = false;
        activeSeriesShow = null;
        btnSeriesFav.setVisibility(View.GONE);
        btnSearch.setText("🔍 Buscar");
        updateNavHighlight();
        refreshGroups();
    }

    private void updateNavHighlight() {
        boolean isHome = "home".equals(activeTab);
        navHome.setSelected(isHome);
        navLive.setSelected("live".equals(activeTab));
        navMovies.setSelected("movie".equals(activeTab));
        navSeries.setSelected("series".equals(activeTab));
        groupWrap.setVisibility(isHome ? View.GONE : View.VISIBLE);
        rightCol.setVisibility(isHome ? View.GONE : View.VISIBLE);
        homeScroll.setVisibility(isHome ? View.VISIBLE : View.GONE);
        btnSort.setVisibility("live".equals(activeTab) ? View.GONE : View.VISIBLE);
    }

    private Button makeNavButton(String label, View.OnClickListener listener) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        b.setGravity(Gravity.LEFT | Gravity.CENTER_VERTICAL);
        b.setTextSize(14);
        b.setTypeface(null, Typeface.BOLD);
        b.setPadding(dp(12), dp(10), dp(12), dp(10));
        b.setMinimumHeight(dp(48));
        b.setMinHeight(dp(48));
        b.setTextColor(Color.WHITE);
        b.setBackgroundResource(R.drawable.tv_item_selector);
        b.setOnFocusChangeListener(new View.OnFocusChangeListener() {
            @Override public void onFocusChange(View v, boolean hasFocus) {
                ((Button) v).setTextColor(hasFocus ? Color.parseColor("#111114") : Color.WHITE);
            }
        });
        b.setOnClickListener(listener);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(6);
        b.setLayoutParams(lp);
        return b;
    }

    private Button makeSmallPill(String label, View.OnClickListener listener) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        b.setTextSize(12);
        b.setTypeface(null, Typeface.BOLD);
        b.setPadding(dp(12), dp(6), dp(12), dp(6));
        b.setMinimumHeight(dp(34));
        b.setMinHeight(dp(34));
        b.setTextColor(Color.WHITE);
        b.setBackgroundResource(R.drawable.tv_item_selector);
        b.setOnFocusChangeListener(new View.OnFocusChangeListener() {
            @Override public void onFocusChange(View v, boolean hasFocus) {
                ((Button) v).setTextColor(hasFocus ? Color.parseColor("#111114") : Color.WHITE);
            }
        });
        b.setOnClickListener(listener);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.leftMargin = dp(8);
        b.setLayoutParams(lp);
        return b;
    }

    private void loadFavorites() {
        favoriteIds.clear();
        String raw = prefs.getString("favorites_csv", "");
        if (!raw.isEmpty()) {
            for (String s : raw.split(",")) {
                if (!s.trim().isEmpty()) favoriteIds.add(s.trim());
            }
        }
    }

    private void toggleFavorite(String id) {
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
        prefs.edit().putString("favorites_csv", sb.toString()).apply();
    }

    private void updateSeriesFavButton() {
        if (activeSeriesShow == null) return;
        boolean fav = favoriteIds.contains(activeSeriesShow.id);
        btnSeriesFav.setText(fav ? "♥ Nos Favoritos" : "♡ Favoritar");
    }

    private void showSearchDialog() {
        final EditText input = new EditText(this);
        input.setHint("Digite o nome do canal, filme ou série...");
        input.setText(searchQuery);
        input.setSingleLine(true);
        new AlertDialog.Builder(this)
                .setTitle("Buscar nesta categoria")
                .setView(input)
                .setPositiveButton("Buscar", new DialogInterface.OnClickListener() {
                    @Override public void onClick(DialogInterface d, int w) {
                        searchQuery = input.getText().toString().trim();
                        btnSearch.setText(searchQuery.isEmpty() ? "🔍 Buscar" : "🔍 " + searchQuery);
                        refreshContent();
                    }
                })
                .setNeutralButton("Limpar", new DialogInterface.OnClickListener() {
                    @Override public void onClick(DialogInterface d, int w) {
                        searchQuery = "";
                        btnSearch.setText("🔍 Buscar");
                        refreshContent();
                    }
                })
                .setNegativeButton("Cancelar", null)
                .show();
    }

    private void showMovieDetailDialog(final IptvModel movie, final int posInList) {
        int savedPos = histPrefs.getInt("pos_" + movie.id, 0);
        int savedDur = histPrefs.getInt("dur_" + movie.id, 0);
        boolean done = histPrefs.getBoolean("done_" + movie.id, false);
        boolean resumable = !done && savedPos >= 5000;
        boolean isFav = favoriteIds.contains(movie.id);

        StringBuilder msg = new StringBuilder();
        msg.append("Categoria: ").append(movie.group).append("\n");
        if (done) {
            msg.append("Status: ✓ Assistido\n");
        } else if (resumable) {
            msg.append("Parou em: ").append(PlayerActivity.formatMs(savedPos));
            if (savedDur > 0) msg.append(" / ").append(PlayerActivity.formatMs(savedDur));
            msg.append("\n");
        }
        if (!movie.synopsis.isEmpty()) {
            msg.append("\n").append(movie.synopsis);
        }

        AlertDialog.Builder b = new AlertDialog.Builder(this)
                .setTitle(movie.title)
                .setMessage(msg.toString())
                .setPositiveButton(resumable ? "▶ Retomar de " + PlayerActivity.formatMs(savedPos) : "▶ Reproduzir", new DialogInterface.OnClickListener() {
                    @Override public void onClick(DialogInterface d, int w) {
                        openPlayer(posInList, false);
                    }
                })
                .setNeutralButton(isFav ? "♥ Remover Favorito" : "♡ Favoritar", new DialogInterface.OnClickListener() {
                    @Override public void onClick(DialogInterface d, int w) {
                        toggleFavorite(movie.id);
                        refreshGroups();
                    }
                });
        if (resumable) {
            b.setNegativeButton("↺ Do Início", new DialogInterface.OnClickListener() {
                @Override public void onClick(DialogInterface d, int w) {
                    openPlayer(posInList, true);
                }
            });
        } else {
            b.setNegativeButton("Fechar", null);
        }
        b.show();
    }

    private void showPlaylistDialog() {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(dp(20), dp(12), dp(20), dp(6));

        final EditText edUrl = new EditText(this);
        edUrl.setHint("URL do Servidor Xtream (ex: http://servidor:8080) ou Link M3U");
        edUrl.setText(prefs.getString("url", ""));
        edUrl.setSingleLine(true);
        box.addView(edUrl);

        final EditText edUser = new EditText(this);
        edUser.setHint("Usuário Xtream (deixe vazio se for link M3U)");
        edUser.setText(prefs.getString("user", ""));
        edUser.setSingleLine(true);
        box.addView(edUser);

        final EditText edPass = new EditText(this);
        edPass.setHint("Senha Xtream (deixe vazio se for link M3U)");
        edPass.setText(prefs.getString("pass", ""));
        edPass.setSingleLine(true);
        box.addView(edPass);

        new AlertDialog.Builder(this)
                .setTitle("Configurar Lista IPTV (Xtream / M3U)")
                .setView(box)
                .setPositiveButton("Salvar e Carregar", new DialogInterface.OnClickListener() {
                    @Override public void onClick(DialogInterface d, int w) {
                        prefs.edit()
                                .putString("url", XtreamM3uLoader.normalizeUrl(edUrl.getText().toString()))
                                .putString("user", edUser.getText().toString().trim())
                                .putString("pass", edPass.getText().toString().trim())
                                .apply();
                        loadSavedPlaylist(true);
                    }
                })
                .setNegativeButton("Cancelar", null)
                .show();
    }

    private void loadFromCacheThenOptionalRefresh() {
        headerTitle.setText("Carregando catálogo salvo...");
        headerSub.setText("Aguarde um instante");
        new Thread(new Runnable() {
            @Override public void run() {
                final List<IptvModel> cached = readCacheFile();
                runOnUiThread(new Runnable() {
                    @Override public void run() {
                        if (cached != null && !cached.isEmpty()) {
                            allItems = cached;
                            cachedHomeData = null;
                            refreshGroups();
                        } else {
                            loadSavedPlaylist(false);
                        }
                    }
                });
            }
        }).start();
    }

    private void loadSavedPlaylist(final boolean forceDownload) {
        final String url = prefs.getString("url", "");
        final String user = prefs.getString("user", "");
        final String pass = prefs.getString("pass", "");
        if (url.isEmpty()) return;
        headerTitle.setText("Sincronizando lista IPTV...");
        headerSub.setText("Conectando em " + url);
        new Thread(new Runnable() {
            @Override public void run() {
                try {
                    XtreamM3uLoader.ProgressCallback cb = new XtreamM3uLoader.ProgressCallback() {
                        @Override public void onProgress(final String msg) {
                            runOnUiThread(new Runnable() {
                                @Override public void run() { headerSub.setText(msg); }
                            });
                        }
                    };
                    final List<IptvModel> loaded = (!user.isEmpty() && !pass.isEmpty())
                            ? XtreamM3uLoader.loadXtream(url, user, pass, cb)
                            : XtreamM3uLoader.loadM3u(url, cb);
                    cb.onProgress("Salvando catálogo em cache local...");
                    writeCacheFile(loaded);
                    runOnUiThread(new Runnable() {
                        @Override public void run() {
                            allItems = loaded;
                            cachedHomeData = null;
                            refreshGroups();
                            Toast.makeText(MainActivity.this,
                                    "Lista carregada (" + loaded.size() + " itens)",
                                    Toast.LENGTH_SHORT).show();
                        }
                    });
                } catch (final Throwable e) {
                    runOnUiThread(new Runnable() {
                        @Override public void run() {
                            headerTitle.setText("Erro ao carregar lista IPTV");
                            headerSub.setText(e.getMessage() != null ? e.getMessage() : e.toString());
                            Toast.makeText(MainActivity.this,
                                    "Erro: " + (e.getMessage() != null ? e.getMessage() : e.toString()),
                                    Toast.LENGTH_LONG).show();
                        }
                    });
                }
            }
        }).start();
    }

    private void writeCacheFile(List<IptvModel> items) {
        try {
            File f = new File(getFilesDir(), CACHE_FILE);
            FileOutputStream fos = new FileOutputStream(f);
            fos.write("[\n".getBytes("UTF-8"));
            for (int i = 0; i < items.size(); i++) {
                if (i > 0) fos.write(",\n".getBytes("UTF-8"));
                fos.write(items.get(i).toJson().toString().getBytes("UTF-8"));
            }
            fos.write("\n]".getBytes("UTF-8"));
            fos.close();
        } catch (Exception ignored) {}
    }

    private List<IptvModel> readCacheFile() {
        JsonReader r = null;
        try {
            File f = new File(getFilesDir(), CACHE_FILE);
            if (!f.exists()) return null;
            r = new JsonReader(new InputStreamReader(new BufferedInputStream(new FileInputStream(f), 32768), "UTF-8"));
            List<IptvModel> out = new ArrayList<>(2048);
            r.beginArray();
            while (r.hasNext()) {
                String id = "", t = "", u = "", g = "Geral", tp = "live", s = "", sid = "", l = "";
                long a = 0L;
                r.beginObject();
                while (r.hasNext()) {
                    String k = r.nextName();
                    if (r.peek() == JsonToken.NULL) { r.nextNull(); continue; }
                    if ("id".equals(k)) id = r.nextString();
                    else if ("t".equals(k)) t = r.nextString();
                    else if ("u".equals(k)) u = r.nextString();
                    else if ("g".equals(k)) g = r.nextString();
                    else if ("tp".equals(k)) tp = r.nextString();
                    else if ("a".equals(k)) a = r.nextLong();
                    else if ("s".equals(k)) s = r.nextString();
                    else if ("sid".equals(k)) sid = r.nextString();
                    else if ("l".equals(k)) l = r.nextString();
                    else r.skipValue();
                }
                r.endObject();
                out.add(new IptvModel(id, t, u, g, tp, a, s, sid, l));
            }
            r.endArray();
            return out;
        } catch (Throwable e) {
            return null;
        } finally {
            if (r != null) try { r.close(); } catch (Exception ignored) {}
        }
    }

    private long historyTsFor(IptvModel m) {
        if ("series".equals(m.type)) {
            return histPrefs.getLong("ts_ser_" + m.seriesId, 0L);
        }
        return histPrefs.getLong("ts_" + m.id, 0L);
    }

    private boolean isResumableFor(IptvModel m) {
        if ("series".equals(m.type)) {
            int pos = histPrefs.getInt("pos_ser_" + m.seriesId, 0);
            boolean done = histPrefs.getBoolean("done_ser_" + m.seriesId, false);
            return !done && pos >= 5000;
        }
        if ("movie".equals(m.type)) {
            int pos = histPrefs.getInt("pos_" + m.id, 0);
            boolean done = histPrefs.getBoolean("done_" + m.id, false);
            return !done && pos >= 5000;
        }
        return false;
    }

    private boolean isReleaseItem(IptvModel m) {
        String h = (m.group + " " + m.title).toLowerCase(Locale.ROOT);
        return h.contains("lançamento") || h.contains("lancamento") || h.contains("2026") || h.contains("2025");
    }

    private void refreshGroups() {
        updateNavHighlight();
        contentRequestId++;
        if ("home".equals(activeTab)) {
            groupsRequestId++;
            buildAppleTvHomeView();
            return;
        }

        homeRequestId++;
        groupListView.setEnabled(false);
        final int requestId = ++groupsRequestId;
        final String tabSnapshot = activeTab;
        final List<IptvModel> itemsSnapshot = new ArrayList<>(allItems);
        final Set<String> favoritesSnapshot = new HashSet<>(favoriteIds);
        catalogWorker.execute(new Runnable() {
            @Override public void run() {
                if (requestId != groupsRequestId) return;
                List<IptvModel> tabItems = new ArrayList<>();
                Map<String, Integer> counts = new HashMap<>();
                LinkedHashSet<String> groupOrder = new LinkedHashSet<>();
                int favCount = 0, contCount = 0, histCount = 0, relCount = 0;

                for (int i = 0; i < itemsSnapshot.size(); i++) {
                    if ((i & 255) == 0 && requestId != groupsRequestId) return;
                    IptvModel m = itemsSnapshot.get(i);
                    if (!tabSnapshot.equals(m.type)) continue;
                    tabItems.add(m);
                    groupOrder.add(m.group);
                    Integer count = counts.get(m.group);
                    counts.put(m.group, count == null ? 1 : count + 1);
                    if (favoritesSnapshot.contains(m.id)) favCount++;
                    if (isResumableFor(m)) contCount++;
                    if (historyTsFor(m) > 0) histCount++;
                    if (isReleaseItem(m)) relCount++;
                }

                final List<GroupEntry> result = new ArrayList<>();
                result.add(new GroupEntry(K_FAV, "♥  Favoritos", favCount));
                if ("live".equals(tabSnapshot)) {
                    result.add(new GroupEntry(K_CONTINUE, "▶  Canais Recentes", Math.min(histCount, 15)));
                    result.add(new GroupEntry(K_HISTORY, "📜  Histórico de Canais", histCount));
                    result.add(new GroupEntry(K_ALL, "📺  Todos os Canais", tabItems.size()));
                } else if ("movie".equals(tabSnapshot)) {
                    result.add(new GroupEntry(K_CONTINUE, "▶  Continue Assistindo", contCount));
                    result.add(new GroupEntry(K_HISTORY, "📜  Histórico de Filmes", histCount));
                    result.add(new GroupEntry(K_RELEASES, "✨  Lançamentos", relCount));
                    result.add(new GroupEntry(K_ALL, "🎬  Todos os Filmes", tabItems.size()));
                } else {
                    result.add(new GroupEntry(K_CONTINUE, "▶  Continue Assistindo", contCount));
                    result.add(new GroupEntry(K_HISTORY, "📜  Histórico de Séries", histCount));
                    result.add(new GroupEntry(K_RECENT_ADDED, "🆕  Adicionadas Recentes", Math.min(tabItems.size(), 150)));
                    result.add(new GroupEntry(K_RELEASES, "✨  Lançamentos", relCount));
                    result.add(new GroupEntry(K_ALL, "🎞  Todas as Séries", tabItems.size()));
                }
                for (String group : groupOrder) {
                    Integer count = counts.get(group);
                    result.add(new GroupEntry(group, group, count == null ? 0 : count));
                }

                runOnUiThread(new Runnable() {
                    @Override public void run() {
                        if (isFinishing() || requestId != groupsRequestId ||
                                !tabSnapshot.equals(activeTab) || "home".equals(activeTab)) return;
                        currentGroups.clear();
                        currentGroups.addAll(result);
                        groupListView.setEnabled(true);
                        if (groupListView.getAdapter() != groupAdapter) {
                            groupListView.setAdapter(groupAdapter);
                        } else {
                            groupAdapter.notifyDataSetChanged();
                        }
                        refreshContent();
                    }
                });
            }
        });
    }

    private void refreshContent() {
        final int requestId = ++contentRequestId;
        final String tabSnapshot = activeTab;
        final String groupSnapshot = activeGroupKey;
        final String querySnapshot = searchQuery == null ? "" : searchQuery.toLowerCase(Locale.ROOT);
        final int sortSnapshot = sortMode;
        final List<IptvModel> itemsSnapshot = new ArrayList<>(allItems);
        final List<GroupEntry> groupsSnapshot = new ArrayList<>(currentGroups);
        final Set<String> favoritesSnapshot = new HashSet<>(favoriteIds);

        catalogWorker.execute(new Runnable() {
            @Override public void run() {
                if (requestId != contentRequestId) return;
                List<IptvModel> filtered = new ArrayList<>();
                for (int i = 0; i < itemsSnapshot.size(); i++) {
                    if ((i & 255) == 0 && requestId != contentRequestId) return;
                    IptvModel m = itemsSnapshot.get(i);
                    if (!tabSnapshot.equals(m.type)) continue;
                    boolean match;
                    if (K_FAV.equals(groupSnapshot)) match = favoritesSnapshot.contains(m.id);
                    else if (K_CONTINUE.equals(groupSnapshot)) {
                        match = "live".equals(tabSnapshot) ? historyTsFor(m) > 0 : isResumableFor(m);
                    } else if (K_HISTORY.equals(groupSnapshot)) match = historyTsFor(m) > 0;
                    else if (K_RELEASES.equals(groupSnapshot)) match = isReleaseItem(m);
                    else if (K_RECENT_ADDED.equals(groupSnapshot) || K_ALL.equals(groupSnapshot)) match = true;
                    else match = groupSnapshot.equals(m.group);

                    if (!match) continue;
                    if (!querySnapshot.isEmpty() &&
                            !m.title.toLowerCase(Locale.ROOT).contains(querySnapshot) &&
                            !m.group.toLowerCase(Locale.ROOT).contains(querySnapshot)) continue;
                    filtered.add(m);
                }

                if (K_CONTINUE.equals(groupSnapshot) || K_HISTORY.equals(groupSnapshot)) {
                    Collections.sort(filtered, new Comparator<IptvModel>() {
                        @Override public int compare(IptvModel a, IptvModel b) {
                            return Long.compare(historyTsFor(b), historyTsFor(a));
                        }
                    });
                    if ("live".equals(tabSnapshot) && K_CONTINUE.equals(groupSnapshot) && filtered.size() > 15) {
                        filtered = new ArrayList<>(filtered.subList(0, 15));
                    }
                } else if (!"live".equals(tabSnapshot)) {
                    Collections.sort(filtered, new Comparator<IptvModel>() {
                        @Override public int compare(IptvModel a, IptvModel b) {
                            if (sortSnapshot == 1) return Long.compare(a.added, b.added);
                            if (sortSnapshot == 2) return a.title.compareToIgnoreCase(b.title);
                            if (sortSnapshot == 3) return b.title.compareToIgnoreCase(a.title);
                            return Long.compare(b.added, a.added);
                        }
                    });
                    if (K_RECENT_ADDED.equals(groupSnapshot) && filtered.size() > 150) {
                        filtered = new ArrayList<>(filtered.subList(0, 150));
                    }
                }

                final List<IptvModel> result = filtered;
                String label = "Todos";
                for (GroupEntry ge : groupsSnapshot) {
                    if (ge.key.equals(groupSnapshot)) { label = ge.label; break; }
                }
                final String activeLabel = label;
                runOnUiThread(new Runnable() {
                    @Override public void run() {
                        if (isFinishing() || requestId != contentRequestId || showingEpisodes ||
                                !tabSnapshot.equals(activeTab) || !groupSnapshot.equals(activeGroupKey) ||
                                sortSnapshot != sortMode || !querySnapshot.equals(
                                        searchQuery == null ? "" : searchQuery.toLowerCase(Locale.ROOT))) return;
                        currentItems = result;
                        headerTitle.setText(activeLabel);
                        headerSub.setText(result.size() + " item(ns) • Segure OK para favoritar");
                        if ("live".equals(tabSnapshot)) {
                            posterGridView.setVisibility(View.GONE);
                            liveListView.setVisibility(View.VISIBLE);
                            if (liveAdapter == null) liveAdapter = new LiveListAdapter(currentItems);
                            else liveAdapter.setItems(currentItems);
                            if (liveListView.getAdapter() != liveAdapter) liveListView.setAdapter(liveAdapter);
                        } else {
                            liveListView.setVisibility(View.GONE);
                            posterGridView.setVisibility(View.VISIBLE);
                            if (posterAdapter == null) posterAdapter = new PosterGridAdapter(currentItems);
                            else posterAdapter.setItems(currentItems);
                            if (posterGridView.getAdapter() != posterAdapter) posterGridView.setAdapter(posterAdapter);
                        }
                    }
                });
            }
        });
    }

    private void loadEpisodes(final IptvModel seriesItem) {
        final int requestId = ++contentRequestId;
        final String url = prefs.getString("url", "");
        final String user = prefs.getString("user", "");
        final String pass = prefs.getString("pass", "");
        activeSeriesShow = seriesItem;
        headerTitle.setText(seriesItem.title);
        headerSub.setText("Carregando temporadas e episódios...");
        btnSeriesFav.setVisibility(View.VISIBLE);
        updateSeriesFavButton();
        new Thread(new Runnable() {
            @Override public void run() {
                try {
                    final List<IptvModel> eps = XtreamM3uLoader.loadSeriesEpisodes(
                            url, user, pass, seriesItem.seriesId, seriesItem.title);
                    runOnUiThread(new Runnable() {
                        @Override public void run() {
                            if (isFinishing() || requestId != contentRequestId || activeSeriesShow != seriesItem) return;
                            showingEpisodes = true;
                            currentItems = eps;
                            headerTitle.setText(seriesItem.title);
                            headerSub.setText(eps.size() + " episódio(s) • Pressione Voltar para sair da série");
                            posterGridView.setVisibility(View.GONE);
                            liveListView.setVisibility(View.VISIBLE);
                            liveListView.setAdapter(new EpisodeListAdapter(eps));
                            liveListView.requestFocus();
                        }
                    });
                } catch (final Exception e) {
                    runOnUiThread(new Runnable() {
                        @Override public void run() {
                            Toast.makeText(MainActivity.this, "Erro episódios: " + e.getMessage(), Toast.LENGTH_LONG).show();
                        }
                    });
                }
            }
        }).start();
    }

    private void openPlayer(int index, boolean startFromBeginning) {
        if (index < 0 || index >= currentItems.size()) return;
        ArrayList<String> ids = new ArrayList<>();
        ArrayList<String> urls = new ArrayList<>();
        ArrayList<String> titles = new ArrayList<>();
        ArrayList<String> sids = new ArrayList<>();
        ArrayList<String> types = new ArrayList<>();
        for (IptvModel m : currentItems) {
            ids.add(m.id);
            urls.add(m.url);
            titles.add(m.title);
            sids.add(m.seriesId);
            types.add(m.type);
        }
        Intent it = new Intent(this, PlayerActivity.class);
        String queueToken = null;
        if ("movie".equals(types.get(index)) && sids.get(index).isEmpty()) {
            // A large VOD catalog can exceed Binder's transaction buffer.
            // Keep it in the process and send only the selected film as a fallback
            // if Android recreates the activity after killing the process.
            queueToken = VodQueueHandoff.offer(new VodQueueHandoff(
                    ids, urls, titles, sids, types, index));
            it.putExtra("vodQueueToken", queueToken);
            it.putStringArrayListExtra("ids", singleEntry(ids.get(index)));
            it.putStringArrayListExtra("urls", singleEntry(urls.get(index)));
            it.putStringArrayListExtra("titles", singleEntry(titles.get(index)));
            it.putStringArrayListExtra("seriesIds", singleEntry(sids.get(index)));
            it.putStringArrayListExtra("contentTypes", singleEntry(types.get(index)));
            it.putExtra("index", 0);
        } else {
            it.putStringArrayListExtra("ids", ids);
            it.putStringArrayListExtra("urls", urls);
            it.putStringArrayListExtra("titles", titles);
            it.putStringArrayListExtra("seriesIds", sids);
            it.putStringArrayListExtra("contentTypes", types);
            it.putExtra("index", index);
        }
        it.putExtra("startFromBeginning", startFromBeginning);
        try {
            startActivity(it);
        } catch (RuntimeException e) {
            VodQueueHandoff.take(queueToken);
            Toast.makeText(this, "Não foi possível abrir o player.", Toast.LENGTH_LONG).show();
        }
    }

    private static ArrayList<String> singleEntry(String value) {
        ArrayList<String> list = new ArrayList<>(1);
        list.add(value);
        return list;
    }

    private boolean activateFocusedItem(AdapterView<?> adapter) {
        if (adapter == null || !adapter.hasFocus()) return false;
        int position = adapter.getSelectedItemPosition();
        if (position < 0 || position >= adapter.getCount()) return false;
        return adapter.performItemClick(adapter.getSelectedView(), position, adapter.getSelectedItemId());
    }

    // Dsat/Android TV color keys: red=favorite, green=search, yellow=sort, blue=live TV.
    private boolean handleColorKey(int keyCode) {
        if (keyCode == KeyEvent.KEYCODE_PROG_RED) {
            if (showingEpisodes && activeSeriesShow != null) {
                toggleFavorite(activeSeriesShow.id);
                updateSeriesFavButton();
                return true;
            }
            AdapterView<?> adapter = posterGridView.hasFocus() ? posterGridView : liveListView;
            int position = adapter.hasFocus() ? adapter.getSelectedItemPosition() : -1;
            if (position >= 0 && position < currentItems.size()) {
                toggleFavorite(currentItems.get(position).id);
                refreshGroups();
            } else {
                Toast.makeText(this, "Selecione um canal ou título para favoritar", Toast.LENGTH_SHORT).show();
            }
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_PROG_GREEN) {
            showSearchDialog();
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_PROG_YELLOW) {
            if ("live".equals(activeTab)) {
                Toast.makeText(this, "A ordenação está disponível em Filmes e Séries", Toast.LENGTH_SHORT).show();
            } else {
                sortMode = (sortMode + 1) % 4;
                String[] labels = {"⇅ Mais novos", "⇅ Mais antigos", "⇅ A → Z", "⇅ Z → A"};
                btnSort.setText(labels[sortMode]);
                refreshContent();
            }
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_PROG_BLUE) {
            switchTab("live");
            navLive.requestFocus();
            return true;
        }
        return false;
    }

    private boolean moveSelectedItem(int delta) {
        AdapterView<?> adapter = posterGridView.hasFocus() ? posterGridView : liveListView;
        if (!adapter.hasFocus() || adapter.getCount() == 0) return false;
        int next = Math.max(0, Math.min(adapter.getCount() - 1,
                Math.max(0, adapter.getSelectedItemPosition()) + delta));
        adapter.setSelection(next);
        return true;
    }

    @Override
    public boolean onKeyDown(int keyCode, KeyEvent event) {
        if (keyCode == KeyEvent.KEYCODE_SEARCH && event.getRepeatCount() == 0) {
            showSearchDialog();
            return true;
        }
        if (event.getRepeatCount() == 0 && handleColorKey(keyCode)) return true;
        if (keyCode == KeyEvent.KEYCODE_CHANNEL_UP) return moveSelectedItem(-1);
        if (keyCode == KeyEvent.KEYCODE_CHANNEL_DOWN) return moveSelectedItem(1);
        if (keyCode == KeyEvent.KEYCODE_BUTTON_A ||
                keyCode == KeyEvent.KEYCODE_DPAD_CENTER ||
                keyCode == KeyEvent.KEYCODE_ENTER ||
                keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER ||
                keyCode == KeyEvent.KEYCODE_MEDIA_PLAY ||
                keyCode == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE) {
            if (event.getRepeatCount() > 0) return true;
            if (activateFocusedItem(groupListView) ||
                    activateFocusedItem(liveListView) ||
                    activateFocusedItem(posterGridView)) return true;
            View focused = getCurrentFocus();
            if (focused != null && focused.isShown() && focused.isClickable()) {
                focused.performClick();
                return true;
            }
            return true;
        }
        if (keyCode == KeyEvent.KEYCODE_BACK ||
                keyCode == KeyEvent.KEYCODE_ESCAPE ||
                keyCode == KeyEvent.KEYCODE_BUTTON_B) {
            if (keyCode == KeyEvent.KEYCODE_BUTTON_B && event.getRepeatCount() > 0) return true;
            if (showingEpisodes) {
                showingEpisodes = false;
                activeSeriesShow = null;
                btnSeriesFav.setVisibility(View.GONE);
                refreshContent();
                return true;
            }
            if (posterGridView.hasFocus() || liveListView.hasFocus()) {
                groupListView.requestFocus();
                return true;
            }
            if (!"home".equals(activeTab)) {
                switchTab("home");
                navHome.requestFocus();
                return true;
            }
            long now = System.currentTimeMillis();
            if (now - lastBackPressMs < 2500) {
                finish();
            } else {
                lastBackPressMs = now;
                Toast.makeText(this, "Pressione Voltar novamente para sair do Nexo TV", Toast.LENGTH_SHORT).show();
            }
            return true;
        }
        return super.onKeyDown(keyCode, event);
    }

    @Override
    protected void onDestroy() {
        clockHandler.removeCallbacks(clockTick);
        groupsRequestId++;
        contentRequestId++;
        homeRequestId++;
        catalogWorker.shutdownNow();
        super.onDestroy();
    }

    // --- TELA INÍCIO ESTILO APPLE TV+ (HERO + PRATELEIRAS POR CATEGORIA) ---

    private void buildAppleTvHomeView() {
        final int requestId = ++homeRequestId;
        if (cachedHomeData != null) {
            renderAppleTvHomeView(cachedHomeData);
            return;
        }
        final List<IptvModel> snapshot = new ArrayList<>(allItems);
        if (snapshot.isEmpty()) {
            homeContainer.removeAllViews();
            TextView empty = new TextView(this);
            empty.setText("Nenhuma lista IPTV carregada.\nAbra 'Listas IPTV' no menu lateral para adicionar sua lista.");
            empty.setTextColor(Color.parseColor("#B3E5E9F2"));
            empty.setTextSize(16);
            empty.setPadding(dp(16), dp(40), dp(16), dp(20));
            homeContainer.addView(empty);
            return;
        }
        catalogWorker.execute(new Runnable() {
            @Override public void run() {
                final HomeShelfData data = prepareHomeShelfData(snapshot, requestId);
                if (data == null) return;
                runOnUiThread(new Runnable() {
                    @Override public void run() {
                        if (isFinishing() || requestId != homeRequestId || !"home".equals(activeTab)) return;
                        cachedHomeData = data;
                        renderAppleTvHomeView(data);
                    }
                });
            }
        });
    }

    private HomeShelfData prepareHomeShelfData(List<IptvModel> items, int requestId) {
        List<IptvModel> movies = new ArrayList<>();
        List<IptvModel> series = new ArrayList<>();
        List<IptvModel> continueMovies = new ArrayList<>();
        List<IptvModel> continueSeries = new ArrayList<>();
        List<IptvModel> recentLive = new ArrayList<>();
        final Map<IptvModel, Long> historyTimes = new HashMap<>();

        for (int i = 0; i < items.size(); i++) {
            if ((i & 255) == 0 && requestId != homeRequestId) return null;
            IptvModel item = items.get(i);
            long historyTime = historyTsFor(item);
            historyTimes.put(item, historyTime);
            if ("live".equals(item.type)) {
                if (historyTime > 0) recentLive.add(item);
            } else if ("movie".equals(item.type)) {
                movies.add(item);
                if (isResumableFor(item)) continueMovies.add(item);
            } else if ("series".equals(item.type)) {
                series.add(item);
                if (isResumableFor(item)) continueSeries.add(item);
            }
        }

        Comparator<IptvModel> byHistory = new Comparator<IptvModel>() {
            @Override public int compare(IptvModel a, IptvModel b) {
                Long aTime = historyTimes.get(a);
                Long bTime = historyTimes.get(b);
                return Long.compare(bTime == null ? 0L : bTime, aTime == null ? 0L : aTime);
            }
        };
        Comparator<IptvModel> byAdded = new Comparator<IptvModel>() {
            @Override public int compare(IptvModel a, IptvModel b) {
                return Long.compare(b.added, a.added);
            }
        };
        Collections.sort(continueMovies, byHistory);
        Collections.sort(continueSeries, byHistory);
        Collections.sort(recentLive, byHistory);
        Collections.sort(movies, byAdded);
        Collections.sort(series, byAdded);

        List<IptvModel> releaseMovies = new ArrayList<>();
        for (IptvModel movie : movies) {
            if (isReleaseItem(movie)) releaseMovies.add(movie);
            if (releaseMovies.size() >= 18) break;
        }
        if (releaseMovies.isEmpty() && !movies.isEmpty()) {
            releaseMovies.addAll(movies.subList(0, Math.min(18, movies.size())));
        }
        List<IptvModel> releaseSeries = new ArrayList<>();
        for (IptvModel show : series) {
            if (isReleaseItem(show)) releaseSeries.add(show);
            if (releaseSeries.size() >= 18) break;
        }
        if (releaseSeries.isEmpty() && !series.isEmpty()) {
            releaseSeries.addAll(series.subList(0, Math.min(18, series.size())));
        }
        List<IptvModel> heroPool = new ArrayList<>();
        for (int i = 0; i < Math.min(6, releaseMovies.size()); i++) heroPool.add(releaseMovies.get(i));
        for (int i = 0; i < Math.min(4, releaseSeries.size()); i++) heroPool.add(releaseSeries.get(i));
        return new HomeShelfData(movies, series, continueMovies, continueSeries,
                recentLive, releaseMovies, releaseSeries, heroPool);
    }

    private void renderAppleTvHomeView(final HomeShelfData data) {
        homeContainer.removeAllViews();
        final List<IptvModel> movies = data.movies;
        final List<IptvModel> series = data.series;
        final List<IptvModel> contMovies = data.continueMovies;
        final List<IptvModel> contSeries = data.continueSeries;
        final List<IptvModel> recentLive = data.recentLive;
        final List<IptvModel> relMovies = data.releaseMovies;
        final List<IptvModel> relSeries = data.releaseSeries;
        final List<IptvModel> heroPool = data.heroPool;
        // 1. HERO BANNER CINEMATOGRÁFICO
        if (!heroPool.isEmpty()) {
            final IptvModel hero = heroPool.get(Math.abs(heroIndex) % heroPool.size());
            FrameLayout heroBox = new FrameLayout(this);
            heroBox.setBackgroundResource(R.drawable.tv_panel_bg);

            ImageView heroBg = new ImageView(this);
            heroBg.setScaleType(ImageView.ScaleType.CENTER_CROP);
            heroBox.addView(heroBg, new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, dp(200)));
            ImageLoader.load(hero.logoUrl, heroBg, 640, 360);

            View scrim = new View(this);
            GradientDrawable gd = new GradientDrawable(
                    GradientDrawable.Orientation.LEFT_RIGHT,
                    new int[]{Color.parseColor("#EE07080D"), Color.parseColor("#B007080D"), Color.parseColor("#3307080D")});
            scrim.setBackgroundDrawable(gd);
            heroBox.addView(scrim, new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, dp(200)));

            LinearLayout heroContent = new LinearLayout(this);
            heroContent.setOrientation(LinearLayout.VERTICAL);
            heroContent.setGravity(Gravity.CENTER_VERTICAL);
            heroContent.setPadding(dp(22), dp(16), dp(22), dp(16));

            TextView pill = new TextView(this);
            pill.setText("series".equals(hero.type) ? "SÉRIE • LANÇAMENTO" : "FILME • LANÇAMENTO");
            pill.setTextColor(Color.WHITE);
            pill.setTextSize(10);
            pill.setTypeface(null, Typeface.BOLD);
            pill.setBackgroundColor(Color.parseColor("#FF9B6DFF"));
            pill.setPadding(dp(8), dp(3), dp(8), dp(3));
            heroContent.addView(pill, new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT));

            TextView ht = new TextView(this);
            ht.setText(hero.title);
            ht.setTextColor(Color.WHITE);
            ht.setTextSize(22);
            ht.setTypeface(null, Typeface.BOLD);
            ht.setMaxLines(1);
            ht.setEllipsize(TextUtils.TruncateAt.END);
            ht.setPadding(0, dp(6), 0, dp(4));
            heroContent.addView(ht);

            TextView hsub = new TextView(this);
            hsub.setText(hero.synopsis.isEmpty() ? (hero.group + " • Disponível no Nexo TV 4.4") : hero.synopsis);
            hsub.setTextColor(Color.parseColor("#CCE5E9F2"));
            hsub.setTextSize(12);
            hsub.setMaxLines(2);
            hsub.setEllipsize(TextUtils.TruncateAt.END);
            heroContent.addView(hsub);

            LinearLayout hBtns = new LinearLayout(this);
            hBtns.setOrientation(LinearLayout.HORIZONTAL);
            hBtns.setPadding(0, dp(12), 0, 0);
            hBtns.addView(makeSmallPill("▶  Ver Detalhes", new View.OnClickListener() {
                @Override public void onClick(View v) { openHomeItem(hero); }
            }));
            hBtns.addView(makeSmallPill(favoriteIds.contains(hero.id) ? "♥  Favorito" : "♡  Favoritar", new View.OnClickListener() {
                @Override public void onClick(View v) {
                    toggleFavorite(hero.id);
                    buildAppleTvHomeView();
                }
            }));
            hBtns.addView(makeSmallPill("◀", new View.OnClickListener() {
                @Override public void onClick(View v) {
                    heroIndex = (heroIndex - 1 + heroPool.size()) % heroPool.size();
                    buildAppleTvHomeView();
                }
            }));
            hBtns.addView(makeSmallPill("▶", new View.OnClickListener() {
                @Override public void onClick(View v) {
                    heroIndex = (heroIndex + 1) % heroPool.size();
                    buildAppleTvHomeView();
                }
            }));
            heroContent.addView(hBtns);
            heroBox.addView(heroContent, new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, dp(200)));

            LinearLayout.LayoutParams boxLp = new LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, dp(200));
            boxLp.bottomMargin = dp(14);
            homeContainer.addView(heroBox, boxLp);
        }

        // 2. PRATELEIRAS HORIZONTAIS SEPARADAS POR CATEGORIA
        if (!contMovies.isEmpty()) {
            addHomeShelf("Continue Assistindo — Filmes  ›", contMovies, 12, false, "movie", K_CONTINUE);
        }
        if (!contSeries.isEmpty()) {
            addHomeShelf("Continue Assistindo — Séries  ›", contSeries, 12, false, "series", K_CONTINUE);
        }
        if (!recentLive.isEmpty()) {
            addHomeShelf("Canais Assistidos Recentemente  ›", recentLive, 14, false, "live", K_CONTINUE);
        }
        if (!relMovies.isEmpty()) {
            addHomeShelf("Lançamentos — Filmes  ›", relMovies, 16, false, "movie", K_RELEASES);
        }
        if (!relSeries.isEmpty()) {
            addHomeShelf("Lançamentos — Séries  ›", relSeries, 16, false, "series", K_RELEASES);
        }
        if (!movies.isEmpty()) {
            addHomeShelf("Top 10 Filmes  ›", movies, 10, true, "movie", K_ALL);
        }
        if (!series.isEmpty()) {
            addHomeShelf("Top 10 Séries  ›", series, 10, true, "series", K_ALL);
        }
    }

    private void addHomeShelf(
            String title,
            List<IptvModel> items,
            int limit,
            boolean showRank,
            final String targetTab,
            final String targetGroup) {
        Button header = new Button(this);
        header.setText(title);
        header.setAllCaps(false);
        header.setGravity(Gravity.LEFT | Gravity.CENTER_VERTICAL);
        header.setTextSize(15);
        header.setTypeface(null, Typeface.BOLD);
        header.setTextColor(Color.WHITE);
        header.setBackgroundResource(R.drawable.tv_item_selector);
        header.setPadding(dp(10), dp(6), dp(12), dp(6));
        header.setMinimumHeight(dp(32));
        header.setMinHeight(dp(32));
        header.setOnFocusChangeListener(new View.OnFocusChangeListener() {
            @Override public void onFocusChange(View v, boolean hasFocus) {
                ((Button) v).setTextColor(hasFocus ? Color.parseColor("#111114") : Color.WHITE);
            }
        });
        header.setOnClickListener(new View.OnClickListener() {
            @Override public void onClick(View v) {
                activeTab = targetTab;
                activeGroupKey = targetGroup;
                showingEpisodes = false;
                activeSeriesShow = null;
                btnSeriesFav.setVisibility(View.GONE);
                refreshGroups();
            }
        });
        LinearLayout.LayoutParams hlp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        hlp.topMargin = dp(8);
        hlp.bottomMargin = dp(6);
        homeContainer.addView(header, hlp);

        HorizontalScrollView hsv = new HorizontalScrollView(this);
        hsv.setHorizontalScrollBarEnabled(false);
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);

        int count = Math.min(limit, items.size());
        for (int i = 0; i < count; i++) {
            final IptvModel m = items.get(i);
            final int rank = i + 1;
            LinearLayout card = new LinearLayout(this);
            card.setOrientation(LinearLayout.VERTICAL);
            card.setFocusable(true);
            card.setClickable(true);
            card.setBackgroundResource(R.drawable.tv_card_selector);
            card.setPadding(dp(6), dp(6), dp(6), dp(8));
            card.setOnClickListener(new View.OnClickListener() {
                @Override public void onClick(View v) { openHomeItem(m); }
            });

            boolean isLive = "live".equals(m.type);
            int cardW = isLive ? dp(156) : dp(118);
            int imgH = isLive ? dp(88) : dp(158);

            FrameLayout imgHost = new FrameLayout(this);
            ImageView iv = new ImageView(this);
            iv.setScaleType(isLive ? ImageView.ScaleType.FIT_CENTER : ImageView.ScaleType.CENTER_CROP);
            iv.setBackgroundColor(Color.parseColor("#FF181C28"));
            imgHost.addView(iv, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, imgH));
            ImageLoader.load(m.logoUrl, iv, isLive ? 200 : 180, isLive ? 112 : 250);

            if (showRank) {
                TextView rk = new TextView(this);
                rk.setText("#" + rank);
                rk.setTextColor(Color.WHITE);
                rk.setTextSize(12);
                rk.setTypeface(null, Typeface.BOLD);
                rk.setBackgroundColor(Color.parseColor("#CC9B6DFF"));
                rk.setPadding(dp(6), dp(2), dp(6), dp(2));
                imgHost.addView(rk, new FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP | Gravity.LEFT));
            } else if (isLive) {
                TextView lv = new TextView(this);
                lv.setText("AO VIVO");
                lv.setTextColor(Color.WHITE);
                lv.setTextSize(9);
                lv.setTypeface(null, Typeface.BOLD);
                lv.setBackgroundColor(Color.parseColor("#FFE50914"));
                lv.setPadding(dp(5), dp(2), dp(5), dp(2));
                imgHost.addView(lv, new FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP | Gravity.RIGHT));
            }

            int pMs = "series".equals(m.type) ? histPrefs.getInt("pos_ser_" + m.seriesId, 0) : histPrefs.getInt("pos_" + m.id, 0);
            int dMs = "series".equals(m.type) ? histPrefs.getInt("dur_ser_" + m.seriesId, 0) : histPrefs.getInt("dur_" + m.id, 0);
            if (!isLive && pMs >= 5000 && dMs > 0) {
                ProgressBar pb = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
                pb.setMax(100);
                pb.setProgress(Math.min(100, (int) ((pMs * 100L) / dMs)));
                imgHost.addView(pb, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(4), Gravity.BOTTOM));
            }

            card.addView(imgHost, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, imgH));

            TextView tv = new TextView(this);
            tv.setText(m.title);
            tv.setTextColor(Color.WHITE);
            tv.setTextSize(11);
            tv.setTypeface(null, Typeface.BOLD);
            tv.setMaxLines(2);
            tv.setEllipsize(TextUtils.TruncateAt.END);
            tv.setPadding(dp(2), dp(5), dp(2), 0);
            card.addView(tv);

            if (!isLive && pMs >= 5000) {
                TextView sub = new TextView(this);
                sub.setText("Parou em " + PlayerActivity.formatMs(pMs));
                sub.setTextColor(Color.parseColor("#FF5AC8FA"));
                sub.setTextSize(9);
                sub.setSingleLine(true);
                card.addView(sub);
            }

            LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(cardW, ViewGroup.LayoutParams.WRAP_CONTENT);
            clp.rightMargin = dp(10);
            row.addView(card, clp);
        }

        hsv.addView(row);
        homeContainer.addView(hsv, new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
    }

    private void openHomeItem(IptvModel item) {
        if ("series".equals(item.type) && !item.seriesId.isEmpty()) {
            activeTab = "series";
            updateNavHighlight();
            loadEpisodes(item);
        } else if ("movie".equals(item.type)) {
            currentItems = Collections.singletonList(item);
            showMovieDetailDialog(item, 0);
        } else {
            currentItems = Collections.singletonList(item);
            openPlayer(0, false);
        }
    }

    private void showGlobalSearchDialog() {
        final EditText input = new EditText(this);
        input.setHint("Buscar em Canais, Filmes e Séries...");
        input.setSingleLine(true);
        new AlertDialog.Builder(this)
                .setTitle("Busca Global — Nexo TV 4.4")
                .setView(input)
                .setPositiveButton("Buscar", new DialogInterface.OnClickListener() {
                    @Override public void onClick(DialogInterface d, int w) {
                        String q = input.getText().toString().trim().toLowerCase(Locale.ROOT);
                        if (q.isEmpty()) return;
                        final List<IptvModel> hits = new ArrayList<>();
                        final List<String> labels = new ArrayList<>();
                        for (IptvModel m : allItems) {
                            if (m.title.toLowerCase(Locale.ROOT).contains(q)) {
                                hits.add(m);
                                String tag = "live".equals(m.type) ? "[TV] " : ("series".equals(m.type) ? "[Série] " : "[Filme] ");
                                labels.add(tag + m.title);
                                if (hits.size() >= 60) break;
                            }
                        }
                        if (hits.isEmpty()) {
                            Toast.makeText(MainActivity.this, "Nenhum resultado encontrado.", Toast.LENGTH_SHORT).show();
                            return;
                        }
                        new AlertDialog.Builder(MainActivity.this)
                                .setTitle("Resultados (" + hits.size() + ")")
                                .setItems(labels.toArray(new String[0]), new DialogInterface.OnClickListener() {
                                    @Override public void onClick(DialogInterface d2, int which) {
                                        openHomeItem(hits.get(which));
                                    }
                                })
                                .setNegativeButton("Fechar", null)
                                .show();
                    }
                })
                .setNegativeButton("Cancelar", null)
                .show();
    }

    private void showSettingsDialog() {
        int liveC = 0, movC = 0, serC = 0;
        for (IptvModel m : allItems) {
            if ("live".equals(m.type)) liveC++;
            else if ("movie".equals(m.type)) movC++;
            else if ("series".equals(m.type)) serC++;
        }
        final boolean stretch = prefs.getBoolean("stretch_fill", false);
        String[] opts = new String[]{
                "Proporção do Player: " + (stretch ? "Preencher Tela" : "Ajustar Original"),
                "Limpar Histórico de Visualização",
                "Limpar Cache e Recarregar Lista IPTV",
                "Catálogo: " + liveC + " canais • " + movC + " filmes • " + serC + " séries"
        };
        new AlertDialog.Builder(this)
                .setTitle("Ajustes — Nexo TV 4.4")
                .setItems(opts, new DialogInterface.OnClickListener() {
                    @Override public void onClick(DialogInterface d, int which) {
                        if (which == 0) {
                            prefs.edit().putBoolean("stretch_fill", !stretch).apply();
                            Toast.makeText(MainActivity.this,
                                    !stretch ? "Player: Preencher Tela" : "Player: Ajustar Original",
                                    Toast.LENGTH_SHORT).show();
                        } else if (which == 1) {
                            histPrefs.edit().clear().apply();
                            cachedHomeData = null;
                            Toast.makeText(MainActivity.this, "Histórico limpo!", Toast.LENGTH_SHORT).show();
                            refreshGroups();
                        } else if (which == 2) {
                            new File(getFilesDir(), CACHE_FILE).delete();
                            loadSavedPlaylist(true);
                        }
                    }
                })
                .setNegativeButton("Fechar", null)
                .show();
    }

    // --- ADAPTERS MODERNOS DARK GLASS ---

    private class GroupAdapter extends BaseAdapter {
        @Override public int getCount() { return currentGroups.size(); }
        @Override public Object getItem(int pos) { return currentGroups.get(pos); }
        @Override public long getItemId(int pos) { return pos; }
        @Override public View getView(int pos, View cv, ViewGroup parent) {
            GroupEntry ge = currentGroups.get(pos);
            TextView tv;
            TextView cnt;
            LinearLayout row;
            if (cv == null) {
                row = new LinearLayout(MainActivity.this);
                row.setOrientation(LinearLayout.HORIZONTAL);
                row.setGravity(Gravity.CENTER_VERTICAL);
                row.setPadding(dp(10), dp(9), dp(10), dp(9));
                row.setBackgroundResource(R.drawable.tv_item_selector);
                tv = new TextView(MainActivity.this);
                tv.setTextSize(13);
                tv.setSingleLine(true);
                tv.setEllipsize(TextUtils.TruncateAt.END);
                row.addView(tv, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
                cnt = new TextView(MainActivity.this);
                cnt.setTextColor(Color.parseColor("#88E5E9F2"));
                cnt.setTextSize(11);
                cnt.setPadding(dp(6), 0, 0, 0);
                row.addView(cnt);
                row.setTag(new TextView[]{tv, cnt});
            } else {
                row = (LinearLayout) cv;
                TextView[] fields = (TextView[]) row.getTag();
                tv = fields[0];
                cnt = fields[1];
            }
            boolean active = ge.key.equals(activeGroupKey);
            row.setSelected(active);
            tv.setText(ge.label);
            tv.setTextColor(active ? Color.parseColor("#FF5AC8FA") : Color.WHITE);
            tv.setTypeface(null, active ? Typeface.BOLD : Typeface.NORMAL);
            cnt.setText(String.valueOf(ge.count));
            return row;
        }
    }

    private class LiveListAdapter extends BaseAdapter {
        private List<IptvModel> data;
        LiveListAdapter(List<IptvModel> d) { data = d; }
        void setItems(List<IptvModel> next) { data = next; notifyDataSetChanged(); }
        @Override public int getCount() { return data.size(); }
        @Override public Object getItem(int pos) { return data.get(pos); }
        @Override public long getItemId(int pos) { return pos; }
        @Override public View getView(int pos, View cv, ViewGroup parent) {
            IptvModel m = data.get(pos);
            LinearLayout card;
            ImageView logo;
            TextView title;
            TextView subtitle;
            TextView heart;
            if (cv == null) {
                card = new LinearLayout(MainActivity.this);
                card.setOrientation(LinearLayout.HORIZONTAL);
                card.setGravity(Gravity.CENTER_VERTICAL);
                card.setBackgroundResource(R.drawable.tv_card_selector);
                card.setPadding(dp(12), dp(10), dp(14), dp(10));

                logo = new ImageView(MainActivity.this);
                logo.setScaleType(ImageView.ScaleType.FIT_CENTER);
                logo.setBackgroundColor(Color.parseColor("#18FFFFFF"));
                LinearLayout.LayoutParams ilp = new LinearLayout.LayoutParams(dp(54), dp(36));
                ilp.rightMargin = dp(12);
                card.addView(logo, ilp);

                LinearLayout col = new LinearLayout(MainActivity.this);
                col.setOrientation(LinearLayout.VERTICAL);
                title = new TextView(MainActivity.this);
                title.setTextColor(Color.WHITE);
                title.setTextSize(14);
                title.setTypeface(null, Typeface.BOLD);
                title.setSingleLine(true);
                title.setEllipsize(TextUtils.TruncateAt.END);
                col.addView(title);
                subtitle = new TextView(MainActivity.this);
                subtitle.setTextColor(Color.parseColor("#99E5E9F2"));
                subtitle.setTextSize(11);
                subtitle.setSingleLine(true);
                col.addView(subtitle);
                card.addView(col, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
                heart = new TextView(MainActivity.this);
                heart.setText("♥");
                heart.setTextColor(Color.parseColor("#FFFF3B30"));
                heart.setTextSize(16);
                card.addView(heart);
                card.setTag(new View[]{logo, title, subtitle, heart});
            } else {
                card = (LinearLayout) cv;
                View[] fields = (View[]) card.getTag();
                logo = (ImageView) fields[0];
                title = (TextView) fields[1];
                subtitle = (TextView) fields[2];
                heart = (TextView) fields[3];
            }
            title.setText(m.title);
            subtitle.setText("● AO VIVO  •  " + m.group);
            heart.setVisibility(favoriteIds.contains(m.id) ? View.VISIBLE : View.GONE);
            ImageLoader.load(m.logoUrl, logo, 108, 72);
            return card;
        }
    }

    private class EpisodeListAdapter extends BaseAdapter {
        private final List<IptvModel> data;
        EpisodeListAdapter(List<IptvModel> d) { data = d; }
        @Override public int getCount() { return data.size(); }
        @Override public Object getItem(int pos) { return data.get(pos); }
        @Override public long getItemId(int pos) { return pos; }
        @Override public View getView(int pos, View cv, ViewGroup parent) {
            IptvModel ep = data.get(pos);
            LinearLayout card;
            ImageView thumb;
            TextView title;
            TextView badge;
            TextView plot;
            if (cv == null) {
                card = new LinearLayout(MainActivity.this);
                card.setOrientation(LinearLayout.HORIZONTAL);
                card.setGravity(Gravity.CENTER_VERTICAL);
                card.setBackgroundResource(R.drawable.tv_card_selector);
                card.setPadding(dp(10), dp(10), dp(14), dp(10));
                thumb = new ImageView(MainActivity.this);
                thumb.setScaleType(ImageView.ScaleType.CENTER_CROP);
                thumb.setBackgroundColor(Color.parseColor("#FF1B2030"));
                LinearLayout.LayoutParams tlp = new LinearLayout.LayoutParams(dp(116), dp(66));
                tlp.rightMargin = dp(12);
                card.addView(thumb, tlp);
                LinearLayout col = new LinearLayout(MainActivity.this);
                col.setOrientation(LinearLayout.VERTICAL);
                title = new TextView(MainActivity.this);
                title.setTextColor(Color.WHITE);
                title.setTextSize(14);
                title.setTypeface(null, Typeface.BOLD);
                title.setSingleLine(true);
                title.setEllipsize(TextUtils.TruncateAt.END);
                col.addView(title);
                badge = new TextView(MainActivity.this);
                badge.setTextSize(11);
                badge.setTypeface(null, Typeface.BOLD);
                col.addView(badge);
                plot = new TextView(MainActivity.this);
                plot.setTextColor(Color.parseColor("#AAE5E9F2"));
                plot.setTextSize(11);
                plot.setMaxLines(2);
                plot.setEllipsize(TextUtils.TruncateAt.END);
                col.addView(plot);
                card.addView(col, new LinearLayout.LayoutParams(0,
                        ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
                card.setTag(new View[]{thumb, title, badge, plot});
            } else {
                card = (LinearLayout) cv;
                View[] fields = (View[]) card.getTag();
                thumb = (ImageView) fields[0];
                title = (TextView) fields[1];
                badge = (TextView) fields[2];
                plot = (TextView) fields[3];
            }

            int savedPos = histPrefs.getInt("pos_" + ep.id, 0);
            int savedDur = histPrefs.getInt("dur_" + ep.id, 0);
            boolean done = histPrefs.getBoolean("done_" + ep.id, false);
            title.setText(ep.title);
            if (done || savedPos >= 5000) {
                badge.setVisibility(View.VISIBLE);
                badge.setText(done ? "✓ Assistido" : "Parou em " + PlayerActivity.formatMs(savedPos)
                        + (savedDur > 0 ? " / " + PlayerActivity.formatMs(savedDur) : ""));
                badge.setTextColor(done ? Color.parseColor("#FF30D158") : Color.parseColor("#FF5AC8FA"));
            } else {
                badge.setVisibility(View.GONE);
            }
            if (ep.synopsis != null && !ep.synopsis.isEmpty()) {
                plot.setVisibility(View.VISIBLE);
                plot.setText(ep.synopsis);
            } else {
                plot.setVisibility(View.GONE);
            }
            ImageLoader.load(ep.logoUrl, thumb, 220, 124);
            return card;
        }
    }

    private class PosterGridAdapter extends BaseAdapter {
        private List<IptvModel> data;
        PosterGridAdapter(List<IptvModel> d) { data = d; }
        void setItems(List<IptvModel> next) { data = next; notifyDataSetChanged(); }
        @Override public int getCount() { return data.size(); }
        @Override public Object getItem(int pos) { return data.get(pos); }
        @Override public long getItemId(int pos) { return pos; }
        @Override public View getView(int pos, View cv, ViewGroup parent) {
            IptvModel m = data.get(pos);
            LinearLayout card;
            ImageView poster;
            TextView fav;
            ProgressBar progress;
            TextView title;
            TextView subtitle;
            if (cv == null) {
                card = new LinearLayout(MainActivity.this);
                card.setOrientation(LinearLayout.VERTICAL);
                card.setBackgroundResource(R.drawable.tv_card_selector);
                card.setPadding(dp(6), dp(6), dp(6), dp(8));

                FrameLayout imgHost = new FrameLayout(MainActivity.this);
                poster = new ImageView(MainActivity.this);
                poster.setScaleType(ImageView.ScaleType.CENTER_CROP);
                poster.setBackgroundColor(Color.parseColor("#FF181C28"));
                imgHost.addView(poster, new FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, dp(156)));
                fav = new TextView(MainActivity.this);
                fav.setText("♥");
                fav.setTextColor(Color.parseColor("#FFFF3B30"));
                fav.setTextSize(14);
                fav.setPadding(dp(6), dp(2), dp(6), dp(2));
                fav.setBackgroundColor(Color.parseColor("#AA000000"));
                FrameLayout.LayoutParams flp = new FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT,
                        Gravity.TOP | Gravity.RIGHT);
                imgHost.addView(fav, flp);
                progress = new ProgressBar(MainActivity.this, null,
                        android.R.attr.progressBarStyleHorizontal);
                progress.setMax(100);
                FrameLayout.LayoutParams plp = new FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, dp(4), Gravity.BOTTOM);
                imgHost.addView(progress, plp);
                card.addView(imgHost, new LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT, dp(156)));

                title = new TextView(MainActivity.this);
                title.setTextColor(Color.WHITE);
                title.setTextSize(12);
                title.setTypeface(null, Typeface.BOLD);
                title.setMaxLines(2);
                title.setEllipsize(TextUtils.TruncateAt.END);
                title.setPadding(dp(2), dp(6), dp(2), 0);
                card.addView(title);
                subtitle = new TextView(MainActivity.this);
                subtitle.setTextSize(10);
                subtitle.setSingleLine(true);
                subtitle.setPadding(dp(2), dp(2), dp(2), 0);
                card.addView(subtitle);
                card.setTag(new View[]{poster, fav, progress, title, subtitle});
            } else {
                card = (LinearLayout) cv;
                View[] fields = (View[]) card.getTag();
                poster = (ImageView) fields[0];
                fav = (TextView) fields[1];
                progress = (ProgressBar) fields[2];
                title = (TextView) fields[3];
                subtitle = (TextView) fields[4];
            }

            boolean series = "series".equals(m.type);
            int pMs = series ? histPrefs.getInt("pos_ser_" + m.seriesId, 0)
                    : histPrefs.getInt("pos_" + m.id, 0);
            int dMs = series ? histPrefs.getInt("dur_ser_" + m.seriesId, 0)
                    : histPrefs.getInt("dur_" + m.id, 0);
            boolean done = series ? histPrefs.getBoolean("done_ser_" + m.seriesId, false)
                    : histPrefs.getBoolean("done_" + m.id, false);
            fav.setVisibility(favoriteIds.contains(m.id) ? View.VISIBLE : View.GONE);
            boolean hasProgress = done || (pMs >= 5000 && dMs > 0);
            progress.setVisibility(hasProgress ? View.VISIBLE : View.GONE);
            progress.setProgress(done ? 100 : (dMs > 0 ? Math.min(100, (int) ((pMs * 100L) / dMs)) : 0));
            title.setText(m.title);
            if (done || pMs >= 5000) {
                subtitle.setVisibility(View.VISIBLE);
                subtitle.setText(done ? "✓ Assistido" : "Parou em " + PlayerActivity.formatMs(pMs));
                subtitle.setTextColor(done ? Color.parseColor("#FF30D158") : Color.parseColor("#FF5AC8FA"));
            } else {
                subtitle.setVisibility(View.GONE);
            }
            ImageLoader.load(m.logoUrl, poster, 180, 260);
            return card;
        }
    }
}
