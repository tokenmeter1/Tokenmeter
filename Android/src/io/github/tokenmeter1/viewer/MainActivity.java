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
 * address, its address at home) until one answers, so the dashboard opens on whichever member is reachable. It asks
 * nothing else of the network.
 */
public final class MainActivity extends Activity {
    private final ExecutorService work = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private WebView web;
    private long connectedAt;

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
        // Back after a while (the phone may have changed networks): ask for a cookie again, from whoever answers.
        if (web != null && System.currentTimeMillis() - connectedAt > 30 * 60 * 1000) start();
    }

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

    private void start() {
        final Viewer viewer = Viewer.load(this);
        if (viewer == null) { pairing("", "", ""); return; }
        if (web == null) status("Connecting…");
        work.execute(() -> {
            for (String address : viewer.addresses) {
                String base = Viewer.base(address);
                Mesh.Answer answer = Mesh.ask(base + "/viewer/session", "POST", "{}", viewer);
                if (answer.status == 403) {
                    main.post(() -> pairing(address, "", "This phone isn't paired with the mesh any more. Pair it again with a new code."));
                    return;
                }
                if (answer.status != 200 || answer.cookie == null) continue;
                // Where the machines are now, the one that answered first.
                Mesh.Answer who = Mesh.ask(base + "/viewer", "GET", null, viewer);
                List<String> known;
                try {
                    known = who.status == 200 ? Mesh.addresses(new JSONObject(who.body), address) : null;
                } catch (Exception e) {
                    known = null;
                }
                if (known == null) {
                    known = new ArrayList<>();
                    known.add(address);
                    for (String other : viewer.addresses) if (!other.equals(address)) known.add(other);
                }
                Viewer.save(this, viewer.with(known));
                String cookie = answer.cookie;
                main.post(() -> show(base, cookie));
                return;
            }
            main.post(() -> unreachable(viewer));
        });
    }

    private void show(String base, String cookie) {
        connectedAt = System.currentTimeMillis();
        CookieManager cookies = CookieManager.getInstance();
        cookies.setAcceptCookie(true);
        cookies.setCookie(base, cookie);
        cookies.flush();
        if (web == null) {
            web = new WebView(this);
            web.setBackgroundColor(Color.parseColor("#101522"));
            web.getSettings().setJavaScriptEnabled(true);
            web.getSettings().setDomStorageEnabled(true);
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
        if (now == null || !now.startsWith(base)) web.loadUrl(base + "/view/");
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
        page(text("Tokenmeter", 28, "#E8EDF7", true),
             text("No machine of the mesh answered. Is the Tailscale app on, or is this phone on the same network as them?", 16, "#93A0BA", false),
             text("Tried " + String.join(", ", viewer.addresses), 13, "#6C7A94", false),
             button("Try Again", true, v -> start()),
             button("Pair With Another Mesh", false, v -> pairing("", "", "")));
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
                Mesh.Answer answer = Mesh.ask(Viewer.base(machine) + "/viewer/pair", "POST", body, null);
                main.post(() -> {
                    pair[0].setEnabled(true);
                    if (answer.status == 0) {
                        trouble.setText("Can't reach " + machine + ". Is the Tailscale app on, or is this phone on the same network?");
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
        page(text("Tokenmeter", 28, "#E8EDF7", true),
             text("See your mesh from this phone, read only. On any machine's Mesh page press Add a Viewer, then scan the QR code with the camera and open it here, or type the machine and the code.", 15, "#93A0BA", false),
             text("Machine", 13, "#93A0BA", false), where,
             text("Code", 13, "#93A0BA", false), digits,
             text("This phone's name", 13, "#93A0BA", false), name,
             pair[0], trouble);
        if (!address.isEmpty() && code.length() == 6) pair[0].performClick();
    }
}
