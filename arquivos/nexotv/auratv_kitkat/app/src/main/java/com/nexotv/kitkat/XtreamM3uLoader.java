package com.nexotv.kitkat;

import android.util.JsonReader;
import android.util.JsonToken;
import java.io.BufferedInputStream;
import java.io.InputStream;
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

public class XtreamM3uLoader {
    private static final Map<String, String> dohCache = new ConcurrentHashMap<>();
    private static SSLSocketFactory kitkatTls12Factory;

    static {
        try {
            // Mantém as CAs confiáveis do Android; habilita TLS moderno sem aceitar qualquer certificado.
            SSLContext sc = SSLContext.getInstance("TLSv1.2");
            sc.init(null, null, null);
            kitkatTls12Factory = new Tls12SocketFactory(sc.getSocketFactory());
        } catch (Exception ignored) {}
    }

    private static HostnameVerifier verifierForHost(final String expectedHost) {
        final HostnameVerifier platformVerifier = HttpsURLConnection.getDefaultHostnameVerifier();
        return new HostnameVerifier() {
            @Override public boolean verify(String hostname, SSLSession session) {
                return platformVerifier.verify(expectedHost, session);
            }
        };
    }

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
                    HttpsURLConnection secure = (HttpsURLConnection) c;
                    String dohHost = ep.startsWith("https://1.1.1.1/")
                            ? "cloudflare-dns.com" : "dns.google";
                    secure.setSSLSocketFactory(kitkatTls12Factory);
                    secure.setHostnameVerifier(verifierForHost(dohHost));
                    secure.setRequestProperty("Host", dohHost);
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
            HttpsURLConnection secure = (HttpsURLConnection) conn;
            secure.setSSLSocketFactory(kitkatTls12Factory);
            // Em conexões via IP (fallback DNS), valide o certificado contra o host original.
            if (hostHeader != null && !hostHeader.isEmpty()) {
                secure.setHostnameVerifier(verifierForHost(hostHeader));
            }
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

    public interface ProgressCallback {
        void onProgress(String msg);
    }

    private static String readNextAsString(JsonReader reader) throws IOException {
        JsonToken tok = reader.peek();
        if (tok == JsonToken.NULL) {
            reader.nextNull();
            return "";
        }
        if (tok == JsonToken.STRING || tok == JsonToken.NUMBER) {
            return reader.nextString();
        }
        if (tok == JsonToken.BOOLEAN) {
            return String.valueOf(reader.nextBoolean());
        }
        reader.skipValue();
        return "";
    }

    /**
     * Carrega lista Xtream via streaming JsonReader (usa menos de 4MB de RAM mesmo com 40.000+ itens,
     * evitando OutOfMemoryError no Android 4.4 KitKat / Next UHD).
     */
    public static List<IptvModel> loadXtream(String serverUrl, String user, String pass, ProgressCallback cb) throws Exception {
        String base = normalizeUrl(serverUrl);
        while (base.endsWith("/")) base = base.substring(0, base.length() - 1);
        String uClean = user.trim();
        String pClean = pass.trim();
        String eu = URLEncoder.encode(uClean, "UTF-8");
        String ep = URLEncoder.encode(pClean, "UTF-8");
        List<IptvModel> all = new ArrayList<>(4096);

        // 1. TV ao Vivo
        if (cb != null) cb.onProgress("Baixando canais ao vivo...");
        Map<String, String> liveCats = fetchCats(base + "/player_api.php?username=" + eu + "&password=" + ep + "&action=get_live_categories");
        streamXtreamArray(base + "/player_api.php?username=" + eu + "&password=" + ep + "&action=get_live_streams",
                "live", base, uClean, pClean, liveCats, all, cb);

        // 2. Filmes (VOD)
        if (cb != null) cb.onProgress("Baixando filmes...");
        Map<String, String> vodCats = fetchCats(base + "/player_api.php?username=" + eu + "&password=" + ep + "&action=get_vod_categories");
        streamXtreamArray(base + "/player_api.php?username=" + eu + "&password=" + ep + "&action=get_vod_streams",
                "movie", base, uClean, pClean, vodCats, all, cb);

        // 3. Séries
        if (cb != null) cb.onProgress("Baixando séries...");
        Map<String, String> serCats = fetchCats(base + "/player_api.php?username=" + eu + "&password=" + ep + "&action=get_series_categories");
        streamXtreamArray(base + "/player_api.php?username=" + eu + "&password=" + ep + "&action=get_series",
                "series", base, uClean, pClean, serCats, all, cb);

        return all;
    }

    private static void streamXtreamArray(
            String urlStr,
            String kind,
            String base,
            String user,
            String pass,
            Map<String, String> cats,
            List<IptvModel> out,
            ProgressCallback cb) throws Exception {
        HttpURLConnection conn = openConnectionWithFallback(urlStr, 15000, 45000);
        InputStream raw = new BufferedInputStream(conn.getInputStream(), 32768);
        JsonReader r = new JsonReader(new InputStreamReader(raw, "UTF-8"));
        r.setLenient(true);
        try {
            if (r.peek() != JsonToken.BEGIN_ARRAY) {
                r.skipValue();
                return;
            }
            r.beginArray();
            int idx = 0;
            while (r.hasNext()) {
                if (r.peek() != JsonToken.BEGIN_OBJECT) {
                    r.skipValue();
                    continue;
                }
                String sid = "";
                String alternateVodId = "";
                String name = "";
                String catId = "";
                String ext = "mp4";
                String addedStr = "";
                String icon = "";
                String plot = "";
                r.beginObject();
                while (r.hasNext()) {
                    String k = r.nextName();
                    if ("stream_id".equals(k) || "series_id".equals(k)) {
                        sid = readNextAsString(r);
                    } else if ("movie".equals(kind) && ("vod_id".equals(k) || "id".equals(k))) {
                        String candidate = readNextAsString(r);
                        if (alternateVodId.isEmpty() || "vod_id".equals(k)) alternateVodId = candidate;
                    } else if ("name".equals(k) || ("movie".equals(kind) && "title".equals(k))) {
                        name = readNextAsString(r);
                    } else if ("category_id".equals(k)) {
                        catId = readNextAsString(r);
                    } else if ("category_ids".equals(k)) {
                        if (r.peek() == JsonToken.BEGIN_ARRAY) {
                            r.beginArray();
                            while (r.hasNext()) {
                                String cid = readNextAsString(r);
                                if (catId.isEmpty() && !cid.isEmpty()) catId = cid;
                            }
                            r.endArray();
                        } else {
                            r.skipValue();
                        }
                    } else if ("container_extension".equals(k)) {
                        String v = readNextAsString(r);
                        if (!v.isEmpty()) ext = v;
                    } else if ("added".equals(k) || "last_modified".equals(k)) {
                        addedStr = readNextAsString(r);
                    } else if ("stream_icon".equals(k) || "cover".equals(k)) {
                        icon = readNextAsString(r);
                    } else if ("plot".equals(k)) {
                        plot = readNextAsString(r);
                    } else {
                        r.skipValue();
                    }
                }
                r.endObject();

                String cat = cats.containsKey(catId) ? cats.get(catId) : ("live".equals(kind) ? "TV ao Vivo" : ("movie".equals(kind) ? "Filmes" : "Séries"));
                if ("live".equals(kind)) {
                    out.add(new IptvModel("live_" + sid, name.isEmpty() ? "Canal " + sid : name,
                            base + "/live/" + user + "/" + pass + "/" + sid + ".ts", cat, "live", idx, "", "", icon));
                } else if ("movie".equals(kind)) {
                    if (sid.trim().isEmpty() || "null".equalsIgnoreCase(sid.trim())) sid = alternateVodId;
                    sid = sid.trim();
                    if (sid.isEmpty() || "null".equalsIgnoreCase(sid) || "0".equals(sid)) continue;
                    long added = parseLongSafe(addedStr.isEmpty() ? sid : addedStr);
                    out.add(new IptvModel("vod_" + sid, name.isEmpty() ? "Filme " + sid : name,
                            LegacyVodUrl.movie(base, user, pass, sid, ext), cat, "movie", added, "", "", icon));
                } else {
                    long added = parseLongSafe(addedStr.isEmpty() ? sid : addedStr);
                    out.add(new IptvModel("ser_" + sid, name.isEmpty() ? "Série " + sid : name,
                            "", cat, "series", added, plot, sid, icon));
                }
                idx++;
                if (cb != null && idx % 3000 == 0) {
                    cb.onProgress("Carregando " + ("live".equals(kind) ? "canais" : ("movie".equals(kind) ? "filmes" : "séries")) + " (" + idx + ")...");
                }
            }
            r.endArray();
        } finally {
            try { r.close(); } catch (Exception ignored) {}
            conn.disconnect();
        }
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

    public static List<IptvModel> loadM3u(String m3uUrl, ProgressCallback cb) throws Exception {
        HttpURLConnection conn = openConnectionWithFallback(m3uUrl, 15000, 45000);
        BufferedReader br = new BufferedReader(new InputStreamReader(new BufferedInputStream(conn.getInputStream(), 32768), "UTF-8"));
        List<IptvModel> out = new ArrayList<>(2048);
        String curTitle = "Canal";
        String curGroup = "Geral";
        String curLogo = "";
        int idx = 0;
        try {
            String raw;
            while ((raw = br.readLine()) != null) {
                String line = raw.trim();
                if (line.startsWith("#EXTINF:")) {
                    curGroup = extractAttr(line, "group-title", "Geral");
                    curLogo = extractAttr(line, "tvg-logo", "");
                    int comma = line.lastIndexOf(',');
                    if (comma >= 0) curTitle = line.substring(comma + 1).trim();
                } else if (line.startsWith("#EXTGRP:")) {
                    String eg = line.substring(8).trim();
                    if (!eg.isEmpty()) curGroup = eg;
                } else if (!line.isEmpty() && !line.startsWith("#")) {
                    String lu = line.toLowerCase();
                    String lg = curGroup.toLowerCase();
                    String lt = curTitle.toLowerCase();
                    boolean isVodExt = LegacyVodUrl.isVodExtension(line);
                    boolean is24h = lg.contains("24h") || lt.contains("24h") || lg.contains("canais");
                    String type;
                    if (lu.contains("/live/")) type = "live";
                    else if (lu.contains("/movie/") || lu.contains("/vod/")) type = "movie";
                    else if (lu.contains("/series/")) type = "movie";
                    else if (!isVodExt && is24h) type = "live";
                    else if (isVodExt) type = "movie";
                    else type = "live";
                    out.add(new IptvModel("m3u_" + idx, curTitle, line, curGroup, type, idx, "", "", curLogo));
                    idx++;
                    if (cb != null && idx % 3000 == 0) {
                        cb.onProgress("Carregando lista M3U (" + idx + " itens)...");
                    }
                }
            }
        } finally {
            try { br.close(); } catch (Exception ignored) {}
            conn.disconnect();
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
