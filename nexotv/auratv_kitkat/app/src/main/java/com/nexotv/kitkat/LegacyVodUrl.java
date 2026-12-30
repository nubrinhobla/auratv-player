package com.nexotv.kitkat;

import java.io.UnsupportedEncodingException;
import java.net.URLEncoder;
import java.util.Locale;

final class LegacyVodUrl {
    static String movie(String base, String user, String password, String id, String extension)
            throws UnsupportedEncodingException {
        String ext = extension == null ? "" : extension.trim().replaceFirst("^\\.+", "").toLowerCase(Locale.ROOT);
        if (!ext.matches("[a-z0-9]{1,10}") || "null".equals(ext) || "false".equals(ext) || "undefined".equals(ext)) ext = "mp4";
        return base + "/movie/" + segment(user) + "/" + segment(password) + "/" + segment(id) + "." + ext;
    }
    private static String segment(String value) throws UnsupportedEncodingException {
        return URLEncoder.encode(value, "UTF-8").replace("+", "%20");
    }

    static boolean isVodExtension(String url) {
        String path = url.split("[?#]", 2)[0].toLowerCase(Locale.ROOT);
        return path.endsWith(".mp4") || path.endsWith(".mkv") || path.endsWith(".avi")
                || path.endsWith(".mov") || path.endsWith(".m4v") || path.endsWith(".webm");
    }
}
