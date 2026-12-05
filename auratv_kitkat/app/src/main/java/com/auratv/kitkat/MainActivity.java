package com.auratv.kitkat;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.DialogInterface;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Color;
import android.os.Bundle;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.AdapterView;
import android.widget.ArrayAdapter;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.TextView;
import android.widget.Toast;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

public class MainActivity extends Activity {
    private static final String PREFS = "auratv_kitkat_prefs";
    private List<IptvModel> allItems = new ArrayList<>();
    private List<String> currentGroups = new ArrayList<>();
    private List<IptvModel> currentItems = new ArrayList<>();
    private String activeTab = "live"; // live, movie, series
    private String activeGroup = "Todos";
    private boolean showingEpisodes = false;
    private long lastBackPressMs = 0;

    private ListView groupListView;
    private ListView contentListView;
    private TextView headerTitle;
    private SharedPreferences prefs;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        prefs = getSharedPreferences(PREFS, MODE_PRIVATE);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.HORIZONTAL);
        root.setBackgroundColor(Color.parseColor("#050608"));
        root.setPadding(16, 16, 16, 16);

        // Coluna 1: Menu Principal (TV ao Vivo, Filmes, Séries, Listas IPTV)
        LinearLayout navCol = new LinearLayout(this);
        navCol.setOrientation(LinearLayout.VERTICAL);
        navCol.setBackgroundColor(Color.parseColor("#14161D"));
        navCol.setPadding(12, 16, 12, 16);

        TextView brand = new TextView(this);
        brand.setText("AuraTV 4.4");
        brand.setTextColor(Color.WHITE);
        brand.setTextSize(19);
        brand.setPadding(8, 4, 8, 16);
        navCol.addView(brand);

        navCol.addView(makeNavButton("TV ao Vivo", new View.OnClickListener() {
            @Override public void onClick(View v) { activeTab = "live"; showingEpisodes = false; refreshGroups(); }
        }));
        navCol.addView(makeNavButton("Filmes", new View.OnClickListener() {
            @Override public void onClick(View v) { activeTab = "movie"; showingEpisodes = false; refreshGroups(); }
        }));
        navCol.addView(makeNavButton("Séries", new View.OnClickListener() {
            @Override public void onClick(View v) { activeTab = "series"; showingEpisodes = false; refreshGroups(); }
        }));
        navCol.addView(makeNavButton("Listas IPTV", new View.OnClickListener() {
            @Override public void onClick(View v) { showPlaylistDialog(); }
        }));
        navCol.addView(makeNavButton("Atualizar", new View.OnClickListener() {
            @Override public void onClick(View v) { loadSavedPlaylist(); }
        }));

        root.addView(navCol, new LinearLayout.LayoutParams(210, ViewGroup.LayoutParams.MATCH_PARENT));

        // Coluna 2: Grupos
        groupListView = new ListView(this);
        groupListView.setBackgroundColor(Color.parseColor("#0E1016"));
        groupListView.setDividerHeight(6);
        groupListView.setPadding(8, 8, 8, 8);
        LinearLayout.LayoutParams glp = new LinearLayout.LayoutParams(250, ViewGroup.LayoutParams.MATCH_PARENT);
        glp.leftMargin = 12;
        root.addView(groupListView, glp);

        // Coluna 3: Canais / Filmes / Séries / Episódios
        LinearLayout rightCol = new LinearLayout(this);
        rightCol.setOrientation(LinearLayout.VERTICAL);
        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.MATCH_PARENT, 1f);
        rlp.leftMargin = 12;

        headerTitle = new TextView(this);
        headerTitle.setText("AuraTV KitKat (Next UHD) — Configure sua lista em Listas IPTV");
        headerTitle.setTextColor(Color.WHITE);
        headerTitle.setTextSize(18);
        headerTitle.setPadding(12, 8, 12, 12);
        rightCol.addView(headerTitle);

        contentListView = new ListView(this);
        contentListView.setDividerHeight(6);
        rightCol.addView(contentListView, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));
        root.addView(rightCol, rlp);

        setContentView(root);

        groupListView.setOnItemClickListener(new AdapterView.OnItemClickListener() {
            @Override public void onItemClick(AdapterView<?> parent, View view, int pos, long id) {
                if (pos >= 0 && pos < currentGroups.size()) {
                    activeGroup = currentGroups.get(pos);
                    showingEpisodes = false;
                    refreshContent();
                    contentListView.requestFocus();
                }
            }
        });

        contentListView.setOnItemClickListener(new AdapterView.OnItemClickListener() {
            @Override public void onItemClick(AdapterView<?> parent, View view, int pos, long id) {
                if (pos < 0 || pos >= currentItems.size()) return;
                final IptvModel item = currentItems.get(pos);
                if ("series".equals(item.type) && !item.seriesId.isEmpty()) {
                    loadEpisodes(item);
                } else {
                    openPlayer(pos);
                }
            }
        });

        if (prefs.getString("url", "").isEmpty()) {
            showPlaylistDialog();
        } else {
            loadSavedPlaylist();
        }
    }

    private Button makeNavButton(String label, View.OnClickListener listener) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        b.setTextColor(Color.WHITE);
        b.setBackgroundResource(R.drawable.tv_item_selector);
        b.setOnClickListener(listener);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = 8;
        b.setLayoutParams(lp);
        return b;
    }

    private void showPlaylistDialog() {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(24, 16, 24, 8);

        final EditText urlInput = new EditText(this);
        urlInput.setHint("URL Xtream (http://...) ou Link M3U");
        urlInput.setText(prefs.getString("url", ""));
        box.addView(urlInput);

        final EditText userInput = new EditText(this);
        userInput.setHint("Usuário Xtream (vazio para M3U)");
        userInput.setText(prefs.getString("user", ""));
        box.addView(userInput);

        final EditText passInput = new EditText(this);
        passInput.setHint("Senha Xtream (vazio para M3U)");
        passInput.setText(prefs.getString("pass", ""));
        box.addView(passInput);

        new AlertDialog.Builder(this)
                .setTitle("Configurar Lista IPTV (Xtream / M3U)")
                .setView(box)
                .setPositiveButton("Salvar e Carregar", new DialogInterface.OnClickListener() {
                    @Override public void onClick(DialogInterface dialog, int which) {
                        prefs.edit()
                                .putString("url", urlInput.getText().toString().trim())
                                .putString("user", userInput.getText().toString().trim())
                                .putString("pass", passInput.getText().toString().trim())
                                .apply();
                        loadSavedPlaylist();
                    }
                })
                .setNegativeButton("Cancelar", null)
                .show();
    }

    private void loadSavedPlaylist() {
        final String url = prefs.getString("url", "");
        final String user = prefs.getString("user", "");
        final String pass = prefs.getString("pass", "");
        if (url.isEmpty()) return;
        headerTitle.setText("Carregando lista IPTV...");

        new Thread(new Runnable() {
            @Override public void run() {
                try {
                    final List<IptvModel> loaded = (!user.isEmpty() && !pass.isEmpty())
                            ? XtreamM3uLoader.loadXtream(url, user, pass)
                            : XtreamM3uLoader.loadM3u(url);
                    runOnUiThread(new Runnable() {
                        @Override public void run() {
                            allItems = loaded;
                            refreshGroups();
                            Toast.makeText(MainActivity.this, loaded.size() + " itens carregados!", Toast.LENGTH_SHORT).show();
                        }
                    });
                } catch (final Exception e) {
                    runOnUiThread(new Runnable() {
                        @Override public void run() {
                            headerTitle.setText("Erro ao carregar lista: " + e.getMessage());
                        }
                    });
                }
            }
        }).start();
    }

    private void loadEpisodes(final IptvModel show) {
        final String url = prefs.getString("url", "");
        final String user = prefs.getString("user", "");
        final String pass = prefs.getString("pass", "");
        headerTitle.setText("Carregando episódios de " + show.title + "...");
        new Thread(new Runnable() {
            @Override public void run() {
                try {
                    final List<IptvModel> eps = XtreamM3uLoader.loadSeriesEpisodes(url, user, pass, show.seriesId, show.title);
                    runOnUiThread(new Runnable() {
                        @Override public void run() {
                            showingEpisodes = true;
                            currentItems = eps;
                            headerTitle.setText(show.title + " (" + eps.size() + " episódios)");
                            bindContentList();
                        }
                    });
                } catch (final Exception e) {
                    runOnUiThread(new Runnable() {
                        @Override public void run() {
                            Toast.makeText(MainActivity.this, "Erro episódios: " + e.getMessage(), Toast.LENGTH_SHORT).show();
                        }
                    });
                }
            }
        }).start();
    }

    private void refreshGroups() {
        Set<String> set = new LinkedHashSet<>();
        set.add("Todos");
        for (IptvModel m : allItems) {
            if (activeTab.equals(m.type)) set.add(m.group);
        }
        currentGroups = new ArrayList<>(set);
        activeGroup = "Todos";
        groupListView.setAdapter(makeSimpleAdapter(currentGroups));
        refreshContent();
    }

    private void refreshContent() {
        List<IptvModel> list = new ArrayList<>();
        for (IptvModel m : allItems) {
            if (!activeTab.equals(m.type)) continue;
            if ("Todos".equals(activeGroup) || activeGroup.equals(m.group)) list.add(m);
        }
        if (!"live".equals(activeTab)) {
            Collections.sort(list, new Comparator<IptvModel>() {
                @Override public int compare(IptvModel a, IptvModel b) {
                    return Long.compare(b.added, a.added);
                }
            });
        }
        currentItems = list;
        headerTitle.setText(activeGroup + " (" + list.size() + ")");
        bindContentList();
    }

    private void bindContentList() {
        List<String> labels = new ArrayList<>();
        for (IptvModel m : currentItems) {
            labels.add(m.synopsis != null && !m.synopsis.isEmpty() ? m.title + "\n" + m.synopsis : m.title);
        }
        contentListView.setAdapter(makeSimpleAdapter(labels));
    }

    private ArrayAdapter<String> makeSimpleAdapter(List<String> data) {
        return new ArrayAdapter<String>(this, android.R.layout.simple_list_item_1, data) {
            @Override public View getView(int position, View convertView, ViewGroup parent) {
                TextView tv = (TextView) super.getView(position, convertView, parent);
                tv.setTextColor(Color.WHITE);
                tv.setTextSize(14);
                tv.setMaxLines(2);
                tv.setBackgroundResource(R.drawable.tv_item_selector);
                tv.setPadding(16, 12, 16, 12);
                return tv;
            }
        };
    }

    private void openPlayer(int idx) {
        ArrayList<String> urls = new ArrayList<>();
        ArrayList<String> titles = new ArrayList<>();
        for (IptvModel m : currentItems) {
            urls.add(m.url);
            titles.add(m.title);
        }
        Intent it = new Intent(this, PlayerActivity.class);
        it.putStringArrayListExtra("urls", urls);
        it.putStringArrayListExtra("titles", titles);
        it.putExtra("index", idx);
        startActivity(it);
    }

    @Override
    public boolean onKeyDown(int keyCode, KeyEvent event) {
        if (keyCode == KeyEvent.KEYCODE_BACK) {
            if (showingEpisodes) {
                showingEpisodes = false;
                refreshContent();
                return true;
            }
            if (contentListView.hasFocus()) {
                groupListView.requestFocus();
                return true;
            }
            long now = System.currentTimeMillis();
            if (now - lastBackPressMs < 2500) {
                finish();
                return true;
            }
            lastBackPressMs = now;
            Toast.makeText(this, "Pressione Voltar novamente para sair do AuraTV", Toast.LENGTH_SHORT).show();
            return true;
        }
        return super.onKeyDown(keyCode, event);
    }
}
