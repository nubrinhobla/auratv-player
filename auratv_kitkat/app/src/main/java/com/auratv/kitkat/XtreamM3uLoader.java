package com.auratv.kitkat;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Map;

public class XtreamM3uLoader {

    public static String httpGet(String urlStr) throws Exception {
        URL u = new URL(urlStr);
        HttpURLConnection conn = (HttpURLConnection) u.openConnection();
        conn.setConnectTimeout(15000);
        conn.setReadTimeout(30000);
        conn.setRequestProperty("User-Agent", "VLC/3.0.20 LibVLC/3.0.20");
        BufferedReader br = new BufferedReader(new InputStreamReader(conn.getInputStream(), "UTF-8"));
        StringBuilder sb = new StringBuilder();
        String line;
        while ((line = br.readLine()) != null) {
            sb.append(line).append('\n');
        }
        br.close();
        conn.disconnect();
        return sb.toString();
    }

    public static List<IptvModel> loadXtream(String serverUrl, String user, String pass) throws Exception {
        String base = serverUrl.trim();
        while (base.endsWith("/")) base = base.substring(0, base.length() - 1);
        List<IptvModel> all = new ArrayList<>();

        // 1. Live
        Map<String, String> liveCats = fetchCats(base + "/player_api.php?username=" + user + "&password=" + pass + "&action=get_live_categories");
        JSONArray liveArr = new JSONArray(httpGet(base + "/player_api.php?username=" + user + "&password=" + pass + "&action=get_live_streams"));
        for (int i = 0; i < liveArr.length(); i++) {
            JSONObject o = liveArr.getJSONObject(i);
            String sid = o.optString("stream_id", "");
            String name = o.optString("name", "Canal " + sid);
            String cat = liveCats.containsKey(o.optString("category_id")) ? liveCats.get(o.optString("category_id")) : "TV ao Vivo";
            all.add(new IptvModel("live_" + sid, name, base + "/live/" + user + "/" + pass + "/" + sid + ".ts", cat, "live", i, "", ""));
        }

        // 2. Movies
        Map<String, String> vodCats = fetchCats(base + "/player_api.php?username=" + user + "&password=" + pass + "&action=get_vod_categories");
        JSONArray vodArr = new JSONArray(httpGet(base + "/player_api.php?username=" + user + "&password=" + pass + "&action=get_vod_streams"));
        for (int i = 0; i < vodArr.length(); i++) {
            JSONObject o = vodArr.getJSONObject(i);
            String sid = o.optString("stream_id", "");
            String ext = o.optString("container_extension", "mp4");
            String name = o.optString("name", "Filme " + sid);
            String cat = vodCats.containsKey(o.optString("category_id")) ? vodCats.get(o.optString("category_id")) : "Filmes";
            long added = parseLongSafe(o.optString("added", sid));
            all.add(new IptvModel("vod_" + sid, name, base + "/movie/" + user + "/" + pass + "/" + sid + "." + ext, cat, "movie", added, "", ""));
        }

        // 3. Series
        Map<String, String> serCats = fetchCats(base + "/player_api.php?username=" + user + "&password=" + pass + "&action=get_series_categories");
        JSONArray serArr = new JSONArray(httpGet(base + "/player_api.php?username=" + user + "&password=" + pass + "&action=get_series"));
        for (int i = 0; i < serArr.length(); i++) {
            JSONObject o = serArr.getJSONObject(i);
            String sid = o.optString("series_id", "");
            String name = o.optString("name", "Série " + sid);
            String cat = serCats.containsKey(o.optString("category_id")) ? serCats.get(o.optString("category_id")) : "Séries";
            long added = parseLongSafe(o.optString("last_modified", sid));
            String plot = o.optString("plot", "");
            all.add(new IptvModel("ser_" + sid, name, "", cat, "series", added, plot, sid));
        }

        return all;
    }

    public static List<IptvModel> loadSeriesEpisodes(String serverUrl, String user, String pass, String seriesId, String showTitle) throws Exception {
        String base = serverUrl.trim();
        while (base.endsWith("/")) base = base.substring(0, base.length() - 1);
        JSONObject root = new JSONObject(httpGet(base + "/player_api.php?username=" + user + "&password=" + pass + "&action=get_series_info&series_id=" + seriesId));
        List<IptvModel> eps = new ArrayList<>();
        Object epObj = root.opt("episodes");
        if (epObj instanceof JSONObject) {
            JSONObject map = (JSONObject) epObj;
            Iterator<String> keys = map.keys();
            while (keys.hasNext()) {
                String seasonKey = keys.next();
                JSONArray arr = map.optJSONArray(seasonKey);
                if (arr == null) continue;
                for (int i = 0; i < arr.length(); i++) {
                    JSONObject ep = arr.getJSONObject(i);
                    String id = ep.optString("id", "");
                    String ext = ep.optString("container_extension", "mp4");
                    String title = "T" + seasonKey + "E" + ep.optString("episode_num", String.valueOf(i + 1)) + " - " + ep.optString("title", "Episódio");
                    JSONObject info = ep.optJSONObject("info");
                    String plot = info != null ? info.optString("plot", "") : "";
                    eps.add(new IptvModel("ep_" + id, title, base + "/series/" + user + "/" + pass + "/" + id + "." + ext, showTitle, "movie", i, plot, ""));
                }
            }
        }
        return eps;
    }

    public static List<IptvModel> loadM3u(String m3uUrl) throws Exception {
        String text = httpGet(m3uUrl);
        List<IptvModel> out = new ArrayList<>();
        String[] lines = text.split("\r?\n");
        String curTitle = "Canal";
        String curGroup = "Geral";
        int idx = 0;
        for (String raw : lines) {
            String line = raw.trim();
            if (line.startsWith("#EXTINF:")) {
                int gStart = line.indexOf("group-title=\"");
                if (gStart >= 0) {
                    int gEnd = line.indexOf("\"", gStart + 13);
                    if (gEnd > gStart) curGroup = line.substring(gStart + 13, gEnd);
                }
                int comma = line.lastIndexOf(',');
                if (comma >= 0) curTitle = line.substring(comma + 1).trim();
            } else if (!line.isEmpty() && !line.startsWith("#")) {
                String type = (line.contains("/movie/") || line.endsWith(".mp4") || line.endsWith(".mkv")) ? "movie" : "live";
                out.add(new IptvModel("m3u_" + idx, curTitle, line, curGroup, type, idx, "", ""));
                idx++;
            }
        }
        return out;
    }

    private static Map<String, String> fetchCats(String url) {
        Map<String, String> map = new HashMap<>();
        try {
            JSONArray arr = new JSONArray(httpGet(url));
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.getJSONObject(i);
                map.put(o.optString("category_id"), o.optString("category_name", "Geral"));
            }
        } catch (Exception ignored) {}
        return map;
    }

    private static long parseLongSafe(String s) {
        try { return Long.parseLong(s.trim()); } catch (Exception e) { return 0L; }
    }
}
