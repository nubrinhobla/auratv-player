package com.nexotv.kitkat;

import org.json.JSONObject;

public class IptvModel {
    public String id;
    public String title;
    public String url;
    public String group;
    public String type; // "live", "movie", "series"
    public long added;
    public String synopsis;
    public String seriesId;
    public String logoUrl;
    public int seasonNum;
    public int episodeNum;

    public IptvModel(
            String id,
            String title,
            String url,
            String group,
            String type,
            long added,
            String synopsis,
            String seriesId,
            String logoUrl) {
        this(id, title, url, group, type, added, synopsis, seriesId, logoUrl, 0, 0);
    }

    public IptvModel(
            String id,
            String title,
            String url,
            String group,
            String type,
            long added,
            String synopsis,
            String seriesId,
            String logoUrl,
            int seasonNum,
            int episodeNum) {
        this.id = id != null ? id : "";
        this.title = title != null ? title : "";
        this.url = url != null ? url : "";
        this.group = group != null ? group : "Geral";
        this.type = type != null ? type : "live";
        this.added = added;
        this.synopsis = synopsis != null ? synopsis : "";
        this.seriesId = seriesId != null ? seriesId : "";
        this.logoUrl = logoUrl != null ? logoUrl : "";
        this.seasonNum = seasonNum;
        this.episodeNum = episodeNum;
    }

    public JSONObject toJson() {
        JSONObject o = new JSONObject();
        try {
            o.put("id", id);
            o.put("t", title);
            o.put("u", url);
            o.put("g", group);
            o.put("tp", type);
            o.put("a", added);
            if (!synopsis.isEmpty()) o.put("s", synopsis);
            if (!seriesId.isEmpty()) o.put("sid", seriesId);
            if (!logoUrl.isEmpty()) o.put("l", logoUrl);
        } catch (Exception ignored) {}
        return o;
    }

    public static IptvModel fromJson(JSONObject o) {
        return new IptvModel(
                o.optString("id", ""),
                o.optString("t", ""),
                o.optString("u", ""),
                o.optString("g", "Geral"),
                o.optString("tp", "live"),
                o.optLong("a", 0L),
                o.optString("s", ""),
                o.optString("sid", ""),
                o.optString("l", ""));
    }
}
