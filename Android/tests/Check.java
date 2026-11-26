package io.github.tokenmeter1.viewer;

import org.json.JSONObject;

/**
 * The app's own pairing, signing and address code (Mesh.java) against a real service, on a plain JVM: what
 * Android/tests/app.sh runs, since this machine may have no Android device. Arguments: the service's base URL and
 * a pairing code from it.
 */
public final class Check {
    static void expect(boolean ok, String what) {
        if (!ok) { System.err.println("FAILED: " + what); System.exit(1); }
    }

    public static void main(String[] args) throws Exception {
        String base = args[0], code = args[1];
        String[] link = Mesh.pairing(base + "/view/#pair=" + code);
        expect(link != null && link[1].equals(code) && base.endsWith(link[0]), "reading the pairing link");
        expect(Mesh.pairing("http://studio:7733/view/") == null, "a link without a code");

        Mesh.Answer paired = Mesh.ask(Viewer.base(link[0]) + "/viewer/pair", "POST", new JSONObject().put("code", code).put("name", "Test Android").toString(), null);
        expect(paired.status == 200, "pairing (" + paired.status + " " + paired.body + ")");
        JSONObject o = new JSONObject(paired.body);
        Viewer viewer = new Viewer(o.getString("id"), o.getString("token"), o.optString("name"), Mesh.addresses(o, link[0]));
        expect(viewer.addresses.get(0).equals(link[0]) && viewer.addresses.size() >= 2, "the mesh's addresses " + viewer.addresses);

        Mesh.Answer session = Mesh.ask(Viewer.base(link[0]) + "/viewer/session", "POST", "{}", viewer);
        expect(session.status == 200 && session.cookie != null && session.cookie.startsWith("tm_viewer="), "a signed session's cookie (" + session.status + ")");
        Mesh.Answer who = Mesh.ask(Viewer.base(link[0]) + "/viewer", "GET", null, viewer);
        expect(who.status == 200 && new JSONObject(who.body).getString("name").equals("Test Android"), "GET /viewer signed");
        Mesh.Answer feed = Mesh.ask(Viewer.base(link[0]) + "/feed?p=%2Fmonitor&h=&wait=0", "GET", null, viewer);
        expect(feed.status == 200 || feed.status == 204, "a signed feed with a query (" + feed.status + ")");
        Mesh.Answer settings = Mesh.ask(Viewer.base(link[0]) + "/settings", "GET", null, viewer);
        expect(settings.status == 403, "the settings were refused (" + settings.status + ")");
        Mesh.Answer wrong = Mesh.ask(Viewer.base(link[0]) + "/viewer/session", "POST", "{}", new Viewer(viewer.id, "wrong", "", viewer.addresses));
        expect(wrong.status == 403, "a wrong key was refused (" + wrong.status + ")");
        Mesh.Answer gone = Mesh.ask("http://127.0.0.1:9/viewer/session", "POST", "{}", viewer);
        expect(gone.status == 0, "a machine that doesn't answer");

        // Moving on when a machine stops answering: its own addresses go last, and the next machine takes the viewer.
        JSONObject whoBody = new JSONObject(who.body);
        java.util.List<String> machine = Mesh.own(whoBody, link[0]);
        expect(machine.get(0).equals(link[0]) && !machine.isEmpty(), "the answering machine's own addresses " + machine);
        java.util.List<String> next = Mesh.after(viewer.addresses, machine);
        expect(next.size() == viewer.addresses.size() && !machine.contains(next.get(0)) && machine.contains(next.get(next.size() - 1)),
               "the other machine first " + next);
        expect(Mesh.after(java.util.Arrays.asList("a", "b", "c", "d"), java.util.Arrays.asList("a", "c")).equals(java.util.Arrays.asList("b", "d", "a", "c")),
               "the stopped machine's addresses last, in order");
        String other = null;
        // The other machine learns of the viewer through the mesh's lists within seconds.
        for (int round = 0; round < 20 && other == null; round++) {
            if (round > 0) Thread.sleep(2000);
            for (String address : next) {
                Mesh.Answer moved = Mesh.ask(Viewer.base(address) + "/viewer/session", "POST", "{}", viewer);
                if (moved.status == 200 && moved.cookie != null) { other = address; break; }
            }
        }
        expect(other != null && !machine.contains(other), "the next machine gave a session (" + other + ")");
        Mesh.Answer otherWho = Mesh.ask(Viewer.base(other) + "/viewer", "GET", null, viewer);
        expect(otherWho.status == 200 && !new JSONObject(otherWho.body).getString("machineID").equals(whoBody.getString("machineID")),
               "the next machine is another one");

        // Through the built-in Tailscale's program (Android/tailnet), run with -direct: the same requests at
        // 127.0.0.1 with the machine in a header, the web view's way with the cookie, and nothing without the key.
        String helper = System.getenv("TAILNET_BASE"), key = System.getenv("TAILNET_KEY");
        if (helper != null) {
            java.util.Map<String, String> via = new java.util.HashMap<>();
            via.put("X-Tailnet-Key", key);
            via.put("X-Tailnet-Target", link[0]);
            Mesh.Answer through = Mesh.ask(helper + "/viewer/session", "POST", "{}", viewer, via);
            expect(through.status == 200 && through.cookie != null && through.cookie.startsWith("tm_viewer="), "a signed session through the node (" + through.status + " " + through.body + ")");
            Mesh.Answer whoThrough = Mesh.ask(helper + "/viewer", "GET", null, viewer, via);
            expect(whoThrough.status == 200 && new JSONObject(whoThrough.body).getString("name").equals("Test Android"), "GET /viewer through the node");
            Mesh.Answer settingsThrough = Mesh.ask(helper + "/settings", "GET", null, viewer, via);
            expect(settingsThrough.status == 403, "the settings refused through the node too (" + settingsThrough.status + ")");
            java.util.Map<String, String> keyOnly = new java.util.HashMap<>();
            keyOnly.put("X-Tailnet-Key", key);
            Mesh.Answer chosen = Mesh.ask(helper + "/__tailnet/target", "POST", new JSONObject().put("address", link[0]).toString(), null, keyOnly);
            expect(chosen.status == 204, "choosing the machine (" + chosen.status + ")");
            java.util.Map<String, String> webView = new java.util.HashMap<>();
            webView.put("Cookie", "tm_tailnet=" + key + "; " + through.cookie.split(";")[0]);
            Mesh.Answer page = Mesh.ask(helper + "/feed?p=%2Fmonitor&h=&wait=0", "GET", null, null, webView);
            expect(page.status == 200 || page.status == 204, "the web view's feed with its cookies (" + page.status + ")");
            Mesh.Answer dashboard = Mesh.ask(helper + "/view/", "GET", null, null, webView);
            expect(dashboard.status == 200 && dashboard.body.contains("app.js"), "the dashboard through the node");
            Mesh.Answer stranger = Mesh.ask(helper + "/view/", "GET", null, null);
            expect(stranger.status == 403, "another app without the key (" + stranger.status + ")");
            System.out.println("android: the built-in Tailscale's program passes requests on");
        }
        System.out.println("android: all checks passed (" + viewer.addresses.size() + " addresses)");
    }
}
