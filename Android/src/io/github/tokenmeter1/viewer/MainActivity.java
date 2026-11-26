package io.github.tokenmeter1.viewer;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.CookieManager;
import android.webkit.WebResourceRequest;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONObject;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * The mesh's web dashboard (/view/ on every service), full screen. Pairing happens here, natively, so the app keeps
 * the viewer's key and can sign: each time it opens it asks a machine of the mesh for a fresh cookie for the web
 * view, trying the machine that answered last and then every member's other addresses (its Tailscale name and
 * address, its address at home) until one answers, so the dashboard opens on whichever member is reachable. While the
 * dashboard shows, it asks that machine who this viewer is every 15 seconds; when it misses twice in a row, the
 * dashboard moves to the next machine of the mesh that answers, on the same page. It asks nothing else of the network. With the built-in Tailscale switched on (Tailnet), every request goes through the
 * app's own node on the tailnet instead of the phone's network.
 */
public final class MainActivity extends Activity {
    private final ExecutorService work = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private WebView web;
    private long connectedAt;
    /** The address the dashboard reads through, and how many checks of it in a row went unanswered. */
    private String current;
    /** All the addresses of the machine at `current`, so a machine that stops answering is tried last as a whole. */
    private List<String> currentMachine = new ArrayList<>();
    private int misses;
    private boolean resumed;
    /** While the app looks for another machine; the dashboard keeps showing what it read meanwhile. */
    private boolean trying;
    /** Set while moving to another machine, to say so on the dashboard: the machine that stopped answering. */
    private String movedFrom;
    private static final long CHECK_EVERY = 15000;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        if (!handle(getIntent())) start();
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handle(intent);
    }

    @Override
    protected void onResume() {
        super.onResume();
        resumed = true;
        // Back after a while (the phone may have changed networks): ask for a cookie again, from whoever answers.
        if (web != null && System.currentTimeMillis() - connectedAt > 30 * 60 * 1000) start();
        main.removeCallbacks(check);
        main.postDelayed(check, CHECK_EVERY);
    }

    @Override
    protected void onPause() {
        super.onPause();
        resumed = false;
        main.removeCallbacks(check);
    }

    /**
     * Every 15 seconds while the dashboard shows: whether its machine still answers. After two misses in a row the
     * app starts again with that machine tried last, so the dashboard moves to the next one that answers.
     */
    private final Runnable check = new Runnable() {
        @Override
        public void run() {
            if (!resumed) return;
            main.postDelayed(this, CHECK_EVERY);
            final String address = current;
            final Viewer viewer = Viewer.load(MainActivity.this);
            if (web == null || address == null || viewer == null) return;
            work.execute(() -> {
                boolean tailnet = Tailnet.wanted(MainActivity.this);
                String base = tailnet ? Tailnet.base() : Viewer.base(address);
                Mesh.Answer who = Mesh.ask(base + "/viewer", "GET", null, viewer, tailnet ? Tailnet.headers(address) : null);
                main.post(() -> {
                    if (!address.equals(current) || web == null || trying) return;
                    if (who.status == 200) { misses = 0; return; }
                    if (who.status == 403) { start(); return; }
                    misses += 1;
                    if (misses < 2) return;
                    misses = 0;
                    Viewer.save(MainActivity.this, viewer.with(Mesh.after(viewer.addresses, currentMachine)));
                    movedFrom = address;
                    trying = true;
                    start(true);
                });
            });
        }
    };

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        if (web != null && web.canGoBack()) web.goBack(); else super.onBackPressed();
    }

    /** A pairing link opened from the camera or a browser: pair with it. */
    private boolean handle(Intent intent) {
        String link = intent == null ? null : intent.getDataString();
        String[] found = link == null ? null : Mesh.pairing(link);
        if (found == null) return false;
        pairing(found[0], found[1], "");
        return true;
    }

    /**
     * With the built-in Tailscale on: starts its node and waits until it is on the tailnet. Shows the sign-in screen
     * (and returns false) when it needs signing in, the reason when it can't start. Never on the main thread.
     */
    private boolean tailnetReady() {
        Tailnet.Status now = Tailnet.ready(this, 30000);
        if (now.running()) return true;
        if (now.needsLogin()) main.post(() -> signIn(now.authURL));
        else main.post(() -> tailnetProblem(now.problem != null ? now.problem
                : "The built-in Tailscale didn't come up (" + now.state + "). Try again, or switch it off to use the Tailscale app."));
        return false;
    }

    private void start() { start(false); }

    /** `quiet`: the dashboard is showing and stays when no machine answers (its own banner says so), checked again later. */
    private void start(boolean quiet) {
        final Viewer viewer = Viewer.load(this);
        if (viewer == null) { pairing("", "", ""); return; }
        if (web == null) status(Tailnet.wanted(this) ? "Joining the tailnet…" : "Connecting…");
        work.execute(() -> {
            boolean tailnet = Tailnet.wanted(this);
            if (tailnet && !tailnetReady()) { main.post(() -> trying = false); return; }
            for (String address : viewer.addresses) {
                // Through the built-in node every machine is asked at 127.0.0.1, with the machine in a header.
                String base = tailnet ? Tailnet.base() : Viewer.base(address);
                java.util.Map<String, String> via = tailnet ? Tailnet.headers(address) : null;
                Mesh.Answer answer = Mesh.ask(base + "/viewer/session", "POST", "{}", viewer, via);
                if (answer.status == 403) {
                    main.post(() -> trying = false);
                    main.post(() -> pairing(address, "", "This phone isn't paired with the mesh any more. Pair it again with a new code."));
                    return;
                }
                if (answer.status != 200 || answer.cookie == null) continue;
                // Where the machines are now, the one that answered first.
                Mesh.Answer who = Mesh.ask(base + "/viewer", "GET", null, viewer, via);
                List<String> known;
                JSONObject whoAnswer;
                try {
                    whoAnswer = who.status == 200 ? new JSONObject(who.body) : null;
                } catch (Exception e) {
                    whoAnswer = null;
                }
                known = whoAnswer != null ? Mesh.addresses(whoAnswer, address) : null;
                List<String> machine = Mesh.own(whoAnswer, address);
                if (known == null) {
                    known = new ArrayList<>();
                    known.add(address);
                    for (String other : viewer.addresses) if (!other.equals(address)) known.add(other);
                }
                Viewer.save(this, viewer.with(known));
                // The web view's own requests carry no headers: the node sends them to the machine chosen here.
                if (tailnet && !Tailnet.choose(address)) continue;
                String cookie = answer.cookie;
                main.post(() -> {
                    trying = false;
                    String before = current;
                    current = address;
                    currentMachine = machine;
                    misses = 0;
                    show(base, cookie, tailnet ? Tailnet.cookie() : null, before == null || !before.equals(address));
                });
                return;
            }
            main.post(() -> {
                trying = false;
                if (quiet && web != null) movedFrom = null; else unreachable(viewer);
            });
        });
    }

    private void show(String base, String cookie, String tailnetCookie, boolean moved) {
        connectedAt = System.currentTimeMillis();
        CookieManager cookies = CookieManager.getInstance();
        cookies.setAcceptCookie(true);
        cookies.setCookie(base, cookie);
        if (tailnetCookie != null) cookies.setCookie(base, tailnetCookie);
        cookies.flush();
        if (web == null) {
            web = new WebView(this);
            web.setBackgroundColor(Color.parseColor("#101522"));
            web.getSettings().setJavaScriptEnabled(true);
            web.getSettings().setDomStorageEnabled(true);
            // The dashboard leaves moving to another machine to the app (`check`), which signs its own requests.
            web.getSettings().setUserAgentString(web.getSettings().getUserAgentString() + " TokenmeterAndroid");
            // The Share sheet's Save and Share… (SharedPictures.java).
            web.addJavascriptInterface(new SharedPictures.Bridge(this), "TokenmeterApp");
            web.setWebViewClient(new WebViewClient() {
                // The dashboard stays in the app; any other link opens in the browser.
                @Override
                public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                    Uri url = request.getUrl();
                    String here = Uri.parse(base).getAuthority();
                    if (here != null && here.equals(url.getAuthority()) && url.getPath() != null && url.getPath().startsWith("/view")) return false;
                    startActivity(new Intent(Intent.ACTION_VIEW, url));
                    return true;
                }
            });
        }
        setContentView(web);
        String now = web.getUrl();
        // Through the built-in node the address stays 127.0.0.1 while the machine behind it may change: load again,
        // on the page that was open.
        if (now == null || !now.startsWith(base) || (tailnetCookie != null && moved)) {
            String page = now == null ? null : Uri.parse(now).getFragment();
            web.loadUrl(base + "/view/" + (page != null && page.startsWith("/") ? "#" + page : ""));
        }
        if (movedFrom != null) {
            String from = movedFrom;
            movedFrom = null;
            android.widget.Toast.makeText(this, from + " stopped answering, so the dashboard reads through " + current + " now.",
                                          android.widget.Toast.LENGTH_LONG).show();
        }
    }

    // MARK: Its own screens: pairing, connecting, and no machine answering.

    private int dp(int value) {
        return (int) TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, getResources().getDisplayMetrics());
    }

    private TextView text(String words, float size, String color, boolean bold) {
        TextView view = new TextView(this);
        view.setText(words);
        view.setTextSize(TypedValue.COMPLEX_UNIT_SP, size);
        view.setTextColor(Color.parseColor(color));
        if (bold) view.setTypeface(Typeface.DEFAULT_BOLD);
        view.setPadding(0, dp(6), 0, dp(2));
        return view;
    }

    private GradientDrawable box(String fill, String stroke) {
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(Color.parseColor(fill));
        shape.setCornerRadius(dp(10));
        if (stroke != null) shape.setStroke(dp(1), Color.parseColor(stroke));
        return shape;
    }

    private EditText field(String hint, String value, int kind) {
        EditText view = new EditText(this);
        view.setText(value);
        view.setHint(hint);
        view.setInputType(kind);
        view.setTextColor(Color.parseColor("#E8EDF7"));
        view.setHintTextColor(Color.parseColor("#6C7A94"));
        view.setBackground(box("#1A2334", "#2C3850"));
        view.setPadding(dp(14), dp(12), dp(14), dp(12));
        return view;
    }

    private Button button(String words, boolean main, View.OnClickListener action) {
        Button view = new Button(this);
        view.setText(words);
        view.setAllCaps(false);
        view.setTextColor(Color.WHITE);
        view.setBackground(main ? box("#9675FF", null) : box("#222D42", "#2C3850"));
        view.setOnClickListener(action);
        return view;
    }

    private void page(View... views) {
        LinearLayout column = new LinearLayout(this);
        column.setOrientation(LinearLayout.VERTICAL);
        column.setPadding(dp(24), dp(56), dp(24), dp(24));
        for (View view : views) {
            LinearLayout.LayoutParams place = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            place.topMargin = dp(view instanceof Button ? 16 : 6);
            column.addView(view, place);
        }
        ScrollView scroll = new ScrollView(this);
        scroll.setBackgroundColor(Color.parseColor("#101522"));
        scroll.addView(column);
        setContentView(scroll);
    }

    private void status(String words) {
        page(text("Tokenmeter", 28, "#E8EDF7", true), text(words, 16, "#93A0BA", false));
    }

    private void unreachable(Viewer viewer) {
        web = null;
        boolean tailnet = Tailnet.wanted(this);
        List<View> views = new ArrayList<>();
        views.add(text("Tokenmeter", 28, "#E8EDF7", true));
        views.add(text(tailnet ? "No machine of the mesh answered over the tailnet. Are they on, and on the same tailnet as this phone (" + tailnetName() + ")?"
                       : "No machine of the mesh answered. Is the Tailscale app on, or is this phone on the same network as them?", 16, "#93A0BA", false));
        views.add(text("Tried " + String.join(", ", viewer.addresses), 13, "#6C7A94", false));
        views.add(button("Try Again", true, v -> start()));
        View choice = tailnetButton(this::start);
        if (choice != null) views.add(choice);
        views.add(button("Pair With Another Mesh", false, v -> pairing("", "", "")));
        page(views.toArray(new View[0]));
    }

    // MARK: The built-in Tailscale

    private String tailnetName() {
        Tailnet.Status now = Tailnet.status();
        return now.name != null ? now.name : Tailnet.hostname();
    }

    /** The switch, when this build carries the node: then `after` runs (start again, or show pairing again). */
    private View tailnetButton(Runnable after) {
        if (!Tailnet.available(this)) return null;
        boolean on = Tailnet.wanted(this);
        return button(on ? "Use the Tailscale App Instead" : "Use Built-in Tailscale", false, v -> {
            Tailnet.want(this, !on);
            after.run();
        });
    }

    /** The node needs signing in: Tailscale's page, in the browser, once. */
    private void signIn(String link) {
        web = null;
        EditText authKey = field("tskey-auth-…", "", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        page(text("Tokenmeter", 28, "#E8EDF7", true),
             text("Sign this phone in to your tailnet. Tokenmeter joins it as a device of its own, " + Tailnet.hostname()
                  + ", without a VPN and without the Tailscale app, and only Tokenmeter's requests go through it.", 16, "#93A0BA", false),
             button("Sign In to Tailscale", true, v -> startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(link)))),
             text("Then come back here; Tokenmeter carries on by itself once the tailnet lets it in.", 13, "#6C7A94", false),
             text("Or an auth key from the Tailscale admin console (Settings, Keys)", 13, "#93A0BA", false), authKey,
             button("Use This Key", false, v -> {
                 String typed = authKey.getText().toString().trim();
                 if (!typed.isEmpty()) { Tailnet.authKey(this, typed); start(); }
             }),
             button("Use the Tailscale App Instead", false, v -> { Tailnet.want(this, false); start(); }));
        waitForSignIn();
    }

    /** While the sign-in screen shows: once the node is on the tailnet, carry on. */
    private void waitForSignIn() {
        main.postDelayed(() -> {
            if (web != null || !Tailnet.wanted(this)) return;
            if (Tailnet.status().running()) start(); else waitForSignIn();
        }, 2000);
    }

    private void tailnetProblem(String problem) {
        web = null;
        page(text("Tokenmeter", 28, "#E8EDF7", true),
             text(problem, 16, "#FF6378", false),
             button("Try Again", true, v -> { Tailnet.stop(); start(); }),
             button("Use the Tailscale App Instead", false, v -> { Tailnet.want(this, false); start(); }));
    }

    /** Pairing: a machine's address and the six digits its Mesh page shows under Viewers (Add a Viewer). */
    private void pairing(String address, String code, String problem) {
        web = null;
        Viewer before = Viewer.load(this);
        EditText where = field("studio.tail1234.ts.net:7733", address, InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        EditText digits = field("000000", code, InputType.TYPE_CLASS_NUMBER);
        digits.setTextSize(TypedValue.COMPLEX_UNIT_SP, 26);
        digits.setGravity(Gravity.CENTER);
        digits.setLetterSpacing(0.3f);
        String named = before != null && !before.name.isEmpty() ? before.name : (Build.MODEL == null ? "Android phone" : Build.MODEL);
        EditText name = field("This phone's name", named, InputType.TYPE_CLASS_TEXT);
        TextView trouble = text(problem, 14, "#FF6378", false);
        Button[] pair = new Button[1];
        pair[0] = button("Pair", true, v -> {
            String machine = where.getText().toString().trim().replaceFirst("^http://", "").replaceFirst("/view/?$", "").replaceFirst("/+$", "");
            String six = digits.getText().toString().replaceAll("\\D", "");
            if (machine.isEmpty() || six.length() != 6) { trouble.setText("Type the machine and the six digits."); return; }
            pair[0].setEnabled(false);
            trouble.setText("");
            String body;
            try {
                body = new JSONObject().put("code", six).put("name", name.getText().toString().trim()).toString();
            } catch (Exception e) {
                return;
            }
            work.execute(() -> {
                boolean tailnet = Tailnet.wanted(this);
                if (tailnet && !tailnetReady()) return;
                Mesh.Answer answer = tailnet ? Mesh.ask(Tailnet.base() + "/viewer/pair", "POST", body, null, Tailnet.headers(machine))
                                             : Mesh.ask(Viewer.base(machine) + "/viewer/pair", "POST", body, null);
                main.post(() -> {
                    pair[0].setEnabled(true);
                    if (answer.status == 0 || (tailnet && answer.status == 502)) {
                        trouble.setText(tailnet ? "Can't reach " + machine + " over the tailnet. Is it on, and on the same tailnet?"
                                                : "Can't reach " + machine + ". Is the Tailscale app on, or is this phone on the same network?");
                    } else if (answer.status != 200) {
                        String said = answer.body.trim();
                        trouble.setText(said.isEmpty() ? "That didn't work (" + answer.status + ")." : said);
                    } else {
                        try {
                            JSONObject o = new JSONObject(answer.body);
                            Viewer.save(this, new Viewer(o.getString("id"), o.getString("token"), o.optString("name"), Mesh.addresses(o, machine)));
                            start();
                        } catch (Exception e) {
                            trouble.setText("The machine's answer made no sense: " + e.getMessage());
                        }
                    }
                });
            });
        });
        List<View> views = new ArrayList<>();
        views.add(text("Tokenmeter", 28, "#E8EDF7", true));
        views.add(text("See your mesh from this phone, read only. On any machine's Mesh page press Add a Viewer, then scan the QR code with the camera and open it here, or type the machine and the code.", 15, "#93A0BA", false));
        views.add(text("Machine", 13, "#93A0BA", false)); views.add(where);
        views.add(text("Code", 13, "#93A0BA", false)); views.add(digits);
        views.add(text("This phone's name", 13, "#93A0BA", false)); views.add(name);
        views.add(pair[0]); views.add(trouble);
        View choice = tailnetButton(() -> pairing(where.getText().toString(), digits.getText().toString(), ""));
        if (choice != null) {
            views.add(text(Tailnet.wanted(this) ? "Built-in Tailscale is on: Tokenmeter reaches the machines over its own connection to the tailnet."
                                                : "No Tailscale app on this phone? Tokenmeter can join the tailnet itself.", 13, "#6C7A94", false));
            views.add(choice);
        }
        page(views.toArray(new View[0]));
        if (!address.isEmpty() && code.length() == 6) pair[0].performClick();
    }
}
