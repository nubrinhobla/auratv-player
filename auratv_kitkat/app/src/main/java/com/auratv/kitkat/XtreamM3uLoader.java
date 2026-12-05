package com.auratv.kitkat;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.Socket;
import java.net.URL;
import java.net.URLEncoder;
import java.net.UnknownHostException;
import java.security.SecureRandom;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import javax.net.ssl.HostnameVerifier;
import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSession;
import javax.net.ssl.SSLSocket;
import javax.net.ssl.SSLSocketFactory;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

public class XtreamM3uLoader {
    private static final Map<String, String> dohCache = new ConcurrentHashMap<>();
    private static SSLSocketFactory kitkatTls12Factory;

    static {
        try {
            TrustManager[] trustAll = new TrustManager[]{
                new X509TrustManager() {
                    @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
                    @Override public void checkClientTrusted(X509Certificate[] c, String a) {}
                    @Override public void checkServerTrusted(X509Certificate[] c, String a) {}
                }
            };
            SSLContext sc = SSLContext.getInstance("TLSv1.2");
            sc.init(null, trustAll, new SecureRandom());
            kitkatTls12Factory = new Tls12SocketFactory(sc.getSocketFactory());
        } catch (Exception ignored) {}
    }

    private static final HostnameVerifier TRUST_ALL_HOSTS = new HostnameVerifier() {
        @Override public boolean verify(String hostname, SSLSession session) { return true; }
    };

    private static class Tls12SocketFactory extends SSLSocketFactory {
        private static final String[] PROTOCOLS = {"TLSv1.2", "TLSv1.1", "TLSv1"};
        private final SSLSocketFactory delegate;
        Tls12SocketFactory(SSLSocketFactory base) { this.delegate = base; }
        @Override public String[] getDefaultCipherSuites() { return delegate.getDefaultCipherSuites(); }
        @Override public String[] getSupportedCipherSuites() { return delegate.getSupportedCipherSuites(); }
        private Socket patch(Socket s) {
            if (s instanceof SSLSocket) {
                try { ((SSLSocket) s).setEnabledProtocols(PROTOCOLS); } catch (Exception ignored) {}
            }
            return s;
        }
        @Override public Socket createSocket(Socket s, String host, int port, boolean autoClose) throws IOException {
            return patch(delegate.createSocket(s, host, port, autoClose));
        }
        @Override public Socket createSocket(String host, int port) throws IOException {
            return patch(delegate.createSocket(host, port));
        }
        @Override public Socket createSocket(String host, int port, InetAddress localHost, int localPort) throws IOException {
            return patch(delegate.createSocket(host, port, localHost, localPort));
        }
        @Override public Socket createSocket(InetAddress host, int port) throws IOException {
            return patch(delegate.createSocket(host, port));
        }
        @Override public Socket createSocket(InetAddress address, int port, InetAddress localAddress, int localPort) throws IOException {
            return patch(delegate.createSocket(address, port, localAddress, localPort));
        }
    }

    public static String normalizeUrl(String raw) {
        if (raw == null) return "";
        String s = raw.trim().replace(" ", "");
        if (!s.isEmpty() && !s.startsWith("http://") && !s.startsWith("https://")) {
            s = "http://" + s;
        }
        return s;
    }

    /**
     * Resolve domínio via DNS-over-HTTPS (Cloudflare 1.1.1.1 / Google 8.8.8.8) usando IP direto
     * quando o DNS do receptor/operadora bloqueia domínios IPTV (.top, .xyz, etc.).
     */
    public static String resolveViaDoh(String host) {
        if (host == null || host.isEmpty()) return null;
        if (dohCache.containsKey(host)) return dohCache.get(host);
        String[] endpoints = new String[]{
            "https://1.1.1.1/dns-query?name=" + host + "&type=A",
            "https://8.8.8.8/resolve?name=" + host + "&type=A"
        };
        for (String ep : endpoints) {
            try {
                HttpURLConnection c = (HttpURLConnection) new URL(ep).openConnection();
                if (c instanceof HttpsURLConnection && kitkatTls12Factory != null) {
                    ((HttpsURLConnection) c).setSSLSocketFactory(kitkatTls12Factory);
                    ((HttpsURLConnection) c).setHostnameVerifier(TRUST_ALL_HOSTS);
                }
                c.setConnectTimeout(6000);
                c.setReadTimeout(6000);
                c.setRequestProperty("Accept", "application/dns-json");
                BufferedReader br = new BufferedReader(new InputStreamReader(c.getInputStream(), "UTF-8"));
                StringBuilder sb = new StringBuilder();
                String line;
                while ((line = br.readLine()) != null) sb.append(line);
                br.close();
                c.disconnect();
                JSONObject json = new JSONObject(sb.toString());
                JSONArray ans = json.optJSONArray("Answer");
                if (ans != null) {
                    for (int i = 0; i < ans.length(); i++) {
                        JSONObject a = ans.getJSONObject(i);
                        if (a.optInt("type", 0) == 1) {
                            String ip = a.optString("data", "").trim();
                            if (!ip.isEmpty()) {
                                dohCache.put(host, ip);
                                return ip;
                            }
                        }
                    }
                }
            } catch (Exception ignored) {}
        }
        return null;
    }

    /**
     * Substitui o host por IP resolvido via DoH caso o DNS do sistema tenha falhado antes.
     */
    public static String resolveStreamUrlIfNeeded(String urlStr) {
        try {
            URL u = new URL(urlStr);
            String cachedIp = dohCache.get(u.getHost());
            if (cachedIp != null) {
                return replaceHostWithIp(u, cachedIp);
            }
        } catch (Exception ignored) {}
        return urlStr;
    }

    private static String replaceHostWithIp(URL u, String ip) {
        StringBuilder sb = new StringBuilder();
        sb.append(u.getProtocol()).append("://").append(ip);
        if (u.getPort() > 0) sb.append(":").append(u.getPort());
        sb.append(u.getFile());
        return sb.toString();
    }

    public static HttpURLConnection openConnectionWithFallback(String urlStr, int connectMs, int readMs) throws Exception {
        String currentUrl = normalizeUrl(urlStr);
        String originalHost = null;
        for (int redirect = 0; redirect < 5; redirect++) {
            URL u = new URL(currentUrl);
            String host = u.getHost();
            String cachedIp = dohCache.get(host);
            String targetUrl = cachedIp != null ? replaceHostWithIp(u, cachedIp) : currentUrl;
            String hostHeader = cachedIp != null ? host : originalHost;

            HttpURLConnection conn;
            try {
                conn = openSingle(targetUrl, hostHeader, connectMs, readMs);
                int code = conn.getResponseCode();
                if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
                    String loc = conn.getHeaderField("Location");
                    conn.disconnect();
                    if (loc == null || loc.isEmpty()) break;
                    currentUrl = new URL(u, loc).toString();
                    originalHost = null;
                    continue;
                }
                return conn;
            } catch (UnknownHostException uhe) {
                String ip = resolveViaDoh(host);
                if (ip == null) {
                    throw new IOException("Servidor \"" + host + "\" não encontrado (verifique se o endereço da lista está digitado corretamente ou se há internet no aparelho).");
                }
                originalHost = host;
                conn = openSingle(replaceHostWithIp(u, ip), host, connectMs, readMs);
                int code = conn.getResponseCode();
                if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308) {
                    String loc = conn.getHeaderField("Location");
                    conn.disconnect();
                    if (loc == null || loc.isEmpty()) break;
                    currentUrl = new URL(u, loc).toString();
                    originalHost = null;
                    continue;
                }
                return conn;
            }
        }
        throw new IOException("Muitos redirecionamentos ao abrir " + urlStr);
    }

    private static HttpURLConnection openSingle(String urlStr, String hostHeader, int connectMs, int readMs) throws IOException {
        HttpURLConnection conn = (HttpURLConnection) new URL(urlStr).openConnection();
        if (conn instanceof HttpsURLConnection && kitkatTls12Factory != null) {
            ((HttpsURLConnection) conn).setSSLSocketFactory(kitkatTls12Factory);
            ((HttpsURLConnection) conn).setHostnameVerifier(TRUST_ALL_HOSTS);
        }
        conn.setInstanceFollowRedirects(false);
        conn.setConnectTimeout(connectMs);
        conn.setReadTimeout(readMs);
        conn.setRequestProperty("User-Agent", "VLC/3.0.20 LibVLC/3.0.20");
        conn.setRequestProperty("Accept", "*/*");
        if (hostHeader != null && !hostHeader.isEmpty()) {
            conn.setRequestProperty("Host", hostHeader);
        }
        return conn;
    }

    public static String httpGet(String urlStr) throws Exception {
        HttpURLConnection conn = openConnectionWithFallback(urlStr, 15000, 35000);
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
        String base = normalizeUrl(serverUrl);
        while (base.endsWith("/")) base = base.substring(0, base.length() - 1);
        String eu = URLEncoder.encode(user.trim(), "UTF-8");
        String ep = URLEncoder.encode(pass.trim(), "UTF-8");
        List<IptvModel> all = new ArrayList<>();

        // 1. TV ao Vivo
        Map<String, String> liveCats = fetchCats(base + "/player_api.php?username=" + eu + "&password=" + ep + "&action=get_live_categories");
        JSONArray liveArr = new JSONArray(httpGet(base + "/player_api.php?username=" + eu + "&password=" + ep + "&action=get_live_streams"));
        for (int i = 0; i < liveArr.length(); i++) {
            JSONObject o = liveArr.getJSONObject(i);
            String sid = o.optString("stream_id", "");
            String name = o.optString("name", "Canal " + sid);
            String cat = liveCats.containsKey(o.optString("category_id")) ? liveCats.get(o.optString("category_id")) : "TV ao Vivo";
            String icon = o.optString("stream_icon", "");
            all.add(new IptvModel("live_" + sid, name, base + "/live/" + user.trim() + "/" + pass.trim() + "/" + sid + ".ts", cat, "live", i, "", "", icon));
        }

        // 2. Filmes (VOD)
        Map<String, String> vodCats = fetchCats(base + "/player_api.php?username=" + eu + "&password=" + ep + "&action=get_vod_categories");
        JSONArray vodArr = new JSONArray(httpGet(base + "/player_api.php?username=" + eu + "&password=" + ep + "&action=get_vod_streams"));
        for (int i = 0; i < vodArr.length(); i++) {
            JSONObject o = vodArr.getJSONObject(i);
            String sid = o.optString("stream_id", "");
            String ext = o.optString("container_extension", "mp4");
            String name = o.optString("name", "Filme " + sid);
            String cat = vodCats.containsKey(o.optString("category_id")) ? vodCats.get(o.optString("category_id")) : "Filmes";
            long added = parseLongSafe(o.optString("added", sid));
            String icon = o.optString("stream_icon", "");
            all.add(new IptvModel("vod_" + sid, name, base + "/movie/" + user.trim() + "/" + pass.trim() + "/" + sid + "." + ext, cat, "movie", added, "", "", icon));
        }

        // 3. Séries
        Map<String, String> serCats = fetchCats(base + "/player_api.php?username=" + eu + "&password=" + ep + "&action=get_series_categories");
        JSONArray serArr = new JSONArray(httpGet(base + "/player_api.php?username=" + eu + "&password=" + ep + "&action=get_series"));
        for (int i = 0; i < serArr.length(); i++) {
            JSONObject o = serArr.getJSONObject(i);
            String sid = o.optString("series_id", "");
            String name = o.optString("name", "Série " + sid);
            String cat = serCats.containsKey(o.optString("category_id")) ? serCats.get(o.optString("category_id")) : "Séries";
            long added = parseLongSafe(o.optString("last_modified", sid));
            String plot = o.optString("plot", "");
            String cover = o.optString("cover", "");
            all.add(new IptvModel("ser_" + sid, name, "", cat, "series", added, plot, sid, cover));
        }

        return all;
    }

    public static List<IptvModel> loadSeriesEpisodes(String serverUrl, String user, String pass, String seriesId, String showTitle) throws Exception {
        String base = normalizeUrl(serverUrl);
        while (base.endsWith("/")) base = base.substring(0, base.length() - 1);
        String eu = URLEncoder.encode(user.trim(), "UTF-8");
        String ep = URLEncoder.encode(pass.trim(), "UTF-8");
        JSONObject root = new JSONObject(httpGet(base + "/player_api.php?username=" + eu + "&password=" + ep + "&action=get_series_info&series_id=" + seriesId));
        List<IptvModel> eps = new ArrayList<>();
        Object epObj = root.opt("episodes");
        if (epObj instanceof JSONObject) {
            JSONObject map = (JSONObject) epObj;
            Iterator<String> keys = map.keys();
            while (keys.hasNext()) {
                String seasonKey = keys.next();
                int sNum = (int) parseLongSafe(seasonKey);
                JSONArray arr = map.optJSONArray(seasonKey);
                if (arr == null) continue;
                for (int i = 0; i < arr.length(); i++) {
                    JSONObject epJson = arr.getJSONObject(i);
                    String id = epJson.optString("id", "");
                    String ext = epJson.optString("container_extension", "mp4");
                    int eNum = (int) parseLongSafe(epJson.optString("episode_num", String.valueOf(i + 1)));
                    String title = "T" + seasonKey + " E" + eNum + " — " + epJson.optString("title", "Episódio " + eNum);
                    JSONObject info = epJson.optJSONObject("info");
                    String plot = info != null ? info.optString("plot", "") : "";
                    String thumb = info != null ? info.optString("movie_image", "") : "";
                    eps.add(new IptvModel("ep_" + id, title, base + "/series/" + user.trim() + "/" + pass.trim() + "/" + id + "." + ext, showTitle, "movie", i, plot, seriesId, thumb, sNum, eNum));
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
        String curLogo = "";
        int idx = 0;
        for (String raw : lines) {
            String line = raw.trim();
            if (line.startsWith("#EXTINF:")) {
                curGroup = extractAttr(line, "group-title", "Geral");
                curLogo = extractAttr(line, "tvg-logo", "");
                int comma = line.lastIndexOf(',');
                if (comma >= 0) curTitle = line.substring(comma + 1).trim();
            } else if (!line.isEmpty() && !line.startsWith("#")) {
                String type = (line.contains("/movie/") || line.endsWith(".mp4") || line.endsWith(".mkv")) ? "movie" : "live";
                out.add(new IptvModel("m3u_" + idx, curTitle, line, curGroup, type, idx, "", "", curLogo));
                idx++;
            }
        }
        return out;
    }

    private static String extractAttr(String line, String attr, String fallback) {
        String key = attr + "=\"";
        int start = line.indexOf(key);
        if (start >= 0) {
            int end = line.indexOf("\"", start + key.length());
            if (end > start) return line.substring(start + key.length(), end);
        }
        return fallback;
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
