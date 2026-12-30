package com.nexotv.kitkat;

import java.util.ArrayList;
import java.util.UUID;

/** Avoid serializing an entire VOD catalog into Android's limited Binder transaction. */
final class VodQueueHandoff {
    final ArrayList<String> ids, urls, titles, seriesIds, contentTypes;
    final int index;
    private static String token;
    private static VodQueueHandoff pending;

    VodQueueHandoff(ArrayList<String> ids, ArrayList<String> urls,
                    ArrayList<String> titles, ArrayList<String> seriesIds,
                    ArrayList<String> contentTypes, int index) {
        this.ids = ids;
        this.urls = urls;
        this.titles = titles;
        this.seriesIds = seriesIds;
        this.contentTypes = contentTypes;
        this.index = index;
    }

    static synchronized String offer(VodQueueHandoff queue) {
        token = UUID.randomUUID().toString();
        pending = queue;
        return token;
    }

    static synchronized VodQueueHandoff take(String expectedToken) {
        if (expectedToken == null || !expectedToken.equals(token)) return null;
        VodQueueHandoff queue = pending;
        pending = null;
        token = null;
        return queue;
    }
}
