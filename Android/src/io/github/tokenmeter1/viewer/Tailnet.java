package io.github.tokenmeter1.viewer;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Build;

import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.File;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.HashMap;
import java.util.Map;

/**
 * Tokenmeter's own Tailscale node, for a phone without the Tailscale app, or one whose only VPN slot another app
 * holds. It is the program in Android/tailnet, built into the app as lib/<abi>/libtailnet.so, which joins the
 * tailnet as a node of its own in userspace (no VPN, no root) and passes the app's requests to a machine of the mesh
 * through 127.0.0.1. Only this app's requests: each carries a key made for each run, which no other app has.
 * Switched on by the person ("Use Built-in Tailscale"); off, the app reaches the machines as before.
 */
final class Tailnet {
    /** What the node says about itself: Starting, NeedsLogin (with the sign-in link), Running, Stopped or Failed. */
    static final class Status {
        final String state, authURL, name, address, problem;
        Status(String state, String authURL, String name, String address, String problem) {
            this.state = state; this.authURL = authURL; this.name = name; this.address = address; this.problem = problem;
        }
        boolean running() { return "Running".equals(state); }
        boolean needsLogin() { return "NeedsLogin".equals(state) && authURL != null && !authURL.isEmpty(); }
    }

    private static Process process;
    private static int port;
    private static String key;
    private static volatile Status status = new Status("Stopped", null, null, null, null);

    private static SharedPreferences prefs(Context context) { return context.getSharedPreferences("tailnet", Context.MODE_PRIVATE); }

    /** The program, when this build of the app carries it (build.sh adds it when Go is installed). */
    static File program(Context context) { return new File(context.getApplicationInfo().nativeLibraryDir, "libtailnet.so"); }

    static boolean available(Context context) { return program(context).isFile(); }

    /** Whether the person chose the built-in node. */
    static boolean wanted(Context context) { return available(context) && prefs(context).getBoolean("on", false); }

    static void want(Context context, boolean on) {
        prefs(context).edit().putBoolean("on", on).apply();
        if (!on) stop();
    }

    /** An auth key from the Tailscale admin console, which signs the node in without the sign-in page. */
    static void authKey(Context context, String value) {
        prefs(context).edit().putString("authKey", value == null ? "" : value.trim()).apply();
        stop();
    }

    static Status status() { return status; }

    /** The node's name on the tailnet: "tokenmeter-" and the phone's model, such as tokenmeter-pixel-8. */
    static String hostname() {
        String model = Build.MODEL == null ? "phone" : Build.MODEL.toLowerCase(java.util.Locale.ROOT).replaceAll("[^a-z0-9]+", "-");
        model = model.replaceAll("^-+|-+$", "");
        String name = "tokenmeter-" + (model.isEmpty() ? "phone" : model);
        return name.length() > 40 ? name.substring(0, 40).replaceAll("-+$", "") : name;
    }

    /**
     * Starts the node if it isn't running and waits up to `waitMillis` until it is Running or needs signing in.
     * Never on the main thread. Returns what it says then.
     */
    static Status ready(Context context, long waitMillis) {
        synchronized (Tailnet.class) {
            if (process == null || !process.isAlive()) launch(context);
        }
        long until = System.currentTimeMillis() + waitMillis;
        while (System.currentTimeMillis() < until) {
            Status now = status;
            if (now.running() && port > 0) {
                // On the tailnet now: an auth key isn't needed again, so it isn't kept.
                prefs(context).edit().remove("authKey").apply();
                return now;
            }
            if (now.needsLogin() && port > 0) return now;
            if ("Failed".equals(now.state)) return now;
            try { Thread.sleep(250); } catch (InterruptedException e) { break; }
        }
        return status;
    }

    private static void launch(Context context) {
        port = 0;
        byte[] random = new byte[24];
        new SecureRandom().nextBytes(random);
        StringBuilder hex = new StringBuilder();
        for (byte b : random) hex.append(String.format("%02x", b));
        key = hex.toString();
        File dir = new File(context.getFilesDir(), "tailnet");
        dir.mkdirs();
        status = new Status("Starting", null, null, null, null);
        try {
            ProcessBuilder builder = new ProcessBuilder(program(context).getAbsolutePath(), "-dir", dir.getAbsolutePath(), "-hostname", hostname());
            Map<String, String> environment = builder.environment();
            environment.put("TAILNET_KEY", key);
            environment.put("HOME", dir.getAbsolutePath());
            String authKey = prefs(context).getString("authKey", "");
            if (!authKey.isEmpty()) environment.put("TAILNET_AUTHKEY", authKey);
            builder.redirectError(new File(dir, "tailnet.log"));
            Process started = builder.start();
            process = started;
            Thread reader = new Thread(() -> read(started), "tailnet");
            reader.setDaemon(true);
            reader.start();
        } catch (Exception e) {
            status = new Status("Failed", null, null, null, "Couldn't start the built-in Tailscale: " + e.getMessage());
        }
    }

    /** Its lines: {"event":"listening","port":n} and {"event":"state",…}. */
    private static void read(Process from) {
        try (BufferedReader lines = new BufferedReader(new InputStreamReader(from.getInputStream(), StandardCharsets.UTF_8))) {
            for (String line; (line = lines.readLine()) != null; ) {
                try {
                    JSONObject o = new JSONObject(line);
                    if ("listening".equals(o.optString("event"))) port = o.optInt("port");
                    if ("state".equals(o.optString("event"))) {
                        status = new Status(o.optString("state"), o.optString("authURL", null), o.optString("name", null),
                                            o.optString("address", null), o.optString("problem", null));
                    }
                } catch (Exception ignored) {
                    // Not a line of ours.
                }
            }
        } catch (Exception ignored) {
            // It ended.
        }
        if (process == from) status = new Status("Stopped", null, null, null, status.problem);
    }

    static synchronized void stop() {
        if (process != null) process.destroy();
        process = null;
        port = 0;
        status = new Status("Stopped", null, null, null, null);
    }

    /** Where the app asks through the node. */
    static String base() { return "http://127.0.0.1:" + port; }

    /** The headers a request through the node carries: this run's key, and the machine it goes to. */
    static Map<String, String> headers(String address) {
        Map<String, String> headers = new HashMap<>();
        headers.put("X-Tailnet-Key", key);
        if (address != null) headers.put("X-Tailnet-Target", address);
        return headers;
    }

    /** The cookie the web view sends with each request, in place of the headers. */
    static String cookie() { return "tm_tailnet=" + key + "; Path=/"; }

    /** The machine the web view's requests go to. */
    static boolean choose(String address) {
        try {
            String body = new JSONObject().put("address", address).toString();
            return Mesh.ask(base() + "/__tailnet/target", "POST", body, null, headers(null)).status == 204;
        } catch (Exception e) {
            return false;
        }
    }

    /** Signs the node out of the tailnet, so the next start asks to sign in again. */
    static void logout() {
        Mesh.ask(base() + "/__tailnet/logout", "POST", "{}", null, headers(null));
    }
}
