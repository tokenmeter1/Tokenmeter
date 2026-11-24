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
        System.out.println("android: all checks passed (" + viewer.addresses.size() + " addresses)");
    }
}
