package com.auratv.kitkat;

public class IptvModel {
    public String id;
    public String title;
    public String url;
    public String group;
    public String type; // "live", "movie", "series"
    public long added;
    public String synopsis;
    public String seriesId;

    public IptvModel(String id, String title, String url, String group, String type, long added, String synopsis, String seriesId) {
        this.id = id;
        this.title = title;
        this.url = url;
        this.group = group;
        this.type = type;
        this.added = added;
        this.synopsis = synopsis;
        this.seriesId = seriesId;
    }
}
