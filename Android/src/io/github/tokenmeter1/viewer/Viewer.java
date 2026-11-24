package io.github.tokenmeter1.viewer;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.List;

/**
 * This phone as a viewer of one mesh: who it is (the id and key it was given when it paired) and where the mesh's
 * machines answer, the one that answered last first. A viewer reads and changes nothing; every service checks that
 * on every request (App/MeshViewers.swift), whatever this app does.
 */
final class Viewer {
    final String id, token, name;
    final List<String> addresses;

    Viewer(String id, String token, String name, List<String> addresses) {
        this.id = id;
        this.token = token;
        this.name = name;
        this.addresses = addresses;
    }

    Viewer with(List<String> addresses) { return new Viewer(id, token, name, addresses); }

    /** `host:port` as `http://host:port`; an address that already names its scheme is kept. */
    static String base(String address) {
        String trimmed = address.trim();
        while (trimmed.endsWith("/")) trimmed = trimmed.substring(0, trimmed.length() - 1);
        return trimmed.startsWith("http://") || trimmed.startsWith("https://") ? trimmed : "http://" + trimmed;
    }

    private static SharedPreferences prefs(Context context) { return context.getSharedPreferences("viewer", Context.MODE_PRIVATE); }

    static Viewer load(Context context) {
        String text = prefs(context).getString("viewer", null);
        if (text == null) return null;
        try {
            JSONObject o = new JSONObject(text);
            JSONArray list = o.getJSONArray("addresses");
            List<String> addresses = new ArrayList<>();
            for (int i = 0; i < list.length(); i++) addresses.add(list.getString(i));
            return new Viewer(o.getString("id"), o.getString("token"), o.optString("name"), addresses);
        } catch (Exception e) {
            return null;
        }
    }

    static void save(Context context, Viewer viewer) {
        SharedPreferences.Editor edit = prefs(context).edit();
        if (viewer == null) {
            edit.remove("viewer");
        } else {
            try {
                edit.putString("viewer", new JSONObject().put("id", viewer.id).put("token", viewer.token)
                        .put("name", viewer.name).put("addresses", new JSONArray(viewer.addresses)).toString());
            } catch (Exception ignored) {
                return;
            }
        }
        edit.apply();
    }
}
