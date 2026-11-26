package io.github.tokenmeter1.viewer;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/** Asking a machine of the mesh, as a viewer. Never on the main thread. */
final class Mesh {
    /** What a request got: its status (0 when the machine didn't answer), its body and the cookie it set. */
    static final class Answer {
        final int status;
        final String body, cookie;
        Answer(int status, String body, String cookie) { this.status = status; this.body = body; this.cookie = cookie; }
    }

    static Answer ask(String url, String method, String body, Viewer viewer) { return ask(url, method, body, viewer, null); }

    /** With `headers` added, such as the built-in Tailscale node's (Tailnet). */
    static Answer ask(String url, String method, String body, Viewer viewer, java.util.Map<String, String> headers) {
        try {
            URL target = new URL(url);
            HttpURLConnection connection = (HttpURLConnection) target.openConnection();
            connection.setRequestMethod(method);
            connection.setConnectTimeout(5000);
            connection.setReadTimeout(10000);
            connection.setInstanceFollowRedirects(false);
            if (viewer != null) sign(connection, method, target, viewer);
            if (headers != null) for (java.util.Map.Entry<String, String> h : headers.entrySet()) connection.setRequestProperty(h.getKey(), h.getValue());
            if (body != null) {
                connection.setDoOutput(true);
                connection.setRequestProperty("Content-Type", "application/json");
                try (OutputStream out = connection.getOutputStream()) { out.write(body.getBytes(StandardCharsets.UTF_8)); }
            }
            int status = connection.getResponseCode();
            InputStream in = status >= 200 && status < 300 ? connection.getInputStream() : connection.getErrorStream();
            String text = in == null ? "" : read(in);
            return new Answer(status, text, connection.getHeaderField("Set-Cookie"));
        } catch (Exception e) {
            return new Answer(0, String.valueOf(e.getMessage()), null);
        }
    }

    private static String read(InputStream in) throws java.io.IOException {
        try (InputStream stream = in) {
            java.io.ByteArrayOutputStream all = new java.io.ByteArrayOutputStream();
            byte[] chunk = new byte[8192];
            for (int n; (n = stream.read(chunk)) > 0; ) all.write(chunk, 0, n);
            return all.toString("UTF-8");
        }
    }

    /**
     * Signs a request the way members sign theirs: an HMAC-SHA256, with the viewer's key, of the method, the path with
     * its query, the time and the viewer's id, one to a line. The key itself never crosses the network after pairing.
     */
    private static void sign(HttpURLConnection connection, String method, URL url, Viewer viewer) throws Exception {
        String path = url.getPath().isEmpty() ? "/" : url.getPath();
        String target = url.getQuery() == null ? path : path + "?" + url.getQuery();
        String time = String.valueOf(System.currentTimeMillis() / 1000);
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(viewer.token.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
        byte[] sum = mac.doFinal((method.toUpperCase() + "\n" + target + "\n" + time + "\n" + viewer.id).getBytes(StandardCharsets.UTF_8));
        StringBuilder hex = new StringBuilder();
        for (byte b : sum) hex.append(String.format("%02x", b));
        connection.setRequestProperty("x-tokenmeter-viewer", viewer.id);
        connection.setRequestProperty("x-tokenmeter-time", time);
        connection.setRequestProperty("x-tokenmeter-sign", hex.toString());
    }

    /** Every member's addresses from a /viewer/pair or GET /viewer answer, after `first`, the one that answered. */
    static List<String> addresses(JSONObject answer, String first) {
        List<String> list = new ArrayList<>();
        list.add(first);
        JSONArray members = answer.optJSONArray("members");
        if (members == null) return list;
        for (int i = 0; i < members.length(); i++) {
            JSONArray found = members.optJSONObject(i) == null ? null : members.optJSONObject(i).optJSONArray("addresses");
            if (found == null) continue;
            for (int j = 0; j < found.length(); j++) {
                String address = found.optString(j);
                if (!address.isEmpty() && !list.contains(address)) list.add(address);
            }
        }
        return list;
    }

    /**
     * The addresses to try once the machine at `failed` (all of its addresses) stopped answering: the same list with
     * those last, so the other machines are asked first and it is tried again only after every one of them.
     */
    static List<String> after(List<String> addresses, List<String> failed) {
        List<String> list = new ArrayList<>(), last = new ArrayList<>();
        for (String address : addresses) (failed.contains(address) ? last : list).add(address);
        list.addAll(last);
        return list;
    }

    /** The answering machine's own addresses in its GET /viewer answer (the member marked `me`), after `asked`. */
    static List<String> own(JSONObject answer, String asked) {
        List<String> list = new ArrayList<>();
        list.add(asked);
        JSONArray members = answer == null ? null : answer.optJSONArray("members");
        for (int i = 0; members != null && i < members.length(); i++) {
            JSONObject member = members.optJSONObject(i);
            if (member == null || !member.optBoolean("me")) continue;
            JSONArray found = member.optJSONArray("addresses");
            for (int j = 0; found != null && j < found.length(); j++) if (!list.contains(found.optString(j))) list.add(found.optString(j));
        }
        return list;
    }

    /** The machine and code in a pairing link, `http://studio:7733/view/#pair=123456`, or null. */
    static String[] pairing(String link) {
        try {
            URL url = new URL(link);
            Matcher code = Pattern.compile("pair=(\\d{6})").matcher(link);
            if (!code.find()) return null;
            String port = url.getPort() > 0 ? ":" + url.getPort() : "";
            String address = "https".equals(url.getProtocol()) ? "https://" + url.getHost() + port : url.getHost() + port;
            return new String[] { address, code.group(1) };
        } catch (Exception e) {
            return null;
        }
    }
}
