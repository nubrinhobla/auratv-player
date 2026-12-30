package com.nexotv.kitkat;

import java.util.ArrayList;

/**
 * Pure JVM regression smoke test. Compile with LegacyVodUrl/VodQueueHandoff,
 * then run com.nexotv.kitkat.LegacyVodSmoke. No IPTV server or Android runtime.
 */
public final class LegacyVodSmoke {
    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }
    public static void main(String[] args) throws Exception {
        String url = LegacyVodUrl.movie("https://example.invalid/panel", "user+1", "x/y?#", "101", ".MKV");
        check(url.equals("https://example.invalid/panel/movie/user%2B1/x%2Fy%3F%23/101.mkv"), "URL encoding");
        check(LegacyVodUrl.movie("http://example.invalid", "u", "p", "102", "").endsWith("102.mp4"), "Default extension");
        check(LegacyVodUrl.movie("http://example.invalid", "u", "p", "103", "mp4?bad").endsWith("103.mp4"), "Invalid extension");
        check(LegacyVodUrl.movie("http://example.invalid", "u", "p", "104", "null").endsWith("104.mp4"), "Null extension");
        check(LegacyVodUrl.isVodExtension("https://example.invalid/file.MP4?token=abc"), "M3U query");
        check(!LegacyVodUrl.isVodExtension("https://example.invalid/live.m3u8?name=abc.mp4"), "Avoid false VOD");
        ArrayList<String> values = new ArrayList<>();
        for (int i = 0; i < 40000; i++) values.add("item " + i);
        VodQueueHandoff queue = new VodQueueHandoff(values, values, values, values, values, 39999);
        String token = VodQueueHandoff.offer(queue);
        check(VodQueueHandoff.take("unknown") == null, "Wrong token");
        VodQueueHandoff retrieved = VodQueueHandoff.take(token);
        check(retrieved == queue && retrieved.index == 39999 && retrieved.urls.size() == 40000, "Large queue retained");
        check(VodQueueHandoff.take(token) == null, "Queue consumed only once");
        System.out.println("PASS: VOD URL, M3U extension, large queue, token lifecycle");
    }
}
