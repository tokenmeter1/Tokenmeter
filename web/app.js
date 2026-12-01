// Tokenmeter's web dashboard: what the mesh is doing, read only. Served by every Tokenmeter service at /view/.
//
// A browser pairs once with the six-digit code a member's Mesh page shows (Add a Viewer); the service then knows
// it by a cookie and answers the pages a viewer may read (App/MeshViewers.swift). Nothing here can change
// anything: the service refuses it, whatever this file says. Pages stay live through `GET /feed`, which holds
// each request until something changed and sends only the answers that did.
"use strict";

const main = document.getElementById("main");
const nav = document.getElementById("nav");
const banner = document.getElementById("banner");

// MARK: Small helpers

const esc = (value) => String(value ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
const num = (value) => typeof value === "number" && isFinite(value);
const pct = (value) => (num(value) ? Math.round(value) + "%" : "–");
const clamp = (value) => Math.max(0, Math.min(100, num(value) ? value : 0));
function tokens(count) {
    if (!num(count)) return "–";
    if (count >= 1e9) return (count / 1e9).toFixed(1) + "B";
    if (count >= 1e6) return (count / 1e6).toFixed(1) + "M";
    if (count >= 1e4) return Math.round(count / 1e3) + "K";
    return Math.round(count).toLocaleString();
}
const speed = (tps) => (num(tps) && tps > 0 ? (tps >= 100 ? Math.round(tps) : tps.toFixed(1)) + " tok/s" : "idle");
const gb = (value) => (num(value) ? (value >= 100 ? Math.round(value) : value.toFixed(1)) + " GB" : "–");
const clock = (date) => date.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
function meter(label, value, kind, detail) {
    return `<span class="muted">${esc(label)}</span><span class="meter ${kind}"><i style="width:${clamp(value)}%"></i></span><span>${esc(detail ?? pct(value))}</span>`;
}
function statusDot(status) {
    if (status === "online") return "on";
    if (status === "loading" || status === "starting") return "warn";
    return "";
}

// A name for this device, offered when pairing: what the browser says it runs on.
function deviceName() {
    const agent = navigator.userAgent;
    const browser = /Firefox\//.test(agent) ? "Firefox" : /Edg\//.test(agent) ? "Edge" : /Chrome\//.test(agent) ? "Chrome" : /Safari\//.test(agent) ? "Safari" : "Browser";
    if (/iPhone/.test(agent)) return "iPhone";
    if (/iPad/.test(agent) || (/Macintosh/.test(agent) && navigator.maxTouchPoints > 1)) return "iPad";
    if (/Android/.test(agent)) return /Mobile/.test(agent) ? "Android phone" : "Android tablet";
    const system = /Mac OS X/.test(agent) ? "Mac" : /Windows/.test(agent) ? "Windows" : /Linux/.test(agent) ? "Linux" : "a computer";
    return `${browser} on ${system}`;
}

// MARK: What was read last

// Each page's last answers, kept in this browser so the dashboard still shows something when the mesh can't be
// reached (an iPhone's home-screen app opened away from home, say). Kept at most every 20 seconds a page, and
// forgotten when this device is signed out.
const kept = {
    prefix: "tokenmeter.kept.",
    saved: {},
    read(key) {
        try {
            const value = JSON.parse(localStorage.getItem(this.prefix + key));
            return value && num(value.at) && Array.isArray(value.bodies) ? value : null;
        } catch (error) { return null; }
    },
    write(key, bodies) {
        const now = Date.now();
        if (now - (this.saved[key] || 0) < 20000) return;
        this.saved[key] = now;
        try {
            const text = JSON.stringify({ at: now, bodies });
            // A page bigger than this isn't worth crowding out the others for.
            if (text.length < 1500000) localStorage.setItem(this.prefix + key, text);
        } catch (error) { /* full, or storage is off */ }
    },
    forget() {
        try {
            for (let i = localStorage.length - 1; i >= 0; i--) {
                const name = localStorage.key(i);
                if (name && name.startsWith(this.prefix)) localStorage.removeItem(name);
            }
        } catch (error) { /* storage is off */ }
        this.saved = {};
    },
};

// MARK: Talking to the service

class SignedOut extends Error {}

async function get(path) {
    const answer = await fetch(path, { credentials: "same-origin", cache: "no-store" });
    if (answer.status === 403) throw new SignedOut();
    if (!answer.ok) throw new Error(`${path}: ${answer.status}`);
    return answer.json();
}

// Keeps a page's answers up to date: one long request at a time, each held by the service until one changed.
class Feed {
    // `key` names the page for its kept copy (`kept`), which is shown when the first request fails.
    constructor(paths, onChange, key) {
        this.paths = paths;
        this.onChange = onChange;
        this.key = key;
        this.heard = false;
        this.hashes = paths.map(() => "");
        this.bodies = paths.map(() => undefined);
        this.revision = -1;
        this.stopped = false;
        this.failures = 0;
        this.run();
    }
    stop() { this.stopped = true; }
    async run() {
        while (!this.stopped) {
            const query = this.paths.map((p, i) => `p=${encodeURIComponent(p)}&h=${this.hashes[i]}`).join("&");
            try {
                const answer = await fetch(`/feed?${query}&r=${this.revision}&wait=10`, { credentials: "same-origin", cache: "no-store" });
                if (this.stopped) return;
                if (answer.status === 403) return signedOut();
                if (answer.status === 200) {
                    const body = await answer.json();
                    this.revision = body.revision;
                    for (const item of body.answers) {
                        this.hashes[item.index] = item.hash;
                        this.bodies[item.index] = item.body;
                    }
                    connected(true);
                    this.failures = 0;
                    this.heard = true;
                    this.onChange(this.bodies);
                    if (this.key && this.bodies.every((body) => body !== undefined)) kept.write(this.key, this.bodies);
                } else if (answer.status === 204) {
                    connected(true);
                    this.failures = 0;
                } else {
                    throw new Error(String(answer.status));
                }
            } catch (error) {
                if (this.stopped) return;
                this.failures += 1;
                // Nothing read yet on this page: show what was kept from last time, and when it was read.
                const copy = !this.heard && this.failures === 1 && this.key ? kept.read(this.key) : null;
                if (copy) {
                    if (!lastHeard || lastHeard < copy.at) lastHeard = new Date(copy.at);
                    this.bodies = copy.bodies;
                    this.onChange(this.bodies);
                }
                connected(false);
                await new Promise((done) => setTimeout(done, Math.min(30000, 2000 * this.failures)));
            }
        }
    }
}

let lastHeard = null;
function connected(yes) {
    banner.classList.remove("moved");
    if (yes) {
        lastHeard = new Date();
        // Just moved here from a machine that stopped answering: said for a few seconds.
        const note = moving.note;
        if (note && Date.now() < note.until && who) {
            banner.textContent = `${note.from} stopped answering, so this is ${who.machine} now.`;
            banner.classList.add("moved");
            banner.hidden = false;
            setTimeout(() => { if (banner.classList.contains("moved")) connected(true); }, note.until - Date.now());
        } else {
            banner.hidden = true;
        }
    } else {
        banner.textContent = lastHeard ? `Not connected. Showing what was read at ${when(lastHeard)}.` : "Can't reach Tokenmeter. Is the Tailscale app on, or are you on the same network?";
        banner.hidden = false;
        moving.look();
    }
    // The page moves down under the banner, so it hides no heading.
    document.body.classList.toggle("offline", !banner.hidden);
}

// MARK: Moving to another machine

// The dashboard reads the whole mesh through the machine it was opened on. When that machine stops answering, it
// moves to the next machine of the mesh whose dashboard answers, on the same page. A browser's cookie belongs to
// the machine that set it, so the dashboard keeps a pass (GET /viewer/pass, a week long, asked for again every hour)
// that any member trades for a cookie of its own. It asks only the mesh's own machines, and only while its own
// doesn't answer. The Android app moves by itself (it signs its own requests), so its web view leaves this to it.
const moving = {
    passKey: "tokenmeter.pass",
    inApp: /TokenmeterAndroid/.test(navigator.userAgent),
    looked: 0,
    busy: false,
    note: null,
    async refresh() {
        try {
            const answer = await get("/viewer/pass");
            localStorage.setItem(this.passKey, JSON.stringify({ pass: answer.pass, until: answer.until }));
        } catch (error) { /* the one kept from before stays */ }
    },
    pass() {
        try {
            const kept = JSON.parse(localStorage.getItem(this.passKey));
            return kept && kept.pass && kept.until * 1000 > Date.now() ? kept.pass : null;
        } catch (error) { return null; }
    },
    forget() {
        try { localStorage.removeItem(this.passKey); } catch (error) { /* storage is off */ }
    },
    // The other machines' dashboards in the mesh's order, the likeliest address of each first. A page on HTTPS
    // can't ask a plain HTTP address, so it moves only to another HTTPS one (`tailscale serve` on that machine).
    candidates() {
        if (!who || !Array.isArray(who.members)) return [];
        const list = [];
        for (const member of who.members) {
            if (member.me || member.id === who.machineID) continue;
            const bases = Array.isArray(member.dashboards) ? member.dashboards : (member.addresses || []).map((a) => "http://" + a);
            for (const base of bases) {
                if (base === location.origin || (location.protocol === "https:" && !base.startsWith("https:"))) continue;
                list.push({ base, name: member.name });
            }
        }
        return list;
    },
    async answers(base) {
        const stop = new AbortController();
        const timer = setTimeout(() => stop.abort(), 4000);
        try {
            await fetch(base + "/view/manifest.webmanifest", { mode: "no-cors", cache: "no-store", credentials: "omit", signal: stop.signal });
            return true;
        } catch (error) {
            return false;
        } finally {
            clearTimeout(timer);
        }
    },
    // While the page's feed fails: once this machine has missed a while, the first other machine that answers.
    async look() {
        if (this.inApp || this.busy || !who || Date.now() - this.looked < 30000 || !feed || feed.failures < 3) return;
        const pass = this.pass();
        if (!pass) return;
        this.busy = true;
        this.looked = Date.now();
        try {
            // This machine once more first, so a blip doesn't move the dashboard.
            try {
                await get("/viewer");
                return;
            } catch (error) {
                if (error instanceof SignedOut) return;
            }
            for (const { base } of this.candidates()) {
                if (!(await this.answers(base))) continue;
                const then = location.hash.replace(/^#/, "") || "/mesh";
                location.replace(`${base}/view/#handoff=${encodeURIComponent(pass)}&from=${encodeURIComponent(who.machine)}&then=${encodeURIComponent(then)}`);
                return;
            }
        } finally {
            this.busy = false;
        }
    },
    // Arrived from another machine: the pass becomes this machine's cookie, then the page that was open opens.
    async arrive() {
        const match = location.hash.match(/^#handoff=([^&]+)&from=([^&]*)&then=(.*)$/);
        if (!match) return;
        const then = decodeURIComponent(match[3]).replace(/^#/, "");
        history.replaceState(null, "", "#" + then);
        try {
            const answer = await fetch("/viewer/pass", {
                method: "POST", credentials: "same-origin", headers: { "Content-Type": "application/json" },
                body: JSON.stringify({ pass: decodeURIComponent(match[1]) }),
            });
            if (answer.ok) this.note = { from: decodeURIComponent(match[2]), until: Date.now() + 15000 };
        } catch (error) { /* start() says what is wrong */ }
    },
};

// MARK: Pages

let feed = null;
let who = null;

const pages = {
    // Every machine of the mesh: whether it answers, and how busy it is.
    mesh: {
        paths: () => ["/mesh", "/servers"],
        render([mesh, servers]) {
            if (!mesh || !servers) return loading();
            const members = mesh.members || [];
            const rows = servers.servers || [];
            const online = rows.filter((r) => r.online).length;
            const member = (row) => members.find((m) => (row.local && m.me) || (m.address && m.address === row.address));
            const cards = rows.map((row) => {
                const m = member(row);
                const detail = [row.local ? "this machine" : row.online ? (m && m.via ? `through ${m.via}` : "online") : "not answering",
                                m && m.version ? `Tokenmeter ${m.version}` : ""].filter(Boolean).join(" · ");
                const meters = row.online && row.supported !== false
                    ? `<div class="meters">${meter("CPU", row.cpu, "")}${meter("GPU", row.gpu, "gpu")}${meter("Memory", row.memory, "mem")}</div>`
                    : "";
                return `<a class="card" href="#/machine/${encodeURIComponent(row.id)}">
                    <div class="row"><span class="dot ${row.online ? "on" : ""}"></span><span class="name grow ellipsis">${esc(row.name)}</span>
                    ${num(row.watts) ? `<span class="pill">${Math.round(row.watts)} W</span>` : ""}</div>
                    <div class="muted small ellipsis">${esc(row.chip || "")}</div>
                    <div class="muted small">${esc(detail)}</div>${meters}</a>`;
            }).join("");
            return `<h1>Mesh</h1><p class="sub">${rows.length} ${rows.length === 1 ? "machine" : "machines"}, ${online} answering</p>
                <div class="grid" data-figure="mesh.members">${cards || `<p class="empty">No machines yet.</p>`}</div>
                <a class="card drill-invite" href="#/drills"><span class="name">Gizmo's incident drills</span>
                  <div class="muted small">Three slow agent tasks on made-up machines. Can you tell where the time went?</div></a>`;
        },
    },

    // Every inference server the mesh watches, with the totals.
    monitor: {
        paths: () => ["/status", "/machines", "/agents/live", `/river?span=minutes&by=${riverBy()}`],
        render([status, machines, live, river]) {
            if (!status) return loading();
            const reports = [{ name: status.host, report: status, here: true }]
                .concat(((machines && machines.machines) || []).filter((m) => m.online && m.report).map((m) => ({ name: m.report.host || m.address, report: m.report, address: m.address })));
            let throughput = 0, active = 0, online = 0, total = 0;
            for (const { report } of reports) {
                const t = report.totals || {};
                if (num(t.throughput)) throughput += t.throughput;
                if (num(t.activeRequests)) active += t.activeRequests;
                if (num(t.online)) online += t.online;
                if (num(t.servers)) total += t.servers;
            }
            const sections = reports.map(({ name, report, here, address }) => {
                const servers = report.servers || [];
                const list = servers.map((s) => `<div class="card" data-figure="monitor.servers:${esc(s.model || s.engine)}">
                    <div class="row"><span class="dot ${statusDot(s.status)}"></span><span class="name grow ellipsis">${esc(s.model || s.engine)}</span><span class="pill">${esc(s.engine)}</span></div>
                    <div class="figures">
                      <div class="figure"><div class="v">${esc(speed(s.generationTPS))}</div><div class="t">Writing</div></div>
                      <div class="figure"><div class="v">${num(s.activeRequests) ? s.activeRequests : "–"}</div><div class="t">Requests now</div></div>
                      <div class="figure"><div class="v">${esc(tokens(s.tokensGenerated))}</div><div class="t">Tokens written</div></div>
                      ${num(s.memoryUsedGB) ? `<div class="figure"><div class="v">${esc(gb(s.memoryUsedGB))}</div><div class="t">Memory</div></div>` : ""}
                    </div>
                    <div class="row" style="margin-top:8px"><span class="muted small ellipsis grow">${esc(s.processDetail || [s.host, s.port].filter(Boolean).join(":"))}</span>
                      ${s.status === "online" ? shareButton("server", here ? { server: s.id } : { server: s.id, machine: address }) : ""}</div>
                  </div>`).join("");
                return `<h2 class="row">${esc(name)}${here ? ` <span class="pill">this machine</span>` : ""}<span class="grow"></span>${shareButton("machine", here ? {} : { machine: address })}</h2>
                    <div class="grid">${list || `<p class="empty">No inference server here.</p>`}</div>`;
            }).join(`<div style="height:22px"></div>`);
            return `<h1>Monitor</h1><p class="sub"><span data-figure="monitor.serversOnline">${online} of ${total} servers online</span> · <a href="#/live">Watch live ›</a></p>
                <div class="card" style="margin-bottom:22px"><div class="totals">
                  <div class="figure" data-figure="monitor.throughput"><div class="big">${esc(speed(throughput))}</div><div class="t">Writing now, all machines</div></div>
                  <div class="figure" data-figure="monitor.active"><div class="big">${active}</div><div class="t">Requests now</div></div>
                </div></div>${riverBlock(river)}${agentsLive(live)}${sections}`;
        },
    },

    // One machine: its figures, its servers, what the Doctor found and its graphics cards.
    machine: {
        paths: (id) => [`/server?id=${encodeURIComponent(id)}&span=minutes`],
        render([page]) {
            if (!page) return loading();
            const back = `<a class="back" href="#/mesh">‹ Mesh</a>`;
            if (!page.online) return `${back}<h1>${esc(page.name)}</h1><p class="sub">Not answering right now.</p>`;
            const s = page.stats || {}, info = s.info || {};
            const memory = s.memory || {}, gpu = s.gpu || {};
            const memoryShare = num(memory.usedGB) && num(memory.totalGB) && memory.totalGB > 0 ? (memory.usedGB / memory.totalGB) * 100 : null;
            const meters = `<div class="meters">
                ${meter("CPU", s.cpu && s.cpu.percent, "")}
                ${num(gpu.percent) ? meter("GPU", gpu.percent, "gpu") : ""}
                ${memoryShare !== null ? meter("Memory", memoryShare, "mem", `${gb(memory.usedGB)} of ${gb(memory.totalGB)}`) : ""}
              </div>`;
            const figures = [
                num(s.power && s.power.watts) ? [Math.round(s.power.watts) + " W", "Drawing"] : null,
                s.thermals && num(s.thermals.cpu) ? [Math.round(s.thermals.cpu) + " °C", "Processor"] : null,
                num(gpu.temperature) ? [Math.round(gpu.temperature) + " °C", "Graphics"] : null,
                num(page.todayOutput) ? [tokens(page.todayOutput), "Written today"] : null,
                num(page.todayPrompt) ? [tokens(page.todayPrompt), "Read today"] : null,
            ].filter(Boolean).map(([v, t]) => `<div class="figure"><div class="v">${esc(v)}</div><div class="t">${esc(t)}</div></div>`).join("");
            const engines = (page.engines || []).map(({ server }) => `<div class="card">
                <div class="row"><span class="dot ${statusDot(server.status)}"></span><span class="name grow ellipsis">${esc(server.model || server.engine)}</span><span class="pill">${esc(server.engine)}</span></div>
                <div class="figures">
                  <div class="figure"><div class="v">${esc(speed(server.generationTPS))}</div><div class="t">Writing</div></div>
                  <div class="figure"><div class="v">${num(server.activeRequests) ? server.activeRequests : "–"}</div><div class="t">Requests now</div></div>
                  ${num(server.memoryUsedGB) ? `<div class="figure"><div class="v">${esc(gb(server.memoryUsedGB))}</div><div class="t">Memory</div></div>` : ""}
                </div></div>`).join("");
            const doctor = (page.doctor || []).map((f) => `<div class="card finding s${esc(f.severity)}">
                <div class="name">${esc(f.title)}</div><div class="small" style="margin-top:4px">${esc(f.evidence)}</div>
                <div class="muted small" style="margin-top:6px">${esc(f.advice)}</div>
                ${f.task ? `<a class="small" style="display:inline-block;margin-top:6px" href="#/task/${encodeURIComponent(JSON.stringify(f.task))}">Open the task ›</a>` : ""}
                ${f.stretch && page.local ? `<a class="small" style="display:inline-block;margin-top:6px" href="#/stretch/${Math.floor(new Date(f.stretch.from) / 1000)}-${Math.ceil(new Date(f.stretch.to) / 1000)}">Open the stretch ›</a>` : ""}</div>`).join("");
            const cards = (page.cards || []).map((c) => `<div class="card">
                <div class="name">${esc(c.name)}</div>
                ${c.status ? `<div class="small ${c.status.tone ? "tone-" + esc(c.status.tone) : ""}">${esc(c.status.value)}</div>` : ""}
                <div class="figures">${(c.figures || []).map((f) => `<div class="figure"><div class="v ${f.tone ? "tone-" + esc(f.tone) : ""}" style="font-size:16px">${esc(f.value)}</div><div class="t">${esc(f.title)}</div></div>`).join("")}</div>
              </div>`).join("");
            return `${back}<h1 class="row">${esc(page.name)}<span class="grow"></span>${page.local ? shareButton("machine", {}) : ""}</h1>
                <p class="sub">${esc([info.chip, info.os].filter(Boolean).join(" · "))}</p>
                <div class="stack">
                  <div class="card">${meters}${figures ? `<div class="figures">${figures}</div>` : ""}</div>
                  ${doctor ? `<h2 style="margin-top:22px">Why it might be slow</h2>${doctor}` : ""}
                  <h2 style="margin-top:22px">Servers</h2>
                  <div class="grid">${engines || `<p class="empty">No inference server on this machine.</p>`}</div>
                  ${page.local ? `<a class="small" href="#/workloads">Workload tests ›</a> · <a class="small" href="#/bench">Standard runs ›</a>` : ""}
                  ${cards ? `<h2 style="margin-top:22px">Graphics</h2><div class="grid">${cards}</div>` : ""}
                </div>`;
        },
    },
};

// MARK: Insights

// A time as "14:05" today, else "Nov 23 14:05"; from an ISO string or a Date.
function when(iso) {
    const date = new Date(iso);
    if (isNaN(date)) return "";
    const today = new Date().toDateString() === date.toDateString();
    return today ? clock(date) : date.toLocaleDateString([], { month: "short", day: "numeric" }) + " " + clock(date);
}

// One finding: what it is, where, and the readings behind it.
function insight(item, machine) {
    const where = [machine, item.model, item.engine, item.server].filter(Boolean).join(" · ");
    const evidence = item.evidence || {};
    const readings = [].concat(evidence.observed || [], evidence.calculated || [])
        .map((r) => `<div class="figure"><div class="v" style="font-size:15px">${esc(r.value)}</div><div class="t">${esc(r.label)}</div></div>`).join("");
    const tone = item.state === "resolved" ? "s1" : item.priority >= 2 ? "s3" : "";
    return `<div class="card finding ${tone}">
        <div class="row"><span class="name grow">${esc(item.title)}</span><span class="pill">${esc(item.state === "resolved" ? "resolved" : when(item.opened))}</span></div>
        ${item.summary ? `<div class="small" style="margin-top:4px">${esc(item.summary)}</div>` : ""}
        <div class="muted small ellipsis" style="margin-top:6px">${esc(where)}</div>
        ${readings ? `<div class="figures">${readings}</div>` : ""}
      </div>`;
}

// One alert as the log keeps it: when, how loud (or the all clear), what, about which machine, and where it went.
function alertRow(e) {
    const tag = e.resolved ? "Clear" : e.severity === "critical" ? "Critical" : e.severity === "info" ? "Info" : "Warning";
    const tone = { Critical: "bad", Warning: "warn", Info: "info", Clear: "good" }[tag];
    const failed = (e.channels || []).some((c) => c.problem);
    return `<div class="row small alert-row" title="${esc([e.title, e.body, e.outcomeText].filter(Boolean).join("\n"))}">
        <span class="muted" style="white-space:nowrap">${esc(when(new Date(e.time * 1000)))}</span>
        <span class="sev tone-${tone}">${tag}</span>
        <span class="grow ellipsis">${esc(e.title)}${e.machine ? ` <span class="muted">(${esc(e.machine)})</span>` : ""}</span>
        <span class="ellipsis ${failed ? "tone-bad" : "muted"}" style="max-width:45%">${esc(e.outcomeText)}</span></div>`;
}

// One target as `GET /targets` gives it: its sentence and state, the budget left, the burn, and what it says.
function targetCard(t) {
    const st = t.status || {};
    const tag = { burningFast: ["Burning Fast", "bad"], burningSteadily: ["Burning", "warn"], usedUp: ["Budget Used Up", "warn"], ok: ["Within Budget", "good"],
                  tooFew: ["Too Few Requests", "info"] }[st.state] || ["Not Judged Yet", "info"];
    const left = Math.max(0, Math.min(1, st.budgetLeft || 0));
    const fill = left > 0.5 ? "var(--green)" : left > 0 ? "var(--amber)" : "var(--red)";
    const burn = (v) => num(v) ? (v >= 10 ? v.toFixed(0) : v.toFixed(1)) + "×" : "–";
    const burns = num(st.burn1h) || num(st.burn6h) ? ` · burn ${burn(st.burn1h)} 1 h, ${burn(st.burn6h)} 6 h` : "";
    return `<div class="card finding">
        <div class="row"><span class="name grow">${esc(t.sentence)}</span><span class="sev tone-${tag[1]}">${tag[0]}</span></div>
        <div class="muted small" style="margin-top:2px">${esc(t.scope)}${t.machine ? ` on ${esc(t.machine)}` : ""} · over ${t.days === 1 ? "1 day" : `${t.days} days`}</div>
        <div class="meter" style="margin-top:8px"><i style="width:${(left * 100).toFixed(0)}%;background:${fill}"></i></div>
        <div class="muted small" style="margin-top:4px">${(left * 100).toFixed(0)}% of budget left${burns}</div>
        <div class="small" style="margin-top:6px">${esc(t.text)}</div>
      </div>`;
}

pages.insights = {
    paths: () => ["/insights", "/alerts/log?limit=12", "/targets"],
    render([page, log, targets]) {
        if (!page) return loading();
        const open = (page.open || []).map((item) => insight(item, ""));
        for (const machine of page.fleet || []) for (const item of machine.open || []) open.push(insight(item, machine.name));
        const forecasts = ((page.forecasts && page.forecasts.forecasts) || []).map((f) => `<div class="card finding">
            <div class="name">${esc(f.title)}</div>
            <div class="muted small" style="margin-top:2px">${esc(f.subject)}</div>
            <div class="small" style="margin-top:6px">${esc(f.summary)}</div>
            ${f.earliest && f.latest ? `<div class="muted small" style="margin-top:6px">Between ${esc(when(f.earliest))} and ${esc(when(f.latest))}. ${esc(f.assumes || "")}</div>` : ""}
          </div>`).join("");
        const recent = (page.recent || []).slice(0, 8).map((item) => insight(item, "")).join("");
        const learning = (page.learning || []).map((l) => `<div class="row small"><span class="grow ellipsis">${esc([l.machine, l.model, l.engine].filter(Boolean).join(" · "))}</span>
            <span class="muted">${l.requests} of ${l.needRequests} requests, ${num(l.days) ? l.days.toFixed(1) : "–"} of ${l.needDays} days</span></div>`).join("");
        const quiet = (page.notSharing || []).length ? `<p class="muted small">Not sharing their insights: ${esc(page.notSharing.join(", "))}.</p>` : "";
        return `<h1>Insights</h1><p class="sub">${esc(open.length ? `${open.length} ${open.length === 1 ? "needs" : "need"} attention` : "Nothing needs attention")}</p>
            <div class="stack" data-figure="insights.attention">${open.join("") || `<p class="empty">Every model is running as it normally does.</p>`}</div>
            ${targets && (targets.targets || []).length ? `<h2 style="margin-top:26px">Targets</h2><div class="stack" data-figure="insights.targets">${targets.targets.map(targetCard).join("")}</div>` : ""}
            ${forecasts ? `<h2 style="margin-top:26px">Forecasts</h2><div class="stack" data-figure="insights.forecasts">${forecasts}</div>` : ""}
            ${recent ? `<h2 style="margin-top:26px">Recently</h2><div class="stack" data-figure="insights.history">${recent}</div>` : ""}
            ${log && (log.entries || []).length ? `<h2 style="margin-top:26px">Alerts</h2><div class="card stack" data-figure="insights.alerts">${log.entries.map(alertRow).join("")}
              <p class="muted small" style="margin:6px 0 0">${esc([log.sender ? `${log.sender} sends the mesh's alerts` : "", log.limit ? `at most ${log.limit.toLowerCase()}` : ""].filter(Boolean).join(", "))}.</p></div>` : ""}
            ${learning ? `<h2 style="margin-top:26px">Still learning what is normal</h2><div class="card stack" data-figure="insights.learning">${learning}</div>` : ""}
            ${quiet}`;
    },
};

// MARK: Sessions

function duration(seconds) {
    if (!num(seconds) || seconds < 0) return "–";
    if (seconds < 60) return Math.round(seconds) + " s";
    if (seconds < 3600) return Math.round(seconds / 60) + " min";
    const hours = Math.floor(seconds / 3600);
    return `${hours} h ${Math.round((seconds - hours * 3600) / 60)} min`;
}
const span = (item) => (new Date(item.end) - new Date(item.start)) / 1000;
const wh = (value) => (num(value) ? (value >= 10 ? Math.round(value) : value.toFixed(1)) + " Wh" : "–");
function figure(value, title, tone, id) {
    return `<div class="figure"${id ? ` data-figure="${esc(id)}"` : ""}><div class="v ${tone ? "tone-" + tone : ""}">${esc(value)}</div><div class="t">${esc(title)}</div></div>`;
}

// What the coding agents did over the last week, newest first.
// Tasks that started alike, compared by the model that answered them: the sentence, the figures side by side,
// and the other pairs worth comparing.
function compareBlock(answer) {
    if (!answer) return "";
    const c = answer.comparison;
    const pairs = (answer.pairs || []).map((p) => {
        const on = c && ((c.a === p.a && c.b === p.b) || (c.a === p.b && c.b === p.a));
        return `<a class="pill${on ? " on" : ""}" title="${esc(p.alike)}" href="#/compare/${encodeURIComponent(p.a + "\n" + p.b)}">${esc(p.a)} vs ${esc(p.b)}</a>`;
    }).join(" ");
    if (!c) return `<h2 style="margin-top:22px">Compare alike tasks</h2><p class="muted small">No two models have answered five tasks each that started alike in the last week yet.</p>`;
    const value = (key, v) => !num(v) ? "–" : key === "turns" || key === "retries" ? v.toFixed(1)
        : key === "toolAnswers" ? tokens(v) : key === "energy" ? wh(v) : duration(v);
    const rows = c.figures.map((f) => `<div class="row small"><span class="grow">${esc(f.label)}</span>
        <span style="width:90px;text-align:right">${esc(value(f.key, f.a))}</span>
        <span style="width:110px;text-align:right" class="${f.verdict === "better" ? "tone-good" : f.verdict === "worse" ? "tone-bad" : ""}">${esc(value(f.key, f.b))}${f.verdict === "better" || f.verdict === "worse" ? " " + esc(f.verdict) : ""}</span></div>`).join("");
    return `<h2 style="margin-top:22px">Compare alike tasks</h2>
        ${pairs ? `<div style="margin:0 0 10px">${pairs}</div>` : ""}
        <div class="card"><div>${esc(c.sentence)}</div>
        <div class="rows" style="margin-top:10px"><div class="row small muted"><span class="grow"></span>
          <span style="width:90px;text-align:right">${esc(c.a)} (${c.aTasks})</span><span style="width:110px;text-align:right">${esc(c.b)} (${c.bTasks})</span></div>${rows}</div>
        ${(c.notes || []).map((n) => `<p class="muted small" style="margin:6px 0 0">${esc(n)}</p>`).join("")}</div>`;
}
pages.compare = {
    paths: (arg) => {
        const [a, b] = (arg || "").split("\n");
        return [a && b ? `/xray/compare?days=7&a=${encodeURIComponent(a)}&b=${encodeURIComponent(b)}` : "/xray/compare?days=7"];
    },
    render([answer]) {
        if (!answer) return loading();
        return `<a class="back" href="#/sessions">‹ Sessions</a>${compareBlock(answer)}`;
    },
};

pages.sessions = {
    paths: () => (drill.id ? [drillPath("/xray")] : ["/xray?days=7", "/xray/compare?days=7"]),
    render([page, compare]) {
        if (!page) return loading();
        const list = (page.sessions || []).slice().sort((a, b) => new Date(b.start) - new Date(a.start));
        const cards = list.map((s) => `<a class="card" href="#/session/${encodeURIComponent(s.id)}">
            <div class="row"><span class="name grow ellipsis">${esc(s.project || s.name)}</span><span class="pill">${esc(s.name)}</span></div>
            <div class="muted small">${esc(when(s.start))} · ${esc(duration(span(s)))}${s.machine ? " · " + esc(s.machine) : ""}</div>
            <div class="tally" style="margin-top:10px">
              ${num(s.tasks) ? `<span><b>${s.tasks}</b>${s.tasks === 1 ? "task" : "tasks"}</span>` : ""}
              <span><b>${s.calls}</b>${s.calls === 1 ? "call" : "calls"}</span>
              <span><b>${esc(tokens(s.prompt))}</b>read</span>
              <span><b>${esc(tokens(s.output))}</b>written</span>
              ${s.errors ? `<span><b style="color:var(--red)">${s.errors}</b>${s.errors === 1 ? "error" : "errors"}</span>` : ""}
            </div></a>`).join("");
        return `<h1>Sessions</h1><p class="sub">${drill.id ? "What the drill's coding agent asked the model" : "What the coding agents asked the models, the last 7 days"}</p>
            ${drill.id ? "" : sessionsSwitch("sessions")}
            ${compare && compare.comparison ? compareBlock(compare) : ""}
            <div class="stack" style="margin-top:22px" data-figure="sessions.list">${cards || `<p class="empty">No coding agent has reported a session this week. See Agents in the app to connect one.</p>`}</div>`;
    },
};

function sessionsSwitch(on) {
    return `<div class="switch-row"><a class="pill${on === "sessions" ? " on" : ""}" href="#/sessions">Sessions</a>
        <a class="pill${on === "tools" ? " on" : ""}" href="#/tools" data-view="tools">Tools</a></div>`;
}

// The Token river (`GET /river`): the last five minutes of tokens written a second stacked above the line and
// tokens read below it, each band's cached reads hatched, surges marked; stacked by server, machine, model or agent.
// The same as the apps' River view on the Monitor's throughput card.
const riverGroups = [["server", "Server"], ["machine", "Machine"], ["model", "Model"], ["agent", "Agent"]];
function riverBy() {
    try { const by = localStorage.getItem("tokenmeter.riverBy"); return riverGroups.some(([id]) => id === by) ? by : "server"; } catch (error) { return "server"; }
}
const riverColors = ["var(--blue)", "var(--violet)", "#f07fd2", "#a6dbff", "#7b93ff", "var(--teal)", "#b4e35a"];
function riverColor(band, index) { return band.key === "Not named" || band.key === "Other" ? "#6c7a94" : riverColors[index % riverColors.length]; }
function riverShort(v) { return v >= 10000 ? Math.round(v / 1000) + "k" : v >= 1000 ? (v / 1000).toFixed(1) + "k" : v >= 10 || v === 0 ? String(Math.round(v)) : v.toFixed(1); }
function riverNice(v) {
    if (!(v > 0)) return 1;
    const step = Math.pow(10, Math.floor(Math.log10(v)));
    for (const f of [1, 2, 2.5, 5, 10]) if (f * step >= v * 1.05) return f * step;
    return 10 * step;
}
// Labels for the River's surge marks ([{x, ratio}]) on one line between left and right, never touching: a label
// starts just right of its mark (pulled left at the right edge), and surges whose labels would touch share one,
// "3 surges, up to 12.5×", starting at the first. The same as TokenRiver.surgeLabels in the apps.
function surgeText(count, top) { return count === 1 ? `Surge ${top.toFixed(1)}×` : `${count} surges, up to ${top.toFixed(1)}×`; }
function surgeLabels(marks, left, right, width, gap = 8) {
    const placed = (g) => {
        g.text = surgeText(g.count, g.top);
        const size = width(g.text);
        g.start = Math.max(left, Math.min(g.anchor + 4, right - size));
        g.end = g.start + size;
        return g;
    };
    const groups = [];
    for (const m of [...marks].sort((a, b) => a.x - b.x)) {
        let g = placed({ anchor: m.x, count: 1, top: m.ratio });
        while (groups.length && g.start < groups[groups.length - 1].end + gap) {
            const last = groups.pop();
            g = placed({ anchor: last.anchor, count: last.count + g.count, top: Math.max(last.top, g.top) });
        }
        groups.push(g);
    }
    return groups.map((g) => ({ start: g.start, text: g.text, count: g.count }));
}
// A label's width in the chart's own units (11 px text in the SVG's viewBox), measured in the page's font.
let surgeMeasure = null;
function surgeTextWidth(text) {
    try {
        if (!surgeMeasure) {
            surgeMeasure = document.createElement("canvas").getContext("2d");
            surgeMeasure.font = `11px ${getComputedStyle(document.body).fontFamily || "sans-serif"}`;
        }
        return surgeMeasure.measureText(text).width;
    } catch (error) { return text.length * 6.5; }
}
function riverSvg(river) {
    const width = 760, height = 240, left = 44, top = 4, plot = height - 22, axis = top + plot * 0.45;
    const up = axis - top, down = top + plot - axis, times = river.times, n = times.length, t0 = times[0], t1 = times[n - 1];
    const outMax = riverNice(river.peakOutput), inMax = riverNice(river.peakInput);
    const x = (i) => (left + (times[i] - t0) / Math.max(1, t1 - t0) * (width - left)).toFixed(1);
    const base = { up: new Array(n).fill(0), down: new Array(n).fill(0) };
    const layer = (stack, values, sign, scale, size) => {
        const y = (v) => (axis + sign * Math.min(1, v / scale) * size).toFixed(1);
        const top = values.map((v, i) => `${x(i)} ${y(stack[i] + v)}`), bottom = [];
        for (let i = n - 1; i >= 0; i--) bottom.push(`${x(i)} ${y(stack[i])}`);
        values.forEach((v, i) => { stack[i] += v; });
        return `M${top.join("L")}L${bottom.join("L")}Z`;
    };
    let shapes = "";
    river.bands.forEach((band, index) => {
        const c = riverColor(band, index);
        shapes += `<path d="${layer(base.up, band.output, -1, outMax, up)}" fill="${c}" fill-opacity="0.85"/>`;
        if (!river.inputKnown) return;
        shapes += `<path d="${layer(base.down, band.input, 1, inMax, down)}" fill="${c}" fill-opacity="0.6"/>`;
        const cached = layer(base.down, band.cached, 1, inMax, down);
        shapes += `<path d="${cached}" fill="${c}" fill-opacity="0.22"/><path d="${cached}" fill="url(#river-hatch)"/>`;
    });
    let grid = "";
    for (const g of [0.5, 1]) {
        grid += `<line x1="${left}" x2="${width}" y1="${axis - up * g}" y2="${axis - up * g}" stroke="currentColor" stroke-opacity="0.08"/>
            <line x1="${left}" x2="${width}" y1="${axis + down * g}" y2="${axis + down * g}" stroke="currentColor" stroke-opacity="0.08"/>
            <text x="${left - 6}" y="${axis - up * g + 3}" text-anchor="end" font-size="10" fill="currentColor" opacity="0.55">${riverShort(outMax * g)}</text>
            ${river.inputKnown ? `<text x="${left - 6}" y="${axis + down * g + 3}" text-anchor="end" font-size="10" fill="currentColor" opacity="0.55">${riverShort(inMax * g)}</text>` : ""}`;
    }
    let clocks = "";
    for (let k = 0; k <= 3; k++) {
        const at = t0 + (t1 - t0) * k / 3;
        clocks += `<text x="${left + (width - left) * k / 3}" y="${height - 4}" text-anchor="${k === 0 ? "start" : k === 3 ? "end" : "middle"}" font-size="10" fill="currentColor" opacity="0.55">${esc(new Date(at * 1000).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" }))}</text>`;
    }
    const marks = (river.surges || []).map((s) => ({ x: left + (s.time - t0) / Math.max(1, t1 - t0) * (width - left), ratio: s.ratio }));
    // One line of labels that never overlap: surges close together share one ("3 surges, up to 12.5×").
    const surges = marks.map((m) => `<line x1="${m.x}" x2="${m.x}" y1="${top + 26}" y2="${top + plot}" stroke="var(--amber)" stroke-dasharray="3 3"/>`).join("")
        + surgeLabels(marks, left, width, surgeTextWidth).map((l) =>
            `<text x="${l.start.toFixed(1)}" y="${top + 22}" font-size="11" fill="var(--amber)">${esc(l.text)}</text>`).join("");
    const lower = river.inputKnown ? "Read tok/s (cached hatched)" : "Read tok/s: no server here counts prompt tokens";
    return `<svg class="token-river" viewBox="0 0 ${width} ${height}" role="img" aria-label="Tokens written and read a second, the last five minutes">
        <defs><pattern id="river-hatch" width="6" height="6" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><line x1="0" y1="0" x2="0" y2="6" stroke="#fff" stroke-opacity="0.4"/></pattern></defs>
        ${grid}<line x1="${left}" x2="${width}" y1="${axis}" y2="${axis}" stroke="currentColor" stroke-opacity="0.3"/>${shapes}${surges}
        <text x="${left + 4}" y="${top + 10}" font-size="10" fill="currentColor" opacity="0.6">Written tok/s</text>
        <text x="${left + 4}" y="${top + plot - 3}" font-size="10" fill="currentColor" opacity="0.6">${lower}</text>${clocks}</svg>`;
}
function riverBlock(river) {
    if (!river || !river.times) return "";
    const by = riverBy();
    const pills = riverGroups.map(([id, title]) => `<a class="pill${id === by ? " on" : ""}" href="javascript:void 0" data-river-by="${id}">${title}</a>`).join("");
    const empty = river.bands.length === 0 || river.times.length < 2;
    const legend = river.bands.map((band, index) => `<span><i style="background:${riverColor(band, index)}"></i>${esc(band.name)} <b>${esc(riverShort(band.output[band.output.length - 1] || 0))} tok/s</b></span>`).join("");
    return `<div class="card" style="margin-bottom:22px" data-figure="monitor.speedChart">
        <div class="row"><b class="grow">Token River</b><span class="switch-row" style="margin:0">${pills}</span></div>
        ${empty ? `<p class="empty">Nothing flowing in the last five minutes.</p>` : riverSvg(river)}
        <div class="river-legend small">${legend}</div>
        ${(river.surges || []).length ? `<div class="muted small">Surge: the flow rose to 3× or more its usual level (the median of the 10 minutes before, at least 20 tok/s).</div>` : ""}</div>`;
}
document.addEventListener("click", (event) => {
    const pill = event.target.closest ? event.target.closest("[data-river-by]") : null;
    if (!pill) return;
    event.preventDefault();
    try { localStorage.setItem("tokenmeter.riverBy", pill.dataset.riverBy); } catch (error) { /* storage is off */ }
    show();
});

// Each tool's calls across sessions (`GET /xray/tools`): success, median and p90, the time on the critical path,
// retries, where its time went, tokens back and how many prompts carried them, against the window before. A row
// opens its slowest and failed calls, each opening its task's trace. The same as the apps' Tools view.
function toolSeconds(seconds) {
    if (!num(seconds)) return "–";
    if (seconds < 1) return Math.round(seconds * 1000) + " ms";
    return seconds < 60 ? seconds.toFixed(1) + " s" : minutesSeconds(seconds);
}
function toolVersus(t) {
    const b = t.before;
    if (!b || b.calls < 5) return `<span class="muted">–</span>`;
    const ended = t.calls - t.running;
    const points = Math.round(100 * ((ended ? t.failed / ended : 0) - b.failed / b.calls));
    if (points >= 10) return `<span class="tone-bad">fails ▲ ${points} pts</span>`;
    if (!(b.p90 > 0)) return `<span class="muted">–</span>`;
    const change = Math.round(100 * (t.p90 / b.p90 - 1));
    if (change >= 25) return `<span class="tone-bad">p90 ▲ ${change}%</span>`;
    if (change <= -25) return `<span class="tone-good">p90 ▼ ${-change}%</span>`;
    return `<span class="muted">${change >= 0 ? "▲" : "▼"} ${Math.abs(change)}%</span>`;
}
function toolSplit(t) {
    const s = t.split;
    const whole = s ? s.beforeServer + s.onTheWay + s.inServer : 0;
    if (!s || !(whole > 0)) return `<span class="muted">${t.server ? "not timed by a proxy" : "agent's own, no split"}</span>`;
    const part = (cls, v, label) => `<i class="${cls}" style="flex-grow:${(v / whole).toFixed(4)}" title="${label}: ${esc(toolSeconds(v / s.calls))} a call"></i>`;
    return `<span class="tool-split">${part("w-before", s.beforeServer, "Before the server")}${part("w-way", s.onTheWay, "On the way")}${part(t.subagent ? "w-transfer" : "w-server", s.inServer, "In the server")}</span>`;
}
function toolsBlock(answer) {
    const groups = [];
    for (const t of answer.tools) {
        const title = t.server ? `${t.server} · MCP server${t.machine ? " on " + t.machine : ""}` : "Agent's own tools";
        let group = groups.find((g) => g.title === title);
        if (!group) groups.push(group = { title, own: !t.server, tools: [] });
        group.tools.push(t);
    }
    groups.sort((a, b) => (a.own === b.own ? 0 : a.own ? 1 : -1));
    const share = (t) => (answer.taskSeconds > 0 ? ` · ${Math.round(100 * t.critical / answer.taskSeconds)}%` : "");
    const rows = groups.map((g) => `<tr class="tool-group"><td colspan="11">${esc(g.title)}</td></tr>` + g.tools.map((t) => {
        const calls = (t.examples || []).map((e) => {
            const end = new Date(new Date(e.start).getTime() + e.seconds * 1000).toISOString();
            const link = JSON.stringify({ session: e.session.split("|").slice(0, -1).join("|"), start: e.start, end, number: e.task, trace: true });
            return `<a href="#/task/${encodeURIComponent(link)}">${esc(when(e.start))} · ${esc(toolSeconds(e.seconds))}${e.ok === false ? ` · <span class="tone-bad">failed</span>` : ""} · task ${e.task} ›</a>`;
        }).join("");
        return `<tr class="tool-row" data-tool-row="${esc(t.name + "|" + (t.server || ""))}">
            <td><b>${esc(t.name)}</b>${t.subagent ? ` <span class="muted">subagent</span>` : ""}</td>
            <td>${t.calls}</td><td class="${t.success < 0.8 ? "tone-bad" : ""}">${Math.round(100 * t.success)}%</td>
            <td>${esc(toolSeconds(t.median))}</td><td>${esc(toolSeconds(t.p90))}</td>
            <td>${esc(toolSeconds(t.critical))}${share(t)}</td><td class="${t.retries >= 5 ? "tone-warn" : ""}">${t.retries}</td>
            <td class="left">${toolSplit(t)}</td>
            <td class="${(t.tokensBack || 0) >= 4000 ? "tone-warn" : ""}">${num(t.tokensBack) ? esc(tokens(t.tokensBack)) : "–"}</td>
            <td>${num(t.rereads) ? t.rereads.toFixed(1) + "×" : "–"}</td><td>${toolVersus(t)}</td></tr>
            <tr class="tool-calls" hidden><td colspan="11"><div class="muted small">Used by ${esc((t.agents || []).join(", "))}. Its slowest and failed calls; each opens its task's trace.</div>${calls}</td></tr>`;
    }).join("")).join("");
    const inferred = answer.links !== "exact" && answer.links !== "none" ? " Some tools were placed under their step by time: the agent's reporter sent no call ids." : "";
    return `<div class="card tools-card"><div class="muted small">${answer.calls} calls in ${answer.tasks} ${answer.tasks === 1 ? "task" : "tasks"}</div>
        <div class="table-wrap"><table class="tools"><thead><tr><th class="left">Tool</th><th>Calls</th><th>Success</th><th>Median</th><th>p90</th>
        <th>On critical path</th><th>Retries</th><th class="left">Where its time goes</th><th>Tokens back / call</th><th>Carried</th><th>vs before</th></tr></thead>
        <tbody>${rows}</tbody></table></div>
        <p class="muted small">On critical path: the tool's time no longer call of the same step covered, and its share of the tasks' time. Tokens back are inferred from how much the next prompt grew, split between a step's tools by answer size. Carried: how many prompts sent those tokens, on average, before a compaction. Click a row for its slowest and failed calls.${inferred}</p></div>`;
}
document.addEventListener("click", (event) => {
    const row = event.target.closest ? event.target.closest("tr.tool-row") : null;
    if (!row) return;
    const calls = row.nextElementSibling;
    if (calls) calls.hidden = !calls.hidden;
    if (calls && !calls.hidden) openTools.add(row.dataset.toolRow); else openTools.delete(row.dataset.toolRow);
});
const openTools = new Set();
pages.tools = {
    paths: (arg) => {
        const [days, agent] = (arg || "7").split("|");
        return [`/xray/tools?days=${encodeURIComponent(days || "7")}${agent ? "&agent=" + encodeURIComponent(agent) : ""}`];
    },
    render([answer], arg) {
        const [days, agent] = (arg || "7").split("|");
        const head = `<h1>Sessions</h1><p class="sub">Each tool's calls across all sessions</p>${sessionsSwitch("tools")}`;
        if (!answer) return head + loading();
        const dayPills = [["1", "1 day"], ["7", "7 days"], ["30", "30 days"]].map(([d, label]) =>
            `<a class="pill${(days || "7") === d ? " on" : ""}" href="#/tools/${d}${agent ? "|" + encodeURIComponent(agent) : ""}">${label}</a>`).join(" ");
        const agentPills = [["", "All agents"]].concat((answer.agents || []).map((a) => [a, a])).map(([a, label]) =>
            `<a class="pill${(agent || "") === a ? " on" : ""}" href="#/tools/${days || "7"}${a ? "|" + encodeURIComponent(a) : ""}">${esc(label)}</a>`).join(" ");
        const body = answer.tools.length ? toolsBlock(answer)
            : `<p class="empty">No tool calls reported in this time. Connect a coding agent on the Agents page of the app to see its tools here.</p>`;
        const html = `${head}<div class="switch-row">${dayPills}<span class="grow"></span>${answer.agents && answer.agents.length > 1 ? agentPills : ""}</div>${body}`;
        setTimeout(() => {
            for (const row of document.querySelectorAll("tr.tool-row")) if (openTools.has(row.dataset.toolRow)) row.nextElementSibling.hidden = false;
        }, 0);
        return html;
    },
};

// What coding agents are doing now (`GET /agents/live`): the tool calls and model requests running, on top with
// their time ticking (amber past the tool's own p90), then the latest that ended. A row opens its task's trace.
// The same as the apps' Agents Live card. The agent picked, Failures only and Pause stay while the page refreshes.
const liveView = { agent: "", failures: false, paused: null, last: null };
function liveStatus(i, running) {
    if (running) {
        if (i.kind === "tool") {
            if (i.late) return [`running · past ${i.lateBasis === "30 s" ? "30 s" : "its p90 " + toolSeconds(i.lateAfter)}`, "tone-warn"];
            return [`running${num(i.usual) ? " · usually " + toolSeconds(i.usual) : ""}`, "tone-info"];
        }
        return [i.kind === "step" ? "waiting on the model" : "working", "tone-info"];
    }
    if (i.ok === false) return ["failed", "tone-bad"];
    if (i.kind === "step") {
        const parts = [i.asked ? (i.asked === 1 ? "asked for 1 tool" : `asked for ${i.asked} tools`) : "answered"];
        if (num(i.firstToken)) parts.push("first token " + toolSeconds(i.firstToken));
        return [parts.join(" · "), "muted"];
    }
    return [i.kind === "task" ? "done" : "ok", "tone-good"];
}
function livePlace(i) {
    if (i.kind === "task") return "";
    if (i.kind === "step") return i.server ? (i.server.startsWith("localhost:") ? ":" + i.server.slice(10) : i.server) : "";
    return i.server || "agent's own";
}
const liveSeen = { "reporter": "reporter", "mcp-proxy": "MCP Proxy only", "mcp-wrap": "mcp-wrap only",
    "reporter+mcp-proxy": "reporter + MCP Proxy", "reporter+mcp-wrap": "reporter + mcp-wrap" };
function agentsLive(answer) {
    if (answer) liveView.last = answer;
    const shown = liveView.paused || answer || liveView.last;
    if (!shown || (!(shown.running || []).length && !(shown.recent || []).length)) return `<div id="agents-live"></div>`;
    const agents = [...new Set(shown.running.concat(shown.recent).map((i) => i.agent))].sort();
    const keep = (i) => (!liveView.agent || i.agent === liveView.agent) && (!liveView.failures || i.ok === false || i.late === true);
    const rows = shown.running.filter(keep).map((i) => [i, true]).concat(shown.recent.filter(keep).slice(0, 12).map((i) => [i, false]));
    const body = rows.map(([i, running]) => {
        const [text, tone] = liveStatus(i, running);
        const late = running && i.late;
        const href = i.link ? `#/task/${encodeURIComponent(JSON.stringify(Object.assign({}, i.link, { trace: true })))}` : "";
        return `<tr class="${late ? "live-late" : running ? "live-running" : ""}${href ? " live-link" : ""}"${href ? ` data-href="${esc(href)}"` : ""}>
            <td>${esc(clock(new Date(i.start)))}</td><td class="left ellipsis">${esc(i.agent)}</td><td class="left ellipsis">${esc(i.machine || "this machine")}</td><td class="left ellipsis">${esc(i.project || "–")}</td>
            <td class="left"><span class="kind kind-${esc(i.kind)}">${i.kind === "step" ? "model" : esc(i.kind)}</span></td>
            <td class="left ellipsis">${running ? `<b>${esc(i.name)}</b>` : esc(i.name)}${i.subagent ? ` <span class="muted">(subagent)</span>` : ""}</td>
            <td class="left ellipsis muted">${esc(livePlace(i))}</td>
            <td class="${late ? "tone-warn" : ""}">${late ? `<b>${esc(toolSeconds(i.seconds))}</b>` : esc(toolSeconds(i.seconds))}</td>
            <td class="left ${tone}">${esc(text)}</td><td class="left muted small">${esc(liveSeen[i.via] || i.via)}</td></tr>`;
    }).join("");
    const pills = agents.length > 1 ? [["", "All agents"]].concat(agents.map((a) => [a, a])).map(([a, label]) =>
        `<button class="pill${liveView.agent === a ? " on" : ""}" data-live-agent="${esc(a)}">${esc(label)}</button>`).join(" ") : "";
    return `<div id="agents-live" class="card tools-card" style="margin-bottom:22px" data-figure="monitor.live">
        <div class="switch-row" style="margin:0"><div><div class="name">Agents Live</div><div class="muted small">Model requests and tool calls as they happen on every machine, as the agents and the MCP Proxy saw them</div></div>
          <span class="grow"></span>${pills}
          <button class="pill${liveView.failures ? " on" : ""}" data-live-failures>Failures only</button>
          <button class="pill" data-live-pause>${liveView.paused ? "Resume" : "Pause"}</button></div>
        ${rows.length ? `<div class="table-wrap"><table class="tools live"><thead><tr><th>Time</th><th class="left">Agent</th><th class="left">Machine</th><th class="left">Project</th><th></th><th class="left">Name</th>
          <th class="left">Where</th><th>Time taken</th><th class="left">Status</th><th class="left">Seen by</th></tr></thead><tbody>${body}</tbody></table></div>`
          : `<p class="muted small">${liveView.failures ? "No failed or late calls lately." : "Nothing from this agent lately."}</p>`}
        <p class="muted small">Running rows stay on top with their time ticking. Amber: past that tool's own p90 this week (10 calls or more), else past 30 s. Tap a row to open its task's trace.</p></div>`;
}
document.addEventListener("click", (event) => {
    const target = event.target.closest ? event.target.closest("#agents-live button, #agents-live tr.live-link") : null;
    if (!target) return;
    if (target.dataset.href) { location.hash = target.dataset.href; return; }
    if (target.dataset.liveAgent !== undefined) liveView.agent = target.dataset.liveAgent;
    else if (target.dataset.liveFailures !== undefined) liveView.failures = !liveView.failures;
    else if (target.dataset.livePause !== undefined) liveView.paused = liveView.paused ? null : liveView.last;
    const box = document.getElementById("agents-live");
    if (box) box.outerHTML = agentsLive(null);
});

// Where a task's wait went: the sentence, a strip whose parts add up to the task, who was watching, and each part
// opening its evidence. Parts opened stay open while the page refreshes.
const openWaits = new Set();
document.addEventListener("toggle", (event) => {
    const key = event.target && event.target.dataset ? event.target.dataset.wait : undefined;
    if (!key) return;
    if (event.target.open) openWaits.add(key); else openWaits.delete(key);
}, true);
// A task as its agent loop ran it (`GET /xray/trace`): each step with the tools it asked for under it, a subagent's
// steps under the call that started it, and the time nothing was seen as its own rows, a bar each on one time axis.
// Fetched when opened, kept while the page refreshes; a row opens its evidence.
const traces = new Map();
// "1 min 05 s": for times where the seconds still matter (a trace's axis, a tool's calls).
function minutesSeconds(seconds) {
    const whole = Math.round(seconds);
    return `${Math.floor(whole / 60)} min ${String(whole % 60).padStart(2, "0")} s`;
}
function traceSeconds(seconds) {
    if (!num(seconds)) return "–";
    if (seconds === 0) return "0 s";
    if (seconds < 1) return Math.round(seconds * 1000) + " ms";
    if (seconds < 10) return seconds.toFixed(1) + " s";
    return seconds < 60 ? Math.round(seconds) + " s" : minutesSeconds(seconds);
}
const traceOrder = new Map();
document.addEventListener("toggle", (event) => {
    const el = event.target;
    if (!el || !el.dataset || !el.dataset.trace || !el.open) return;
    loadTrace(el.dataset.trace, el.dataset.session, Number(el.dataset.task));
}, true);
document.addEventListener("click", (event) => {
    const button = event.target.closest ? event.target.closest("[data-trace-order]") : null;
    if (!button) return;
    const key = button.dataset.traceKey;
    traceOrder.set(key, button.dataset.traceOrder);
    paintTrace(key);
});
async function loadTrace(key, session, task) {
    try {
        traces.set(key, await get(drillPath(`/xray/trace?id=${encodeURIComponent(session)}&task=${task}`)));
    } catch (error) {
        traces.set(key, { failed: true });
    }
    paintTrace(key);
}
function paintTrace(key) {
    const box = document.querySelector(`[data-trace="${CSS.escape(key)}"] .trace-body`);
    if (box) box.innerHTML = traceBody(key);
}
function traceRows(trace, slowest) {
    if (!slowest) return trace.rows;
    const under = new Map();
    for (const row of trace.rows) {
        const parent = row.parent || 0;
        if (!under.has(parent)) under.set(parent, []);
        under.get(parent).push(row);
    }
    const out = [];
    const walk = (parent) => (under.get(parent) || []).slice().sort((a, b) => b.seconds - a.seconds).forEach((row) => { out.push(row); walk(row.id); });
    walk(0);
    return out;
}
function traceMeta(row) {
    const parts = [];
    if (row.kind === "step") {
        if (num(row.firstToken)) parts.push(`first token ${traceSeconds(row.firstToken)}`);
        parts.push(`${tokens(row.prompt)} in${row.cached ? ` (${tokens(row.cached)} cached)` : ""} / ${tokens(row.output)} out`);
        if (row.asked) parts.push(row.asked === 1 ? "1 tool" : `${row.asked} tools`);
        if (row.final) parts.push("final answer");
        if (row.ok === false) parts.push("failed");
    } else if (row.kind === "tool") {
        if (row.server) parts.push(`${row.server}${row.machine ? "@" + row.machine : ""}`);
        if (num(row.tokensBack)) parts.push(`~${tokens(row.tokensBack)} back`);
        if (row.running) parts.push("running");
        if (row.ok === false) parts.push("failed");
    } else {
        parts.push(((row.evidence || [])[0] || "").replace(/^[0-9:]+ to [0-9:]+: /, ""));
    }
    return parts.join(" · ");
}
function traceBar(row, whole, start) {
    const at = (t) => ((new Date(t).getTime() - start) / 1000 / whole) * 100;
    const pieces = [];
    if (row.kind === "unseen") pieces.push(["w-unseen", row.seconds]);
    else if (row.kind === "step") {
        const first = num(row.firstToken) ? Math.min(row.firstToken, row.seconds) : 0;
        pieces.push(["t-first", first], [row.ok === false ? "t-failed" : "w-model", row.seconds - first]);
    } else if (row.ok === false) pieces.push(["t-failed", row.seconds]);
    else {
        if (num(row.beforeServer)) pieces.push(["w-before", row.beforeServer]);
        if (num(row.onTheWay)) pieces.push(["w-way", row.onTheWay]);
        pieces.push([row.subagent || row.label === "Task" ? "w-transfer" : "w-server", Math.max(0, row.seconds - (row.beforeServer || 0) - (row.onTheWay || 0))]);
    }
    const total = Math.max(0.0001, pieces.reduce((sum, p) => sum + p[1], 0));
    const width = Math.max(0.3, (row.seconds / whole) * 100);
    return `<span class="trace-bar${row.alongside ? " faded" : ""}" style="left:${at(row.start).toFixed(2)}%;width:${width.toFixed(2)}%">${pieces
        .map((p) => `<i class="${p[0]}" style="flex-grow:${(p[1] / total).toFixed(4)}"></i>`).join("")}</span>${row.seconds >= 0.5
        ? `<span class="trace-time" style="left:calc(${(at(row.start) + width).toFixed(2)}% + 4px)">${esc(traceSeconds(row.seconds))}</span>` : ""}`;
}
function traceBody(key) {
    const trace = traces.get(key);
    if (!trace) return `<p class="muted small">Reading the trace…</p>`;
    if (trace.failed) return `<p class="muted small">The trace couldn't be read.</p>`;
    const slowest = traceOrder.get(key) === "slowest";
    const whole = Math.max(0.001, trace.seconds), start = new Date(trace.start).getTime();
    const step = whole > 600 ? 120 : whole > 120 ? 30 : whole > 40 ? 10 : whole > 12 ? 2 : 1;
    const ticks = [];
    for (let t = 0; t <= whole; t += step) ticks.push(`<span style="left:${((t / whole) * 100).toFixed(2)}%">${esc(t < 60 ? Math.round(t) + " s" : `${Math.floor(t / 60)}:${String(Math.round(t % 60)).padStart(2, "0")}`)}</span>`);
    const links = trace.links === "exact" ? "Each tool is under the step that asked for it (by call id)."
        : trace.links === "none" ? "No tools ran in this task."
        : "Tools marked inferred were placed under the last step that ended before them.";
    const rows = traceRows(trace, slowest).map((row) => `<details class="trace-row trace-${esc(row.kind)}" data-anchor="trace.${esc(row.kind)}.${esc(row.label)}">
        <summary><span class="trace-label" style="padding-left:${row.depth * 16}px"><i class="dot dot-${esc(row.kind)}${row.ok === false ? " bad" : ""}"></i><b>${esc(row.label)}</b>${row.kind === "step" ? ` ${esc(row.name)}` : ""}${row.link === "inferred" ? ` <em class="tag">inferred</em>` : ""} <span class="muted">${esc(traceMeta(row))}</span></span>
        <span class="trace-lane">${traceBar(row, whole, start)}</span></summary>
        <div class="trace-evidence" style="margin-left:${row.depth * 16 + 14}px">${(row.evidence || []).map((line) => `<div>${esc(line)}</div>`).join("")}</div></details>`).join("");
    return `<div class="seg trace-order"><button class="chip${slowest ? "" : " on"}" data-trace-key="${esc(key)}" data-trace-order="order">In order</button><button class="chip${slowest ? " on" : ""}" data-trace-key="${esc(key)}" data-trace-order="slowest">Slowest first</button></div>
        <p class="muted small" style="margin:6px 0">${esc(links)}</p>
        <div class="trace-axis"><span class="trace-label"></span><span class="trace-lane">${ticks.join("")}</span></div>${rows}
        <p class="muted small" style="margin:8px 0 0">Darker violet: waiting for the first token. Faded bars ran inside another row's time, off the critical path. Tokens back are inferred from how much the next prompt grew. Tap a row for its evidence.</p>`;
}
function traceBlock(session, task) {
    const key = `${session}#${task.id}`;
    let open = traces.has(key) && document.querySelector(`[data-trace="${CSS.escape(key)}"][open]`) !== null;
    if (wantedTrace && wantedTrace.session === session && wantedTrace.task === task.id) {
        wantedTrace = null;
        open = true;
        setTimeout(() => {
            const el = document.querySelector(`[data-trace="${CSS.escape(key)}"]`);
            if (el) el.scrollIntoView({ block: "start" });
            loadTrace(key, session, task.id);
        }, 0);
    }
    return `<details class="trace" data-trace="${esc(key)}" data-session="${esc(session)}" data-task="${esc(task.id)}"${open ? " open" : ""}>
        <summary>Trace</summary><div class="trace-body">${traceBody(key)}</div></details>`;
}

function waitBlock(task, session) {
    const wait = task.breakdown;
    const whole = Math.max(0.001, wait.seconds);
    const pin = (p) => (drill.id ? pinAttributes(`waitPart.${p.key}`, `Task ${task.id}: ${p.label} ${duration(p.seconds)}`) : "");
    const strip = wait.parts.map((p) => `<i class="w-${esc(p.key)}" data-part="${esc(p.key)}"${pin(p)} style="flex-grow:${(p.seconds / whole).toFixed(4)}" title="${esc(p.label)}: ${esc(duration(p.seconds))}"></i>`).join("");
    const parts = wait.parts.map((p) => {
        const key = `${task.id}:${p.key}`;
        return `<details class="wait-part" data-wait="${esc(key)}"${openWaits.has(key) ? " open" : ""}>
            <summary${pin(p)}><i class="w-${esc(p.key)}"></i>${esc(p.label)} ${esc(p.seconds < 60 ? (p.seconds < 10 ? p.seconds.toFixed(1) : Math.round(p.seconds)) + " s" : duration(p.seconds))}</summary>
            ${(p.evidence || []).map((line) => `<div class="muted small">${esc(line)}</div>`).join("")}</details>`;
    }).join("");
    return `<div class="card wait">
        <div><b>Task ${esc(task.id)}</b> · ${esc(clock(new Date(task.start)))}. ${esc(wait.sentence)}</div>
        <div class="wait-strip">${strip}</div>
        <div class="wait-parts">${parts}</div>
        <div class="muted small">${esc(wait.watching + (wait.missing ? " " + wait.missing : ""))}</div>${receiptBlock(task)}${tokenBlock(task)}${session ? traceBlock(session, task) : ""}</div>`;
}

// The task's receipt: turns, retries, time on failed attempts, what ran alongside, tokens, tool bytes and energy by
// meter, each line opening the rows it was worked out from.
function receiptBlock(task) {
    const lines = (task.receipt && task.receipt.lines) || [];
    if (!lines.length) return "";
    return `<div class="receipt">${lines.map((line, index) => {
        const key = `${task.id}:r:${line.key}:${index}`;
        const head = `<b>${esc(line.label)}</b> ${esc(line.text)}`;
        if (!(line.evidence || []).length) return `<div class="small">${head}</div>`;
        return `<details class="wait-part" data-wait="${esc(key)}"${openWaits.has(key) ? " open" : ""}><summary class="small">${head}</summary>
            ${line.evidence.map((row) => `<div class="muted small">${esc(row)}</div>`).join("")}</details>`;
    }).join("")}</div>`;
}

// Where the task's tokens went: the sentence, then (folded) the flow drawn from the same layout as the apps', and
// each band opening the rows it was worked out from. Text never comes into it: only counts.
const flowColors = { hit: "var(--green)", new: "var(--blue)", lost: "var(--red)", thinking: "var(--violet)", answer: "var(--teal)",
    tool: "#a6dbff", cancelled: "var(--amber)", failed: "var(--amber)", cut: "var(--amber)" };
function flowColor(key) { return flowColors[key] || "#8b97b0"; }
function kTokens(n) { return n < 1000 ? String(n) : n < 100000 ? (n / 1000).toFixed(1) + "k" : n < 1000000 ? Math.round(n / 1000) + "k" : (n / 1000000).toFixed(1) + "M"; }
function flowLayout(flow, height, gap = 8, minimum = 2) {
    const columns = [flow.inputs, flow.reads, flow.outputs.concat(flow.waste)];
    const most = Math.max(1, ...columns.map((c) => c.length)) - 1;
    const scale = Math.max(1, height - gap * most) / Math.max(1, flow.read);
    const outScale = flow.written > 0 ? Math.max(1, Math.min(8, Math.floor(flow.read * 0.6 / flow.written))) : 1;
    const nodes = [];
    columns.forEach((bands, column) => {
        let y = 0;
        for (const band of bands) {
            const h = Math.max(minimum, band.tokens * (column === 2 ? scale * outScale : scale));
            nodes.push({ band, column, y, height: h });
            y += h + gap;
        }
    });
    const used = {}, ribbons = [];
    for (const link of flow.links) {
        const source = nodes.find((n) => n.column === 0 && n.band.key === link.from), target = nodes.find((n) => n.column === 1 && n.band.key === link.to);
        if (!source || !target) continue;
        const h = link.tokens * scale;
        ribbons.push({ to: link.to, y0: source.y + (used["0" + link.from] || 0), y1: target.y + (used["1" + link.to] || 0), height: h });
        used["0" + link.from] = (used["0" + link.from] || 0) + h;
        used["1" + link.to] = (used["1" + link.to] || 0) + h;
    }
    return { nodes, ribbons, outScale };
}
function flowSvg(flow, compact) {
    const width = compact ? 340 : 760, height = compact ? 200 : 240, top = 20, bar = 10;
    const layout = flowLayout(flow, height - top - 4);
    const xs = compact ? [104, 214, 9999] : [width * 0.22, width * 0.55, width * 0.78];
    const ribbons = layout.ribbons.map((r) => {
        const x0 = xs[0] + bar, x1 = xs[1], mid = (x0 + x1) / 2, y0 = top + r.y0, y1 = top + r.y1, h = r.height;
        return `<path d="M${x0} ${y0}C${mid} ${y0} ${mid} ${y1} ${x1} ${y1}L${x1} ${y1 + h}C${mid} ${y1 + h} ${mid} ${y0 + h} ${x0} ${y0 + h}Z" fill="${flowColor(r.to)}" fill-opacity="${r.to === "lost" ? 0.42 : 0.24}"/>`;
    }).join("");
    const nodes = layout.nodes.filter((n) => n.column < 2 || !compact).map((n) => {
        const x = xs[n.column], y = top + n.y, left = n.column === 0, lost = n.band.key === "lost";
        const label = `${esc(n.band.label)} ${esc(kTokens(n.band.tokens))}`;
        return `<rect x="${x}" y="${y}" width="${bar}" height="${n.height}" rx="2" fill="${flowColor(n.band.key)}"><title>${label}</title></rect>`
            + (n.band.estimated ? `<rect x="${x}" y="${y}" width="${bar}" height="${n.height}" fill="url(#hatch)"/>` : "")
            + `<text x="${left ? x - 6 : x + bar + 6}" y="${y + n.height / 2 + 4}" text-anchor="${left ? "end" : "start"}" font-size="${compact ? 11 : 12}"${lost ? ' font-weight="600" fill="var(--red)"' : ' fill="currentColor"'}>${label}</text>`;
    }).join("");
    const heads = compact ? "" : [["What went in", xs[0]], ["How it was read", xs[1]], [layout.outScale > 1 ? `What came out (${layout.outScale}× scale)` : "What came out", xs[2]]]
        .map(([words, x]) => `<text x="${x + 5}" y="11" text-anchor="middle" font-size="11" class="muted" fill="currentColor" opacity="0.6">${esc(words)}</text>`).join("");
    const out = compact && flow.written > 0 ? (() => {
        let x = 0;
        const all = flow.outputs.concat(flow.waste);
        return `<text x="0" y="${height + 12}" font-size="11" fill="currentColor" opacity="0.6">Wrote ${esc(kTokens(flow.written))}: ${all.map((b) => esc(b.label.toLowerCase() + " " + kTokens(b.tokens))).join(", ")}</text>`
            + all.map((b) => { const w = b.tokens / flow.written * width; const r = `<rect x="${x}" y="${height + 20}" width="${Math.max(2, w - 2)}" height="8" rx="2" fill="${flowColor(b.key)}"/>`; x += w; return r; }).join("");
    })() : "";
    return `<svg class="token-flow" viewBox="0 0 ${width} ${height + (compact ? 32 : 0)}" role="img" aria-label="${esc(flow.sentence)}">
        <defs><pattern id="hatch" width="4" height="4" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><line x1="0" y1="0" x2="0" y2="4" stroke="#fff" stroke-opacity="0.45"/></pattern></defs>
        ${heads}${ribbons}${nodes}${out}</svg>`;
}
function tokenBlock(task) {
    const flow = task.tokens;
    if (!flow) return "";
    const key = `${task.id}:tokens`;
    const bands = flow.inputs.concat(flow.reads, flow.outputs, flow.waste).map((b) => {
        const bkey = `${task.id}:t:${b.key}`;
        const head = `<i style="background:${flowColor(b.key)}"></i><b>${esc(b.label)}</b> ${esc(kTokens(b.tokens))}${b.seconds >= 0.05 ? `, about ${esc(duration(b.seconds))} of reading` : ""} <span class="muted">· ${esc(b.witness)}${b.estimated ? " · estimated" : ""}</span>`;
        return `<details class="wait-part" data-wait="${esc(bkey)}"${openWaits.has(bkey) ? " open" : ""}><summary class="small">${head}</summary>
            ${(b.evidence || []).map((row) => `<div class="muted small">${esc(row)}</div>`).join("")}</details>`;
    }).join("");
    const compact = window.innerWidth < 700;
    return `<details class="tokens" data-wait="${esc(key)}"${openWaits.has(key) ? " open" : ""}>
        <summary><b>Where the Tokens Went</b><div class="small">${esc(flow.sentence)}</div></summary>
        ${flowSvg(flow, compact)}
        <div class="receipt">${bands}</div>
        ${(flow.notes || []).map((n) => `<div class="muted small">${esc(n)}</div>`).join("")}</details>`;
}

// A task the Doctor linked to ({ session, start, end, number }): the session it falls in, opened in its place.
function holding(sessions, link) {
    const from = new Date(link.start).getTime(), to = new Date(link.end).getTime();
    const found = sessions.find((s) => s.id.startsWith(link.session + "|") && new Date(s.start).getTime() <= to + 1000 && new Date(s.end).getTime() >= from - 1000);
    return found ? found.id : "";
}
// A task linked from elsewhere: its session, looked for as far back as the task ran; its trace opens when `trace`.
function taskLink(arg) {
    try { return JSON.parse(arg); } catch (error) { return null; }
}
let wantedTrace = null;
pages.task = {
    paths: (arg) => {
        const link = taskLink(arg);
        const back = link && link.start ? (Date.now() - new Date(link.start).getTime()) / 86400000 : 0;
        return [`/xray?days=${Math.min(30, Math.max(1, Math.ceil(back + 0.05)))}`];
    },
    render([page], arg) {
        if (!page) return loading();
        const link = taskLink(arg);
        const id = link ? holding(page.sessions || [], link) : "";
        if (id && link.trace) wantedTrace = { session: id, task: link.number || 0, at: link.start };
        if (id) {
            location.replace(`#/session/${encodeURIComponent(id)}`);
            return loading();
        }
        return `<a class="back" href="#/sessions">‹ Sessions</a><p class="empty">That task's session isn't in the last day's sessions any more.</p>`;
    },
};

// MARK: Stretches and workload tests

// A wait in seconds, fine enough for first tokens: "850 ms", "2.4 s", then as duration().
function secs(v) {
    if (!num(v)) return "–";
    if (v < 1) return Math.round(v * 1000) + " ms";
    if (v < 10) return v.toFixed(1) + " s";
    return duration(v);
}

// A stretch the Doctor linked to (`from-to`, seconds since 1970): the lanes that shared it, how busy the engines
// were, and where its slowest tasks spent their time. Read only: a test is started from the app.
pages.stretch = {
    paths: (arg) => {
        const [from, to] = String(arg || "").split("-");
        return [`/room/stretch?from=${encodeURIComponent(from)}&to=${encodeURIComponent(to)}`];
    },
    render([w]) {
        const back = `<a class="back" href="#/room">‹ Room</a>`;
        if (!w) return loading();
        if (!w.lanes) return `${back}<p class="empty">That stretch couldn't be read.</p>`;
        const lanes = w.lanes.map((lane) => {
            const strip = lane.breakdown ? (() => {
                const whole = Math.max(0.001, lane.breakdown.seconds);
                return `<div class="wait-strip" style="margin-top:10px">${lane.breakdown.parts.map((p) => `<i class="w-${esc(p.key)}" style="flex-grow:${(p.seconds / whole).toFixed(4)}" title="${esc(p.label)}: ${esc(duration(p.seconds))}"></i>`).join("")}</div>`;
            })() : "";
            return `<div class="card">
                <div class="row"><span class="name grow ellipsis">${esc(lane.name)}</span><span class="pill">${esc(lane.kind === "batch" ? "batch" : lane.kind === "interactive" ? "chat" : lane.kind)}</span></div>
                <div class="small" style="margin-top:4px">${esc(lane.sentence)}</div>
                <div class="figures">${figure(String(lane.count), "Requests")}${figure(String(lane.peak), "Most at once")}
                  ${figure(secs(lane.firstTokenMiddle), "First token, middle")}${figure(secs(lane.firstTokenHigh), "Slowest 5%")}</div>
                ${strip}
                <div class="muted small" style="margin-top:6px">${esc(lane.why)}</div></div>`;
        }).join("");
        const slow = (w.slowest || []).map((t) => {
            const whole = Math.max(0.001, t.breakdown.seconds);
            const strip = t.breakdown.parts.map((p) => `<i class="w-${esc(p.key)}" style="flex-grow:${(p.seconds / whole).toFixed(4)}" title="${esc(p.label)}: ${esc(duration(p.seconds))}"></i>`).join("");
            const parts = t.breakdown.parts.map((p) => `<span class="small"><i class="w-${esc(p.key)}" style="display:inline-block;width:8px;height:8px;border-radius:2px;margin-right:4px"></i>${esc(p.label)} ${esc(secs(p.seconds))}</span>`).join(" · ");
            return `<div class="card wait"><div><b>${esc(t.title)}</b></div>
                <div class="wait-strip">${strip}</div><div>${parts}</div>
                <div class="muted small">${esc(t.breakdown.watching + (t.breakdown.missing ? " " + t.breakdown.missing : ""))}</div>
                <a class="small" style="display:inline-block;margin-top:6px" href="#/task/${encodeURIComponent(JSON.stringify(t.link))}">Open the task ›</a></div>`;
        }).join("");
        return `${back}<h1>A Stretch</h1>
            <div class="card"><div>${esc(w.sentence)}</div><div class="muted small" style="margin-top:6px">${esc(w.busy && w.busy.line)}</div></div>
            <h2 style="margin-top:22px">Who shared it</h2><div class="grid">${lanes || `<p class="empty">No requests in this stretch.</p>`}</div>
            ${slow ? `<h2 style="margin-top:22px">Its slowest tasks</h2><div class="stack">${slow}</div>` : ""}
            ${(w.notes || []).map((n) => `<p class="muted small">${esc(n)}</p>`).join("")}
            <p class="muted small" style="margin-top:16px">To send this stretch again to a server with synthetic text, pick it on the Machine Room replay in the app and press Test a Workload Like This. <a href="#/workloads">Workload tests ›</a></p>`;
    },
};

// The workload tests this machine ran: each against the stretch it copied, and the slots question's answer when two
// runs make a pair. Read only.
pages.workloads = {
    paths: () => {
        const runs = pages.workloads.pairs || [];
        return ["/lab/workloads"].concat(runs.map(([a, b]) => `/lab/workload/compare?a=${encodeURIComponent(a)}&b=${encodeURIComponent(b)}`));
    },
    render(bodies) {
        const [list, ...compares] = bodies;
        const back = `<a class="back" href="#/mesh">‹ Mesh</a>`;
        if (!list) return loading();
        const runs = (list.workloads || []).slice().reverse();
        // Pairs of the slots question, newest first: the compare reads them on the next refresh.
        const pairs = [];
        for (const run of runs) {
            if (!run.pair || run.role !== "capped") continue;
            const plain = runs.find((r) => r.pair === run.pair && r.role === "as is");
            if (plain) pairs.push([plain.id, run.id]);
        }
        const known = JSON.stringify(pages.workloads.pairs || []);
        pages.workloads.pairs = pairs.slice(0, 3);
        if (known !== JSON.stringify(pages.workloads.pairs)) setTimeout(show, 0);
        const answers = compares.filter(Boolean).map((c) => `<div class="card finding s2">
            <div class="name">Would fewer slots protect the chats?</div>
            <div class="small" style="margin-top:4px">${esc(c.answer || c.headline)}</div>
            <div class="row small muted" style="margin-top:8px"><span class="grow"></span><span style="width:80px;text-align:right">As is</span><span style="width:110px;text-align:right">Capped</span></div>
            ${(c.rows || []).map((r) => `<div class="row small"><span class="grow">${esc(r.lane)}: ${esc(r.label)}</span>
              <span style="width:80px;text-align:right">${esc(secs(r.a))}</span>
              <span style="width:110px;text-align:right" class="${r.verdict === "better" ? "tone-good" : r.verdict === "worse" ? "tone-bad" : ""}">${esc(secs(r.b))}${r.verdict === "better" || r.verdict === "worse" ? " " + esc(r.verdict) : ""}</span></div>`).join("")}
            ${(c.warnings || []).map((n) => `<div class="muted small tone-warn">${esc(n)}</div>`).join("")}</div>`).join("");
        const cards = runs.map((run) => {
            const caps = Object.entries(run.caps || {}).map(([lane, most]) => `${lane.split("|").pop()} at ${most} at once`).join(", ");
            const fidelity = (run.fidelity || []).map((f) => `<div class="row small"><span class="grow">${esc(f.label)}</span>
                <span style="width:110px;text-align:right">${esc(f.stretch)}</span>
                <span style="width:90px;text-align:right" class="${f.verdict === "off" ? "tone-warn" : ""}">${esc(f.test)}</span></div>`).join("");
            const cannot = ((run.plan && run.plan.cannot) || []).map((n) => `<div class="muted small">${esc(n)}</div>`).join("");
            return `<div class="card">
                <div class="row"><span class="name grow ellipsis">${esc(run.model || run.engine)}</span>
                  ${run.role ? `<span class="pill">${esc(run.role)}</span>` : ""}<span class="pill">${esc(when(run.started))}</span></div>
                <div class="muted small">${esc([run.engine, run.machine || "this machine", caps].filter(Boolean).join(" · "))}</div>
                <div class="small" style="margin-top:6px">${esc(run.sentence)}</div>
                ${run.stopped ? `<div class="small tone-warn">${esc(run.stopped)}</div>` : ""}
                ${fidelity ? `<div class="rows" style="margin-top:10px"><div class="row small muted"><span class="grow">How close it came</span>
                  <span style="width:110px;text-align:right">In the stretch</span><span style="width:90px;text-align:right">In the test</span></div>${fidelity}</div>` : ""}
                ${(run.noisy || []).map((n) => `<div class="small tone-warn">${esc(n)}</div>`).join("")}
                ${cannot ? `<details style="margin-top:8px"><summary class="small">What It Couldn't Reproduce</summary>${cannot}</details>` : ""}</div>`;
        }).join("");
        return `${back}<h1>Workload Tests</h1>
            <p class="sub">Stretches of the replay sent again to a server with synthetic text. Started from the Tuning Lab in the app.</p>
            ${answers ? `<div class="stack">${answers}</div>` : ""}
            <div class="stack" style="margin-top:16px">${cards || `<p class="empty">No workload test yet. Pick a stretch on the Machine Room replay in the app and press Test a Workload Like This.</p>`}</div>`;
    },
};

// Standard runs (`GET /bench`): every run kept on this machine, newest first, and one opened with its figures,
// the middle half of each, what was held the same and its setup. Read only: runs start in the app or with
// `tokenmeter bench run`.
function benchValue(v, unit) {
    if (!num(v)) return "–";
    if (unit === "s") return secs(v);
    if (unit === "tok/s") return (v < 100 ? v.toFixed(1) : Math.round(v).toLocaleString("en-US")) + " tok/s";
    if (unit === "%") return Math.round(v) + "%";
    if (unit === "J") return (v < 1 ? v.toFixed(3) : v < 10 ? v.toFixed(1) : Math.round(v)) + " J";
    if (unit === "W") return Math.round(v) + " W";
    return v.toFixed(1) + " " + unit;
}
function benchSlot(r) { return r.test === "atOnce" ? `atOnce-${r.count || 2}` : r.test; }
function benchFigure(run, slot, key) {
    const result = (run.results || []).find((r) => benchSlot(r) === slot);
    return result ? (result.figures || []).find((f) => f.key === key) : null;
}
function benchOfficial(run) {
    return !run.stopped && !run.anyway && !(run.during || []).length && (run.gate || []).every((c) => c.ok)
        && (run.sizes || []).every((s) => s.fits) && (run.results || []).length > 0 && run.results.every((r) => (r.figures || []).length);
}
function benchStamp(official) { return `<span class="pill" style="background:var(${official ? "--green" : "--amber"});color:#0b111e">${official ? "Standard" : "Unofficial"}</span>`; }

pages.bench = {
    paths: (id) => id ? ["/bench", `/bench/run?id=${encodeURIComponent(id)}`] : ["/bench"],
    render([state, detail], id) {
        if (!state) return loading();
        if (id) return pages.bench.review(state, detail);
        const remote = (state.elsewhere || []).find((m) => m.state && m.state.progress);
        const progress = state.progress || (remote && remote.state.progress);
        const going = progress ? `<div class="card finding s2"><div class="name">Running ${esc(progress.recipe)}: ${esc(progress.model)} on ${esc(progress.engine)}${!state.progress && remote ? ", on " + esc(remote.name) : ""}</div>
            <div class="small muted">${esc(progress.phase === "waiting" ? "Waiting for a quiet machine" : progress.step)} · ${progress.done} of ${progress.total}</div></div>` : "";
        // This machine's runs, then the other members' (read only here; reviewed on their own page).
        const elsewhere = (state.elsewhere || []).filter((m) => m.state)
            .flatMap((m) => (m.state.runs || []).map((run) => Object.assign({}, run, { _machine: m.name, _why: (m.state.unofficial || {})[run.id] || [] })));
        const rows = (state.runs || []).concat(elsewhere).sort((a, b) => new Date(b.started) - new Date(a.started)).map((run) => {
            const reply = (run.results || []).find((r) => r.test === "reply");
            const write = benchFigure(run, "reply", "writeSpeed") || (reply && (reply.figures || []).find((f) => f.key === "writeSpeed"));
            const first = benchFigure(run, "short", "firstToken");
            const best = (run.results || []).flatMap((r) => (r.figures || []).filter((f) => f.key === "throughput").map((f) => ({ f, r })))
                .sort((x, y) => y.f.median - x.f.median)[0];
            const tag = run._machine ? "div" : "a";
            return `<${tag} class="card" ${run._machine ? "" : `href="#/bench/${encodeURIComponent(run.id)}"`} data-figure="${run._machine ? "lab.standardRuns" : "lab.standardRuns:" + esc(run.id)}">
                <div class="row">${benchStamp(run._machine ? run._why.length === 0 : benchOfficial(run))}<span class="name grow ellipsis" style="margin-left:8px">${esc(run.model)}</span><span class="pill">${esc(when(run.started))}</span></div>
                <div class="muted small">${esc([run.engine, run.recipe + " · " + run.recipeHash.slice(0, 4), run._machine ? "on " + run._machine : "",
                    run.ranFrom ? "from " + run.ranFrom : "", run.stopped ? "Stopped part way" : "", run.note || ""].filter(Boolean).join(" · "))}</div>
                <div class="figures">${first ? `<div class="figure"><div class="v" style="font-size:16px">${esc(benchValue(first.median, first.unit))}</div><div class="t">First token</div></div>` : ""}
                  ${write ? `<div class="figure"><div class="v" style="font-size:16px">${esc(benchValue(write.median, write.unit))}</div><div class="t">Writing speed</div></div>` : ""}
                  ${run.recipe.startsWith("saturation-") && best ? `<div class="figure"><div class="v" style="font-size:16px">${esc(benchValue(best.f.median, best.f.unit))}</div><div class="t">Best, ${best.r.count || 2} at once</div></div>` : ""}</div></${tag}>`;
        }).join("");
        return `<a class="back" href="#/mesh">‹ Mesh</a><h1>Standard Runs</h1>
            <p class="sub">The same recipe on any machine, so figures can be set side by side. Started in the app's Tuning Lab or with <code>tokenmeter bench run</code>.</p>
            ${going}<div class="stack" style="margin-top:12px">${rows || `<p class="empty">No standard runs on this machine yet.</p>`}</div>`;
    },
    review(state, detail) {
        const back = `<a class="back" href="#/bench">‹ Standard Runs</a>`;
        if (!detail || !detail.run) return back + loading();
        const run = detail.run;
        const signature = detail.signature === "valid" ? "Signed by this installation" : detail.signature === "changed" ? "Changed since it was signed" : "Not signed";
        const why = (detail.unofficialBecause || []).map((n) => `<div class="small tone-warn">${esc(n)}</div>`).join("");
        const results = (run.results || []).map((result) => {
            const figures = (result.figures || []).map((f) => {
                const middle = (run.middle || {})[`${benchSlot(result)}.${f.key}`];
                const span = Math.max(1e-9, f.high - f.low), at = (v) => Math.max(0, Math.min(100, (v - f.low) / span * 100));
                const bar = `<span style="position:relative;display:inline-block;width:120px;height:10px;vertical-align:middle">
                    <span style="position:absolute;left:0;right:0;top:4px;height:2px;background:var(--line)"></span>
                    ${middle && middle.length === 2 ? `<span style="position:absolute;left:${at(middle[0])}%;width:${Math.max(2, at(middle[1]) - at(middle[0]))}%;top:1px;height:8px;border-radius:2px;background:var(--blue);opacity:.7"></span>` : ""}
                    <span style="position:absolute;left:${at(f.median)}%;top:0;width:2px;height:10px;background:var(--ink)"></span></span>`;
                return `<div class="row small"><span class="grow">${esc(f.title)}</span><span style="width:96px;text-align:right">${esc(benchValue(f.median, f.unit))}</span>
                    <span style="width:132px;text-align:right" title="Lowest ${esc(benchValue(f.low, f.unit))}, highest ${esc(benchValue(f.high, f.unit))}">${bar}</span>
                    <span class="muted" style="width:76px;text-align:right">${f.count} repeats</span></div>`;
            }).join("");
            return `<div class="card"><div class="name">${esc(result.title || result.test)}</div>${result.problem ? `<div class="small tone-warn">${esc(result.problem)}</div>` : ""}<div class="rows">${figures}</div></div>`;
        }).join("");
        const sizes = (run.sizes || []).map((s) => `<div class="row small"><span class="grow">${s.asked.toLocaleString()}-token prompt</span><span>${s.counted == null ? "the engine didn't say how many it counted" : "the model counted " + s.counted.toLocaleString()}${s.fits ? "" : " ⚠"}</span></div>`).join("");
        const gate = (run.gate || []).map((c) => `<div class="small ${c.ok ? "" : "tone-warn"}">${c.ok ? "✓" : "⚠"} ${esc(c.title)}${c.detail ? ": " + esc(c.detail) : ""}</div>`).join("");
        const setup = ((run.fingerprint || {}).facts || []).map((f) => `<div class="row small"><span class="grow muted">${esc(f.title)}</span><span>${esc(f.value)}${f.grade === "stated" ? " (stated)" : ""}</span></div>`).join("");
        return `${back}<h1 class="row">${esc(run.model)}<span class="grow"></span>${shareButton("bench", { run: run.id }, "Export PNG")}</h1>
            <p class="sub">${benchStamp(detail.official)} ${esc([run.engine, run.recipe + " · " + run.recipeHash.slice(0, 4), when(run.started), signature].join(" · "))}</p>
            ${why}${run.saturated ? `<p class="small">${esc(run.saturated)}</p>` : ""}${run.note ? `<p class="small">${esc(run.note)}</p>` : ""}
            <div class="stack" style="margin-top:12px">${results}
              <div class="card"><div class="name">Held the same</div><div class="rows">${sizes}
                <div class="small">Answers ${run.stop === "enforced" ? "held to their length by the engine" : "asked for; short ones left out"}</div></div></div>
              ${gate ? `<div class="card"><div class="name">Before it ran</div>${gate}</div>` : ""}
              <div class="card"><div class="name">Setup</div><div class="rows">${setup}</div></div></div>`;
    },
};

// One session: its tasks, where the time went, the tools it ran and what happened along the way.
pages.session = {
    paths: (id) => [drill.id ? drillPath("/xray/session") : `/xray/session?id=${encodeURIComponent(id)}`],
    render([page]) {
        const back = `<a class="back" href="#/sessions">‹ Sessions</a>`;
        if (!page) return loading();
        const s = page.session || {};
        const tasks = (page.tasks || []).map((t) => `<div class="row small">
            <span class="name" style="width:64px;flex:none">Task ${esc(t.id)}</span>
            <span class="grow muted">${esc(clock(new Date(t.start)))} · ${esc(duration(span(t)))}</span>
            <span>${t.calls} calls · ${esc(tokens(t.output))} written${t.finished ? "" : ` · <span class="tone-warn">unfinished</span>`}</span></div>`).join("");
        // From Agents Live (no task number): the task holding that call.
        if (wantedTrace && wantedTrace.session === s.id && !wantedTrace.task && wantedTrace.at) {
            const at = new Date(wantedTrace.at).getTime();
            let holding = (page.tasks || []).filter((t) => new Date(t.start).getTime() - 1000 <= at && at <= new Date(t.end).getTime() + 2000);
            // A call still running lies past its task's last request: the last task begun before it.
            if (!holding.length) holding = (page.tasks || []).filter((t) => new Date(t.start).getTime() - 1000 <= at);
            if (holding.length) wantedTrace.task = holding[holding.length - 1].id;
        }
        const wanted = (t) => wantedTrace && wantedTrace.session === s.id && wantedTrace.task === t.id;
        const waits = (page.tasks || []).filter((t) => t.breakdown)
            .sort((a, b) => b.breakdown.seconds - a.breakdown.seconds).filter((t, i) => i < 5 || wanted(t)).map((task) => waitBlock(task, s.id)).join("");
        const tools = (page.toolTotals || []).map((t) => `<div class="row small">
            <span class="grow ellipsis">${esc(t.name)}</span><span class="muted">${t.runs} ${t.runs === 1 ? "run" : "runs"} · ${esc(duration(t.seconds))}</span>
            ${t.failed ? `<span class="tone-bad">${t.failed} failed</span>` : ""}</div>`).join("");
        const marks = (page.marks || []).map((m) => `<div class="row small" style="align-items:flex-start">
            <span class="muted" style="width:64px;flex:none">${esc(clock(new Date(m.time)))}</span>
            <span class="grow ${m.kind === "error" ? "tone-bad" : ""}">${esc(m.detail)}</span></div>`).join("");
        const notes = (page.notes || []).map((n) => `<p class="muted small" style="margin:6px 0 0">${esc(n)}</p>`).join("");
        return `${back}<h1>${esc(s.project || s.name || "Session")}</h1>
            <p class="sub">${esc([s.name, page.machine, when(s.start), duration(span(s))].filter(Boolean).join(" · "))}</p>
            <div class="card"><div class="figures" style="margin-top:0">
              ${figure(duration(s.modelSeconds), "Model time")}
              ${figure(duration(s.toolSeconds), "Tool time")}
              ${figure(duration(s.idleSeconds), "Waiting for you")}
              ${figure(tokens(s.prompt), "Tokens read")}
              ${figure(tokens(s.output), "Tokens written")}
              ${figure(num(s.peakContext) ? tokens(s.peakContext) : "–", "Largest context")}
              ${figure(wh(s.energyWh), "Energy")}
            </div>
            <div class="muted small" style="margin-top:10px">${esc((s.models || []).join(", "))}</div></div>
            ${waits ? `<h2 style="margin-top:22px">Where the wait went</h2><p class="muted small" style="margin:0 0 10px">The slowest tasks first. Each second counts once: the model's, else a tool's, else not seen. Tap a part for its evidence.</p><div class="stack">${waits}</div>` : ""}
            ${tasks ? `<h2 style="margin-top:22px">Tasks</h2><div class="card rows">${tasks}</div>` : ""}
            ${drill.id ? replies(page.calls || []) : ""}
            ${tools ? `<h2 style="margin-top:22px">Tools</h2><div class="card rows">${tools}</div>` : ""}
            ${marks ? `<h2 style="margin-top:22px">Along the way</h2><div class="card rows">${marks}</div>` : ""}
            ${notes}`;
    },
};

// MARK: Usage

// Tokens by day and by model over the last two weeks, and what the same tokens would have cost from the cloud.
pages.usage = {
    paths: () => ["/usage", "/costs?range=last30Days", "/spend?hours=24&by=key"],
    render([usage, costs, spend]) {
        if (!usage) return loading();
        const days = usage.days || {};
        const dates = [];
        for (let i = 13; i >= 0; i--) {
            const d = new Date(Date.now() - i * 86400000);
            dates.push(`${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`);
        }
        const total = (day) => (day ? (day.prompt || 0) + (day.output || 0) : 0);
        const most = Math.max(1, ...dates.map((d) => total(days[d])));
        const bars = dates.map((d) => {
            const day = days[d], whole = total(day), written = day ? day.output || 0 : 0;
            const label = new Date(d + "T12:00:00").toLocaleDateString([], { weekday: "narrow" });
            return `<div class="bar" title="${esc(d)}: ${esc(tokens(whole))} tokens">
                <div class="bar-fill" style="height:${(whole / most) * 100}%"><i style="height:${whole ? (written / whole) * 100 : 0}%"></i></div>
                <div class="bar-label">${esc(label)}</div></div>`;
        }).join("");
        const today = days[dates[dates.length - 1]] || {};
        const week = dates.slice(-7).map((d) => days[d]).filter(Boolean);
        const sum = (key) => week.reduce((n, day) => n + (day[key] || 0), 0);
        const models = {};
        for (const day of week) for (const [name, count] of Object.entries(day.models || {})) models[name] = (models[name] || 0) + count;
        const ranked = Object.entries(models).sort((a, b) => b[1] - a[1]);
        const top = Math.max(1, ...ranked.map((m) => m[1]));
        const modelRows = ranked.map(([name, count]) => `<div class="meters" style="grid-template-columns: minmax(0, 40%) 1fr auto; margin-top:0">
            <span class="ellipsis">${esc(name)}</span><span class="meter"><i style="width:${(count / top) * 100}%"></i></span><span>${esc(tokens(count))}</span></div>`).join("");
        let cloud = "";
        if (costs && num(costs.cost) && costs.model) {
            const twins = (costs.twins || []).map((t) => `<div class="row small"><span class="grow ellipsis">${esc(t.local)} <span class="muted">${t.twin ? "as " + esc(t.twin) : "no cloud twin found"}</span></span>
                <span>$${esc(t.cost.toFixed(2))}${t.estimated ? " <span class=\"muted\">est.</span>" : ""}</span></div>`).join("");
            cloud = `<h2 class="row" style="margin-top:26px">The same tokens from the cloud, last 30 days<span class="grow"></span>${shareButton("cloud", { range: "last30Days" })}</h2>
                <div class="card" data-figure="usage.cloud"><div class="figures" style="margin-top:0">
                  ${figure("$" + costs.cost.toFixed(2), `on ${costs.model.name}`, "good")}
                  ${num(costs.twinsCost) ? figure("$" + costs.twinsCost.toFixed(2), "on each model's cloud twin") : ""}
                </div>${twins ? `<div class="rows" style="margin-top:12px">${twins}</div>` : ""}</div>`;
        }
        return `<h1 class="row">Usage<span class="grow"></span>${shareButton("usage", { range: "last7Days" }, "Share")} ${shareButton("week", {}, "Week in Review")} ${shareButton("speed", { range: "last30Days" }, "Share Speed")} ${shareButton("gizmo", {}, "Share Gizmo")}</h1><p class="sub">Tokens on every machine of the mesh${num(usage.streak) && usage.streak > 1 ? ` · ${usage.streak} days in a row` : ""}</p>
            <div class="card"><div class="figures" style="margin-top:0">
              ${figure(tokens(today.output), "Written today", "", "usage.tokens")}
              ${figure(tokens(today.prompt), "Read today", "", "usage.tokens")}
              ${figure(num(today.requests) ? today.requests.toLocaleString() : "–", "Requests today", "", "usage.requests")}
              ${figure(tokens(sum("output")), "Written, 7 days", "", "usage.tokens")}
              ${figure(sum("prompt") ? Math.round((sum("cached") / sum("prompt")) * 100) + "%" : "–", "Read from cache, 7 days", "", "usage.cache")}
            </div>
            <div class="bars" data-figure="usage.chart">${bars}</div>
            <div class="muted small">The last 14 days. The brighter part of a bar is what the models wrote; the rest is what they read.</div></div>
            ${modelRows ? `<h2 style="margin-top:26px">By model, 7 days</h2><div class="card rows" data-figure="usage.models">${modelRows}</div>` : ""}
            ${cloud}
            ${spendCard(spend)}`;
    },
};

// Spend by Key: what each key spent (reported by an engine such as LiteLLM) and would cost at its cloud twin's
// price (calculated), the last 24 hours on the machine the dashboard reads. The two are never added together.
function spendCard(spend) {
    if (!spend || !(spend.rows || []).length) return "";
    // What the cost rules found, each spike with the factors that multiply to it.
    const notices = (spend.notices || []).map((n) => `<div class="card finding ${n.severity === "critical" ? "s3" : ""}" style="margin-top:10px">
        <div class="row"><span class="name grow">${esc(n.title)}</span><span class="sev tone-${n.severity === "critical" ? "bad" : "warn"}">${n.severity === "critical" ? "Critical" : "Warning"}</span></div>
        <div class="small" style="margin-top:4px">${esc(n.text)}</div>
        ${(n.factors || []).length ? `<div class="figures">${n.factors.map((f) => figure(f.factor.toFixed(1) + "×", f.name)).join("")}</div>` : ""}
        ${(n.details || []).length || n.who ? `<div class="muted small" style="margin-top:6px">${esc((n.details || []).concat(n.who ? [n.who] : []).join("; "))}</div>` : ""}
      </div>`).join("");
    const money = (v) => num(v) ? "$" + (v >= 100 ? Math.round(v).toLocaleString() : v.toFixed(2)) : "–";
    const rows = spend.rows.slice(0, 12).map((r) => `<div class="row small">
        <span class="grow ellipsis">${esc(r.name)}${r.key && r.key !== r.name ? ` <span class="muted">${esc(r.key)}</span>` : ""}
          <span class="muted"> · ${esc((r.with || []).slice(0, 2).join(", "))}</span></span>
        <span style="white-space:nowrap">${esc(money(r.spent))}</span>
        <span style="white-space:nowrap;color:var(--blue);min-width:64px;text-align:right">${esc(money(r.wouldCost))}</span></div>`).join("");
    return `<h2 style="margin-top:26px">Spend by key, last 24 hours${spend.machine ? ` on ${esc(spend.machine)}` : ""}</h2>
        <div class="card" data-figure="usage.spend"><div class="figures" style="margin-top:0">
          ${figure(money(spend.spent), "Spent, reported")}
          ${figure(money(spend.wouldCost), "Would cost, calculated", "info")}
        </div>${notices}<div class="rows" style="margin-top:12px">${rows}</div>
        <p class="muted small" style="margin:8px 0 0">${esc(spend.priced || "")} Spent is what an engine such as LiteLLM reported; would cost is the same tokens at the cloud twin's price.</p></div>`;
}

// MARK: Machine Room

// The campus as the apps draw it (Campus and Inside are the KDE app's painters, Linux/kde/ui), live: a tap on a
// building opens its drawer, and Go Inside shows its room.
pages.room = (() => {
    // Work is the campus as it is; Wire is the same campus with what was seen on the network (the service builds both).
    let work = null, wired = null, wireOn = false;
    let scene = null, drawers = [], insides = [], heard = null, leaving = {}, serviceClock = 0, fetchedAt = 0;
    let opened = "", inside = "", clockNow = 0, frame = 0, last = 0, sceneCanvas, labelCanvas, stage, scroller, sized = "";
    const motion = !matchMedia("(prefers-reduced-motion: reduce)").matches;
    const now = () => serviceClock + (Date.now() / 1000 - fetchedAt);
    const room = () => insides.find((r) => r.id === inside) || null;

    // A phone gets the campus as wide as a small window, to swipe across, so its labels stay readable.
    function size() {
        const width = Math.max(scroller.clientWidth, room() ? 0 : 760);
        stage.style.width = width + "px";
        const height = scene ? Math.min(720, Campus.stageHeight(scene, width, 24)) : 320;
        const dpr = window.devicePixelRatio || 1, key = `${width}x${height}x${dpr}`;
        if (key === sized) return false;
        sized = key;
        stage.style.height = height + "px";
        for (const canvas of [sceneCanvas, labelCanvas]) {
            canvas.width = Math.round(width * dpr);
            canvas.height = Math.round(height * dpr);
        }
        return true;
    }
    const view = () => Campus.projection(scene, stage.clientWidth, stage.clientHeight, 24);
    function context(canvas) {
        const c = canvas.getContext("2d"), dpr = window.devicePixelRatio || 1;
        c.setTransform(1, 0, 0, 1, 0, 0);
        c.clearRect(0, 0, canvas.width, canvas.height);
        c.setTransform(dpr, 0, 0, dpr, 0, 0);
        return c;
    }
    function paint() {
        if (!scene) return;
        const c = context(sceneCanvas), w = stage.clientWidth, h = stage.clientHeight;
        // The stage is lit from above and behind, as in the apps.
        const light = c.createRadialGradient(w * 0.6, h * 0.2, 0, w * 0.6, h * 0.2, w * 0.7);
        light.addColorStop(0, "#182139"); light.addColorStop(1, "#101522");
        c.fillStyle = light; c.fillRect(0, 0, w, h);
        const r = room();
        if (r) { Inside.paint(c, r, Inside.projection(w, h, 12), motion ? clockNow : 0, motion ? now() : 0, -1); return; }
        const place = motion && scene.guide ? Campus.guidePlace(scene.guide, clockNow) : null;
        Campus.paint(c, scene, view(), motion ? clockNow : 0, "", opened, leaving,
                     place ? { x: place.x, y: place.y, walking: place.walking, facing: place.facing, speaking: false } : undefined, "scene");
    }
    function paintLabels() {
        const c = context(labelCanvas);
        if (scene && !room()) Campus.paint(c, scene, view(), 0, "", "", {}, undefined, "writing", []);
    }
    function tick(time) {
        frame = requestAnimationFrame(tick);
        const gap = (time - last) / 1000;
        if (gap < 0.04) return;
        last = time;
        clockNow += Math.min(0.25, gap);
        if (size()) paintLabels();
        paint();
    }
    // A parcel for each request the feed says has just finished; what was there when the page opened is history.
    function depart(entries) {
        const first = heard === null;
        heard = heard || {};
        for (const entry of entries) {
            if (heard[entry.id]) continue;
            heard[entry.id] = true;
            if (first || entry.kind !== "requestFinished" || !entry.facility) continue;
            const list = leaving[entry.facility] || [];
            for (let n = 0; n < Math.min(3, entry.count || 1); n++) list.push(clockNow + n * 0.35);
            leaving[entry.facility] = list;
        }
        for (const id in leaving) leaving[id] = leaving[id].filter((at) => clockNow - at < 12);
    }
    function figures() {
        const chips = (scene && scene.totals) || [];
        return chips.map((t) => `<span><b style="color:${t.tone ? Campus.tone(t.tone) : "inherit"}">${esc(t.figure)}</b>${esc(t.text)}</span>`).join("");
    }
    function drawer() {
        const r = room();
        if (r) {
            const station = r.visible && r.stations.length ? r.stations[Inside.focus(r, motion ? clockNow : 0, -1)] : null;
            return `<div class="card"><div class="name">${esc(r.model || r.engine)}</div>
                <div class="small" style="margin-top:6px">${esc((station && station.say) || r.say || "")}</div>
                <div class="muted small" style="margin-top:6px">${esc(r.note || "")}</div></div>`;
        }
        const d = drawers.find((x) => x.id === opened);
        if (!d) return `<p class="muted small">${esc((scene && scene.note) || "")}</p>`;
        const sections = (d.sections || []).map((section) => {
            const rows = (section.rows || []).map((row) => `<div class="row small${drill.id && row.known !== false ? " pinnable" : ""}" style="align-items:flex-start"${drill.id && row.known !== false ? pinAttributes(drillAnchor(d.kind, section.id, row.name), `${row.name}: ${row.text}${d.title ? " (" + d.title + ")" : ""}`) : ""}>
                <span class="muted" style="width:42%;flex:none">${esc(row.name)}</span>
                <span class="grow"><span style="color:${row.tone && row.tone !== "ink" ? Campus.tone(row.tone) : "inherit"}">${esc(row.text)}</span>
                ${row.detail ? `<div class="muted" style="font-size:11.5px">${esc(row.detail)}</div>` : ""}</span></div>`).join("");
            return rows || section.empty ? `<h2 style="margin:16px 0 8px">${esc(section.title)}</h2><div class="rows">${rows || `<p class="muted small">${esc(section.empty)}</p>`}</div>` : "";
        }).join("");
        const goes = insides.some((r) => r.id === d.id);
        return `<div class="card">
            <div class="row"><span class="name grow">${esc(d.title || "")}</span>
              ${goes ? `<button class="chip" data-inside="${esc(d.id)}">Go inside</button>` : ""}
              <button class="chip" data-close>Close</button></div>
            ${d.advice ? `<div class="small tone-warn" style="margin-top:6px">${esc(d.advice)}</div>` : ""}
            ${sections}</div>`;
    }
    function refresh() {
        const r = room();
        document.getElementById("room-head").innerHTML = r
            ? `<button class="chip" data-campus>‹ Campus</button> <span class="name">${esc(r.machine ? `${r.machine} · ` : "")}${esc(r.model || r.engine)}</span>`
            : `${wired ? `<div class="seg" style="margin-bottom:8px">
                 <button class="chip${wireOn ? "" : " on"}" data-wire="0" title="Requests, prompt processing, generation and tool waits">Work</button>
                 <button class="chip${wireOn ? " on" : ""}" data-wire="1" title="Bytes, round trips, jitter and resends Tokenmeter already saw">Wire</button></div>` : ""}
               <div class="tally">${figures()}</div>`;
        document.getElementById("room-drawer").innerHTML = drawer();
        if (drill.id) drill.opened = opened;
    }
    function tap(event) {
        if (!scene || room()) return;
        const box = stage.getBoundingClientRect();
        const x = event.clientX - box.left, y = event.clientY - box.top;
        // A building opens its drawer; a machine's tower or ground opens the machine's.
        const found = Campus.buildingAt(scene, view(), x, y) || Campus.plotAt(scene, view(), x, y);
        opened = found && drawers.some((d) => d.id === found.id) ? found.id : "";
        refresh();
        if (opened) document.getElementById("room-drawer").scrollIntoView({ block: "nearest", behavior: "smooth" });
    }
    function click(event) {
        const target = event.target.closest("button");
        if (!target) return;
        if (target.closest("#drillcard")) return;
        if (target.dataset.inside !== undefined) { inside = target.dataset.inside; opened = ""; window.scrollTo(0, 0); }
        else if (target.dataset.campus !== undefined) inside = "";
        else if (target.dataset.close !== undefined) opened = "";
        else if (target.dataset.wire !== undefined) { wireOn = target.dataset.wire === "1"; scene = wireOn && wired ? wired : work; }
        sized = "";
        refresh();
        paintLabels();
    }
    return {
        paths: () => [drillPath("/room/campus")],
        mount() {
            scene = null; work = null; wired = null; heard = null; leaving = {}; inside = ""; sized = "";
            // A drill's room keeps the drawer that was open when the player moves along its recording.
            opened = drill.id ? drill.opened || "" : "";
            main.innerHTML = `<h1 class="row">Machine Room<span class="grow"></span>${drill.id ? "" : shareButton("room", {})}</h1><p class="sub">${drill.id ? "The drill's machines, as they were recorded." : "Every machine as a plot, every model as a building, live."}</p>
                <div id="room-scrub"></div>
                <div id="room-head"></div>
                <div class="stage-scroll" id="stage-scroll"><div class="stage" id="stage"><canvas></canvas><canvas></canvas></div></div>
                <div id="room-drawer" style="margin-top:14px"></div>`;
            stage = document.getElementById("stage");
            scroller = document.getElementById("stage-scroll");
            [sceneCanvas, labelCanvas] = stage.querySelectorAll("canvas");
            stage.addEventListener("click", tap);
            main.addEventListener("click", click);
            frame = requestAnimationFrame(tick);
        },
        update([answer]) {
            if (!answer || !answer.scene) return;
            const first = !scene;
            work = answer.scene;
            wired = answer.wire || null;
            scene = wireOn && wired ? wired : work;
            drawers = answer.drawers || [];
            insides = answer.insides || [];
            serviceClock = answer.clock || Date.now() / 1000;
            fetchedAt = Date.now() / 1000;
            depart(answer.entries || []);
            if (opened && !drawers.some((d) => d.id === opened)) opened = "";
            if (inside && !room()) inside = "";
            scrubber(answer);
            sized = "";
            size();
            // The campus starts in the middle on a phone.
            if (first) scroller.scrollLeft = (stage.clientWidth - scroller.clientWidth) / 2;
            paintLabels();
            paint();
            refresh();
        },
        unmount() {
            cancelAnimationFrame(frame);
            main.removeEventListener("click", click);
        },
    };
})();

// MARK: Watch live

// The answers streaming through an Engine Proxy on this machine now, piece by piece: ticks only, as the browser
// never gets the text (Linux/LiveRoutes.swift). Watch live is switched on in the Tokenmeter app; the lanes are
// worked out by the KDE app's file (Live, from Linux/kde/ui/LiveWaterfall.js).
pages.live = (() => {
    let state = Live.empty(), asking = null, timer = 0, frame = 0, error = "";
    function lane(l, now) {
        const w = 1000, x = (ms) => Live.x(l, ms, now, w);
        const end = l.endedMs != null ? l.endedMs : now - l.started;
        const first = l.firstMs != null ? l.firstMs : end;
        const left = Math.max(0, x(0));
        const ticks = l.ticks.map((t) => x(t.ms)).map((at, i) => at < 0 || at > w ? "" :
            `<rect x="${at.toFixed(1)}" y="2" width="2.5" height="18" class="tick-${Live.colorKey(l.ticks[i].kind)}"/>`).join("");
        const freezes = l.freezes.map((f) => { const a = Math.max(0, x(f.ms)); return `<rect x="${a.toFixed(1)}" y="23" width="${Math.max(0, x(f.ms + f.length) - a).toFixed(1)}" height="3" class="tick-amber"/>`; }).join("");
        return `<div class="lane${l.endedMs != null ? " ended" : ""}">
            <div class="who"><b class="ellipsis">${esc(l.title)}</b><span class="muted small ellipsis">${esc(l.detail)}</span></div>
            <svg viewBox="0 0 ${w} 26" preserveAspectRatio="none"><rect x="${left.toFixed(1)}" y="10" width="${Math.max(0, x(first) - left).toFixed(1)}" height="6" rx="3" class="tick-wait"/>${freezes}${ticks}</svg>
            <div class="state small"><span class="${l.tone ? "tone-" + l.tone : "muted"}">${esc(l.status)}</span><span class="muted">${esc(l.when)}</span></div></div>`;
    }
    function draw() {
        const now = Date.now();
        const box = document.getElementById("live-lanes");
        if (!box) return;
        const lanes = Live.lanes(state, now);
        document.getElementById("live-switch").textContent = state.on ? "On · " + Live.switchLine(state, now) : "Off";
        box.innerHTML = error ? `<p class="empty">${esc(error)}</p>`
            : !state.on ? `<p class="empty">Watch live is off. Switch it on on the Performance page of the Tokenmeter app on this machine; it is kept in memory only, never saved, and turns itself off after 30 minutes.</p>`
            : lanes.length ? lanes.map((l) => lane(l, now)).join("")
            : `<p class="empty">Nothing is streaming through an Engine Proxy right now. Requests show here as they start.</p>`;
    }
    async function ask() {
        const mine = {};
        asking = mine;
        try {
            const answer = await get(`/live/streams?wait=${state.on ? 20 : 0}${state.seq != null ? "&since=" + state.seq : ""}`);
            if (asking !== mine) return;
            state = Live.merge(state, answer);
            error = "";
        } catch (e) {
            if (asking !== mine) return;
            error = "The service didn't answer.";
        }
        draw();
        timer = setTimeout(ask, state.on && !error ? 0 : 3000);
    }
    function tick() { draw(); frame = setTimeout(tick, 250); }
    return {
        paths: () => ["/status"],
        mount() {
            state = Live.empty(); error = "";
            main.innerHTML = `<a class="back" href="#/monitor">‹ Monitor</a><h1>Watch Live</h1>
                <p class="sub"><span id="live-switch">…</span> · each answer streaming through an Engine Proxy on this machine, one tick per piece (a piece is not a token). The text stays in the app on this machine.</p>
                <div class="card"><div class="legend small"><span><i class="tick-wait"></i>waiting to start</span><span><i class="tick-violet"></i>thinking</span><span><i class="tick-teal"></i>answer</span><span><i class="tick-sky"></i>tool call</span><span><i class="tick-amber"></i>frozen</span></div>
                <div id="live-lanes"></div></div>`;
            ask();
            tick();
        },
        update() {},
        unmount() { asking = null; clearTimeout(timer); clearTimeout(frame); },
    };
})();

// MARK: Gizmo's incident drills

// A drill is a slow agent task recorded on made-up machines (App/Drills.swift). While one is played the Machine
// Room and Sessions read its recording on the /drill/ routes in place of the mesh's, every other page is closed, a
// striped bar says it isn't the player's machines, and Gizmo's card asks where the time went. A figure in a drawer,
// a part of a wait strip or a reply's first token can be pinned as the evidence; then one of three verdicts.
const drill = { id: "", brief: null, started: 0, at: null, pin: null, hints: 0, lookAgain: false, lookedAgain: false,
                reveal: null, folded: false, opened: "" };
const drillPages = ["room", "sessions", "session"];

// The path a page asks for, during a drill its drill twin: /room/campus is /drill/room/campus?drill=…&at=…
function drillPath(path) {
    if (!drill.id) return path;
    const twin = { "/room/campus": "/drill/room/campus", "/xray": "/drill/xray", "/xray/session": "/drill/xray/session", "/xray/trace": "/drill/xray/trace" }[path.split("?")[0]];
    if (!twin) return path;
    return `${twin}?drill=${encodeURIComponent(drill.id)}${twin === "/drill/room/campus" && drill.at ? `&at=${drill.at}` : ""}`;
}

// The name a drawer row is pinned by, as App/Drills.swift names it: "<kind>.<section>.<row in lower case, words
// joined by ->".
function drillAnchor(kind, section, row) {
    const slug = String(row).toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "");
    return `${kind}.${section}.${slug}`;
}

function pinAttributes(anchor, label) {
    const on = drill.pin && drill.pin.anchor === anchor;
    return ` data-anchor="${esc(anchor)}" data-pin-label="${esc(label)}"${on ? ` data-pinned="1"` : ""} title="${on ? "Pinned as your evidence. Click again to unpin." : "Pin as your evidence"}"`;
}

// Each reply of the drill's session: when, how long, and its first token, which can be pinned.
function replies(calls) {
    if (!calls.length) return "";
    const rows = calls.map((c) => {
        const at = clock(new Date(c.start));
        const seconds = (new Date(c.end) - new Date(c.start)) / 1000;
        const first = num(c.firstToken) ? `<span${pinAttributes("call.firstToken", `Reply at ${at}: ${c.firstToken.toFixed(2)} s to the first token`)} class="pinnable">${c.firstToken.toFixed(2)} s to the first token</span>` : "";
        return `<div class="row small"><span class="muted" style="width:64px;flex:none">${esc(at)}</span>
            <span class="grow"${pinAttributes("call.seconds", `Reply at ${at}: ${seconds.toFixed(1)} s`)}>${esc(seconds.toFixed(1))} s · ${esc(tokens(c.output))} written</span>${first}</div>`;
    }).join("");
    return `<h2 style="margin-top:22px">Replies</h2><div class="card rows">${rows}</div>`;
}

// The drill's scrubber above the campus: its recording only, never the present.
function scrubber(answer) {
    const box = document.getElementById("room-scrub");
    if (!box) return;
    const track = answer.timeline, replay = answer.replay;
    if (!drill.id || !track || !replay) { box.innerHTML = ""; return; }
    if (!box.firstChild) {
        box.innerHTML = `<div class="card scrub"><span class="name" id="scrub-label"></span>
            <input type="range" id="scrub" min="${track.from}" max="${track.to}" step="20" aria-label="Move along the drill's recording">
            <div class="muted small">${esc(replay.note || "")}</div></div>`;
        const input = document.getElementById("scrub");
        input.addEventListener("input", () => { document.getElementById("scrub-label").textContent = "Drill " + clock(new Date(input.value * 1000)); });
        input.addEventListener("change", () => { drill.at = Number(input.value); show(); });
    }
    document.getElementById("scrub").value = replay.at;
    document.getElementById("scrub-label").textContent = (replay.label || "").replace(" · ", " ");
}

// The drills there are, to start one.
pages.drills = {
    paths: () => ["/drills"],
    render([answer]) {
        if (!answer) return loading();
        const cards = (answer.drills || []).map((d) => `<div class="card">
            <div class="row"><span class="pill on">Drill ${d.number}</span><span class="name grow">${esc(d.title)}</span></div>
            <div class="small" style="margin-top:8px">${esc(d.summary)}</div>
            <div class="row" style="margin-top:12px"><span class="muted small grow">${esc(d.machines.join(", "))} · made-up machines</span>
              <a class="btn small-btn" data-start="${esc(d.id)}" href="#/drill/${encodeURIComponent(d.id)}">Start</a></div></div>`).join("");
        return `<h1>Incident drills</h1>
            <p class="sub">Gizmo replays a slow agent task on made-up machines and asks where the time went: the model, a tool, or somewhere Tokenmeter couldn't see. Find the figure that proves it, then answer. Nothing of a drill mixes with your machines.</p>
            <div class="grid">${cards || `<p class="empty">No drills here.</p>`}</div>`;
    },
};

async function startDrill(id) {
    let brief = null;
    try { brief = await get(`/drill?drill=${encodeURIComponent(id)}`); } catch (error) { brief = null; }
    if (!brief) { location.replace("#/drills"); return; }
    Object.assign(drill, { id, brief, started: Date.now(), at: null, pin: null, hints: 0, lookAgain: false, lookedAgain: false,
                           reveal: null, folded: false, opened: "" });
    drillChrome();
    // Play It Again on the room starts the room over; from anywhere else, the room opens.
    if (location.hash === "#/room") show(); else location.replace("#/room");
}

function leaveDrill() {
    Object.assign(drill, { id: "", brief: null, pin: null, reveal: null, at: null, opened: "" });
    drillChrome();
    location.hash = "#/drills";
}

function pin(anchor, label) {
    if (!drill.id || drill.reveal) return;
    drill.pin = drill.pin && drill.pin.anchor === anchor ? null : { anchor, label };
    for (const element of document.querySelectorAll("[data-anchor]")) {
        if (element.dataset.anchor === anchor && drill.pin) element.dataset.pinned = "1"; else delete element.dataset.pinned;
    }
    drillCard();
}

async function answerDrill(verdict) {
    const query = `drill=${encodeURIComponent(drill.id)}&verdict=${encodeURIComponent(verdict)}${drill.pin ? `&pin=${encodeURIComponent(drill.pin.anchor)}` : ""}`;
    let reveal = null;
    try { reveal = await get(`/drill/reveal?${query}`); } catch (error) { return; }
    // A wrong verdict gets one "look again" before the answer.
    if (!reveal.right && !drill.lookedAgain) {
        drill.lookAgain = true;
        drill.lookedAgain = true;
    } else {
        drill.reveal = reveal;
        drill.lookAgain = false;
    }
    drillChrome();
}

// The striped bar, the closed pages and Gizmo's card.
function drillChrome() {
    const bar = document.getElementById("drillbar");
    document.body.classList.toggle("drilling", !!drill.id);
    bar.hidden = !drill.id;
    for (const link of nav.querySelectorAll("a[data-page]")) {
        const closed = !!drill.id && !drillPages.includes(link.dataset.page);
        link.classList.toggle("closed", closed);
        if (closed) link.setAttribute("aria-disabled", "true"); else link.removeAttribute("aria-disabled");
    }
    if (drill.id) {
        const b = drill.brief;
        bar.innerHTML = `<b>DRILL</b><span class="grow ellipsis">A sample recording on made-up machines (${esc(b.machines.join(", "))}), not yours · Drill ${b.number}: ${esc(b.title)}</span>
            <span class="drill-clock" id="drill-clock"></span><button class="chip" data-leave>Leave Drill</button>`;
    }
    drillCard();
    tickDrill();
}

function drillCard() {
    const card = document.getElementById("drillcard");
    if (!drill.id) { card.hidden = true; card.innerHTML = ""; return; }
    card.hidden = false;
    const b = drill.brief, r = drill.reveal;
    const head = `<div class="row"><span class="gizmo-face"></span><span class="name grow">Drill ${b.number}: Where did the time go?</span>
        <button class="chip" data-fold title="${drill.folded ? "Show Gizmo's question" : "Fold it away while you look"}">${drill.folded ? "+" : "−"}</button></div>`;
    if (drill.folded) { card.innerHTML = head; return; }
    let body;
    if (!r) {
        const elapsed = (Date.now() - drill.started) / 1000;
        const hints = b.hints.slice(0, drill.hints).map((h) => `<div class="small tone-hint">Hint: ${esc(h)}</div>`).join("");
        const offer = !drill.pin && elapsed >= b.hintAfter && drill.hints < b.hints.length ? `<button class="chip" data-hint>Stuck? A hint</button>` : "";
        body = `<p class="small">${esc(b.question)}</p>
            ${drill.lookAgain ? `<p class="small tone-warn"><b>Not quite. Look again: open the figures around the slow task and ask what it was waiting for.</b></p>` : ""}
            ${hints}${offer}
            <div class="evidence small" id="drill-pinned">${drill.pin ? `Your evidence: ${esc(drill.pin.label)}. Click it again to unpin.`
                : "Pin your evidence: tap a figure in a Machine Room drawer, a part of a task's wait strip, or a reply's first token in Sessions."}</div>
            <div class="muted small" style="margin:10px 0 6px"><b>The time went to…</b></div>
            ${b.verdicts.map((v) => `<button class="btn verdict" data-verdict="${esc(v.key)}">${esc(v.label)}</button>`).join("")}`;
    } else {
        const where = (page) => (page === "room" ? " (Machine Room)" : " (Sessions)");
        body = `<p class="small ${r.right ? "tone-good" : ""}"><b>${esc(r.gizmo)}</b></p>
            <p class="small ${r.pinRight ? "tone-good" : "muted"}">${esc(r.pinNote)}</p>
            <div class="label">What proves it</div>${r.proofs.map((p) => `<div class="small">✓ ${esc(p.label)}${where(p.page)}</div>`).join("")}
            <div class="label">The red herring</div><div class="small muted">${esc(r.herring)}</div>
            <p class="small muted">${esc(r.doctor ? `Live, the Doctor would have said: “${r.doctor}”.` : "Live, the Doctor would have said nothing: it can't see inside this engine.")} ${esc(r.fix)}</p>
            <p class="small tone-hint">${esc(r.lookHere)}</p>
            <div class="row"><button class="chip" data-again>Play It Again</button><button class="btn" data-leave>Leave Drill</button></div>`;
    }
    card.innerHTML = head + body;
}

let drillTimer = null;
function tickDrill() {
    clearInterval(drillTimer);
    if (!drill.id) return;
    let offered = false;
    drillTimer = setInterval(() => {
        const seconds = Math.floor((Date.now() - drill.started) / 1000);
        const clockText = document.getElementById("drill-clock");
        if (clockText) clockText.textContent = `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`;
        // The hint is offered once the player has looked a while with nothing pinned.
        if (!offered && !drill.reveal && seconds >= drill.brief.hintAfter) { offered = true; drillCard(); }
    }, 1000);
}

document.addEventListener("click", (event) => {
    if (!drill.id) return;
    const closed = event.target.closest("nav a.closed");
    if (closed) { event.preventDefault(); return; }
    const pinned = event.target.closest("[data-anchor]");
    if (pinned && !event.target.closest("#drillcard")) {
        event.preventDefault();
        pin(pinned.dataset.anchor, pinned.dataset.pinLabel);
        return;
    }
    const button = event.target.closest("#drillbar button, #drillcard button");
    if (!button) return;
    if (button.dataset.leave !== undefined) leaveDrill();
    else if (button.dataset.fold !== undefined) { drill.folded = !drill.folded; drillCard(); }
    else if (button.dataset.hint !== undefined) { drill.hints += 1; drillCard(); }
    else if (button.dataset.verdict !== undefined) answerDrill(button.dataset.verdict);
    else if (button.dataset.again !== undefined) startDrill(drill.id);
});

function loading() { return `<p class="empty">Reading…</p>`; }

function route() {
    const hash = location.hash.replace(/^#\/?/, "");
    const [name, ...rest] = hash.split("/");
    if (name === "machine" && rest.length) return { page: "machine", arg: decodeURIComponent(rest.join("/")) };
    if (name === "session" && rest.length) return { page: "session", arg: decodeURIComponent(rest.join("/")) };
    if (name === "task" && rest.length) return { page: "task", arg: decodeURIComponent(rest.join("/")) };
    if (name === "stretch" && rest.length) return { page: "stretch", arg: decodeURIComponent(rest.join("/")) };
    if (name === "compare") return { page: "compare", arg: rest.length ? decodeURIComponent(rest.join("/")) : null };
    if (name === "drill" && rest.length) return { page: "drill", arg: decodeURIComponent(rest.join("/")) };
    if (name === "bench") return { page: "bench", arg: rest.length ? decodeURIComponent(rest.join("/")) : null };
    return { page: pages[name] ? name : "mesh", arg: null };
}

function show() {
    if (!who) return;
    const { page, arg } = route();
    if (page === "drill") { startDrill(arg); return; }
    // During a drill only its pages open.
    if (drill.id && !drillPages.includes(page)) { location.replace("#/room"); return; }
    for (const link of nav.querySelectorAll("a[data-page]")) link.classList.toggle("on", link.dataset.page === ({ machine: "mesh", session: "sessions", task: "sessions", tools: "sessions", live: "monitor", stretch: "room", workloads: "mesh", bench: "mesh" }[page] || page));
    if (feed) feed.stop();
    gizmo.open(page);
    const spec = pages[page];
    main.innerHTML = loading();
    window.scrollTo(0, 0);
    // Every page's feed also reads /insights, for the count of what needs attention on the Insights tab. It is
    // sent again only when it changes.
    const paths = spec.paths(arg).concat(["/insights"]);
    const own = (bodies) => { attention(bodies[bodies.length - 1]); return bodies.slice(0, -1); };
    const key = arg ? `${page}/${arg}` : page;
    if (spec.mount) {
        // A page that draws keeps its own elements and is told about each new answer.
        spec.mount(arg);
        feed = new Feed(paths, (bodies) => spec.update(own(bodies)), key);
        const stop = feed.stop.bind(feed);
        feed.stop = () => { stop(); spec.unmount(); };
    } else {
        feed = new Feed(paths, (bodies) => { main.innerHTML = spec.render(own(bodies), arg); }, key);
    }
}

// What needs attention, on every machine: the count on the Insights tab, red when something is urgent.
function attention(insights) {
    const badge = document.getElementById("attention");
    if (!insights) return;
    const open = (insights.open || []).concat(...(insights.fleet || []).map((m) => m.open || []));
    badge.textContent = open.length ? String(open.length) : "";
    badge.hidden = open.length === 0;
    badge.classList.toggle("urgent", open.some((item) => item.priority >= 2));
    document.title = open.length ? `(${open.length}) Tokenmeter` : "Tokenmeter";
}

// MARK: Signing in

function pairCode() {
    const match = location.hash.match(/pair=(\d{6})/);
    return match ? match[1] : "";
}

// An iPhone or iPad showing the page in Safari rather than as a home-screen app.
function inSafariOnIOS() {
    const ios = /iPhone|iPad/.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1);
    return ios && navigator.standalone !== true && !matchMedia("(display-mode: standalone)").matches;
}

function signedOut() {
    who = null;
    if (feed) feed.stop();
    // This device may no longer read the mesh: what it kept goes too.
    kept.forget();
    moving.forget();
    try { localStorage.removeItem("tokenmeter.who"); } catch (error) { /* storage is off */ }
    nav.hidden = true;
    banner.hidden = true;
    document.body.classList.remove("offline");
    main.innerHTML = `<form class="signin card" id="signin">
        <h1>Tokenmeter</h1>
        <p class="sub">Type the code shown under Viewers on a Mesh page (Add a Viewer). This device will see the mesh and change nothing.</p>
        <label for="code">Code</label>
        <input id="code" class="code" inputmode="numeric" autocomplete="one-time-code" maxlength="7" placeholder="000000" value="${esc(pairCode())}">
        <label for="device">This device's name</label>
        <input id="device" maxlength="60" value="${esc(deviceName())}">
        <button class="btn" type="submit">Pair</button>
        <div class="problem" id="problem"></div>
        ${inSafariOnIOS() ? `<p class="muted small tip">For an app on the Home Screen: tap Share, then <b>Add to Home Screen</b>, open Tokenmeter from there and pair in it. It keeps its own sign-in, apart from Safari's.</p>` : ""}
      </form>`;
    const form = document.getElementById("signin");
    form.addEventListener("submit", async (event) => {
        event.preventDefault();
        const button = form.querySelector("button");
        const problem = document.getElementById("problem");
        button.disabled = true;
        problem.textContent = "";
        try {
            const answer = await fetch("/viewer/pair", {
                method: "POST", credentials: "same-origin", headers: { "Content-Type": "application/json" },
                body: JSON.stringify({ code: document.getElementById("code").value.replace(/\D/g, ""), name: document.getElementById("device").value, browser: true }),
            });
            if (!answer.ok) throw new Error((await answer.text()).trim() || "That didn't work.");
            history.replaceState(null, "", "#/mesh");
            await start();
        } catch (error) {
            problem.textContent = error.message === "Failed to fetch" ? "Can't reach Tokenmeter from here." : error.message;
            button.disabled = false;
        }
    });
    if (!pairCode()) document.getElementById("code").focus();
}

// Who this viewer is and where the mesh's machines are, read again every hour with a new pass, so the dashboard
// knows where to move to when its machine stops answering.
async function remember() {
    who = await get("/viewer");
    try { localStorage.setItem("tokenmeter.who", JSON.stringify(who)); } catch (error) { /* storage is off */ }
    await moving.refresh();
}
setInterval(() => { if (who && who.id) remember().catch(() => {}); }, 3600000);

async function start() {
    await moving.arrive();
    try {
        await remember();
    } catch (error) {
        if (error instanceof SignedOut) return signedOut();
        // Paired before and nothing answers: open on what was kept; the page's feed keeps trying.
        let before = null;
        try { before = JSON.parse(localStorage.getItem("tokenmeter.who")); } catch (problem) { /* none kept */ }
        if (before && before.id) {
            who = before;
            nav.hidden = false;
            document.getElementById("nav-foot").textContent = who.name ? `${who.name} · read only` : "";
            show();
            return;
        }
        main.innerHTML = `<div class="signin card"><h1>Tokenmeter</h1><p class="sub">Can't reach Tokenmeter. Is the Tailscale app on, or are you on the same network?</p></div>`;
        setTimeout(start, 5000);
        return;
    }
    // A pairing link opened by a device that is already paired just shows the mesh.
    if (pairCode()) history.replaceState(null, "", "#/mesh");
    nav.hidden = false;
    document.getElementById("nav-foot").textContent = who.name ? `${who.name} · read only` : `On ${who.machine}`;
    show();
}

window.addEventListener("hashchange", () => { if (who) show(); });
// Keeps the dashboard's files for when the mesh can't be reached (web/sw.js). Browsers allow it over HTTPS only.
if ("serviceWorker" in navigator && window.isSecureContext) navigator.serviceWorker.register("sw.js", { scope: "./" }).catch(() => {});
start();

// MARK: Sharing

// The Share sheet: a frozen, redacted card (`GET /share/card`, docs/wiki/Sharing.md) drawn by share.js, with a
// box for each field, the sizes, and what never goes on a card. The picture is saved, copied, or handed to the
// phone's own share sheet; nothing is posted or uploaded from here.
const sharing = { kind: "", params: {}, off: new Set(), on: new Set(), size: "wide", answer: null, format: "png" };

// What a card is saved as: a picture, or for the cards that move (the Machine Room, Gizmo; loop.js) a six-second
// loop as a GIF or, where the browser can make H.264 video, an MP4.
const shareFormats = { png: ["Picture", "image/png"], gif: ["GIF", "image/gif"], mp4: ["Video", "video/mp4"] };

// Cards over a span of days, and the spans the Usage page offers.
const shareRanged = new Set(["speed", "usage", "cloud"]);
const shareRanges = [["all", "All"], ["thisMonth", "This Month"], ["last30Days", "Last 30 Days"], ["last7Days", "Last 7 Days"],
                     ["last3Days", "Last 3 Days"], ["today", "Today"]];

function shareQuery() {
    const q = new URLSearchParams({ kind: sharing.kind, size: sharing.size, ...sharing.params });
    if (sharing.off.size) q.set("off", [...sharing.off].join(","));
    if (sharing.on.size) q.set("on", [...sharing.on].join(","));
    return "/share/card?" + q.toString();
}

function shareButton(kind, params, label) {
    return `<button class="chip share-open" data-share="${esc(kind)}" data-params="${esc(JSON.stringify(params || {}))}" title="Make a picture to share">${esc(label || "Share")}</button>`;
}

// The picture's bytes with the card itself inside it, as a PNG text chunk ("tokenmeter-share"), so a friend's
// Tokenmeter can read the figures back. Only the card goes in: the same fields the picture shows.
const crcTable = (() => {
    const table = new Uint32Array(256);
    for (let n = 0; n < 256; n++) {
        let c = n;
        for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
        table[n] = c >>> 0;
    }
    return table;
})();
function crc32(bytes) {
    let c = 0xffffffff;
    for (const b of bytes) c = crcTable[(c ^ b) & 0xff] ^ (c >>> 8);
    return (c ^ 0xffffffff) >>> 0;
}
function pngWithCard(png, card) {
    const json = JSON.stringify(card).replace(/[\u0080-￿]/g, (ch) => "\\u" + ch.charCodeAt(0).toString(16).padStart(4, "0"));
    const data = new TextEncoder().encode("tokenmeter-share\0" + json);
    const chunk = new Uint8Array(12 + data.length);
    const view = new DataView(chunk.buffer);
    view.setUint32(0, data.length);
    chunk.set([116, 69, 88, 116], 4); // tEXt
    chunk.set(data, 8);
    view.setUint32(8 + data.length, crc32(chunk.subarray(4, 8 + data.length)));
    // After the signature (8) and IHDR (25).
    const out = new Uint8Array(png.length + chunk.length);
    out.set(png.subarray(0, 33), 0);
    out.set(chunk, 33);
    out.set(png.subarray(33), 33 + chunk.length);
    return out;
}

function shareCanvas(scale) {
    const card = sharing.answer && sharing.answer.card;
    if (!card) return null;
    const canvas = document.createElement("canvas");
    const size = Share.logical(card);
    canvas.width = Math.round(size.width * scale);
    canvas.height = Math.round(size.height * scale);
    Share.paint(canvas.getContext("2d"), sharing.answer, scale, 0);
    return canvas;
}

async function shareBlob() {
    if (sharing.format === "gif") return new Blob([Loop.gifOf(Share, sharing.answer)], { type: "image/gif" });
    if (sharing.format === "mp4") {
        const video = await Loop.videoOf(Share, sharing.answer);
        return video ? new Blob([video], { type: "video/mp4" }) : null;
    }
    const canvas = shareCanvas(2);
    if (!canvas) return null;
    const blob = await new Promise((done) => canvas.toBlob(done, "image/png"));
    const bytes = new Uint8Array(await blob.arrayBuffer());
    return new Blob([pngWithCard(bytes, sharing.answer.card)], { type: "image/png" });
}

function shareFileName() {
    const card = sharing.answer.card;
    return `tokenmeter-${card.kind}${card.date ? "-" + card.date.replace(/\s+/g, "-").toLowerCase() : ""}.${sharing.format}`;
}

function shareSheet() {
    let sheet = document.getElementById("sharesheet");
    if (!sheet) {
        sheet = document.createElement("div");
        sheet.id = "sharesheet";
        sheet.className = "sheet-back";
        document.body.appendChild(sheet);
        sheet.addEventListener("click", shareClick);
        sheet.addEventListener("change", (event) => {
            const box = event.target.closest("input[data-field]");
            if (!box) return;
            const id = box.dataset.field;
            if (box.checked) { sharing.off.delete(id); sharing.on.add(id); } else { sharing.on.delete(id); sharing.off.add(id); }
            // Each kind of card remembers its boxes on this device.
            try { localStorage.setItem("tm-share-boxes-" + sharing.kind, JSON.stringify({ off: [...sharing.off], on: [...sharing.on] })); } catch (e) { /* this visit only */ }
            loadShare();
        });
    }
    return sheet;
}

function renderShare(note) {
    const sheet = shareSheet();
    const answer = sharing.answer, card = answer && answer.card;
    const fields = card ? (card.fields || []).map((f) => `<label class="share-field${f.on ? "" : " off"}">
        <input type="checkbox" data-field="${esc(f.id)}"${f.on ? " checked" : ""}> <span class="grow">${esc(f.label)}</span>
        <span class="muted small ellipsis">${esc(f.on ? f.detail : "not shared")}</span></label>`).join("") : "";
    const leaks = card && card.leaks && card.leaks.length;
    const canShare = !!(window.TokenmeterApp || (navigator.canShare && window.File));
    const canCopy = !!(navigator.clipboard && window.ClipboardItem) && sharing.format === "png";
    const formats = card && Loop.moving(card) ? ["png", "gif"].concat(Loop.canVideo() ? ["mp4"] : []) : ["png"];
    if (!formats.includes(sharing.format)) sharing.format = "png";
    const saveLabel = { png: "Save PNG", gif: "Save GIF", mp4: "Save MP4" }[sharing.format];
    sheet.innerHTML = `<div class="sheet" role="dialog" aria-label="Share a snapshot">
        <div class="row"><span class="name grow">Share ${esc(card ? card.title : "")}</span><button class="chip" data-share-close>Close</button></div>
        <div class="share-body">
          <div class="share-preview">${card ? "" : `<p class="empty">${esc(note || "Making the card…")}</p>`}</div>
          <div class="share-side">
            <div class="seg">${["wide", "square", "tall"].map((s) => `<button class="chip${sharing.size === s ? " on" : ""}" data-share-size="${s}">${{ wide: "Wide 16:9", square: "Square", tall: "Tall 4:5" }[s]}</button>`).join("")}</div>
            ${shareRanged.has(sharing.kind) ? `<div class="seg wrap">${shareRanges.map(([id, label]) => `<button class="chip${(sharing.params.range || "last30Days") === id ? " on" : ""}" data-share-range="${id}">${label}</button>`).join("")}</div>` : ""}
            ${formats.length > 1 ? `<div class="seg">${formats.map((f) => `<button class="chip${sharing.format === f ? " on" : ""}" data-share-format="${f}" title="${f === "png" ? "A still picture" : "Six seconds that start over"}">${shareFormats[f][0]}</button>`).join("")}</div>` : ""}
            <div class="lbl">On the card (untick what you don't want to share)</div>
            <div class="share-fields">${fields}</div>
            <div class="never small"><b>Never on a card:</b> ${esc(((card && card.never) || []).join(", ").toLowerCase())}.</div>
            ${card ? (leaks ? `<div class="small tone-bad">Holds ${esc(card.leaks.join(", "))}: this card can't be saved. Untick what holds it.</div>`
                            : `<div class="small" style="color:var(--green)">✓ Checked for your machines' names and addresses: none found.</div>`) : ""}
            ${note && card ? `<div class="small muted">${esc(note)}</div>` : ""}
            <div class="row" style="gap:8px;flex-wrap:wrap;margin-top:auto">
              <button class="chip" data-share-save${!card || leaks ? " disabled" : ""}>${saveLabel}</button>
              ${canCopy ? `<button class="chip" data-share-copy${!card || leaks ? " disabled" : ""}>Copy Image</button>` : ""}
              ${canShare ? `<button class="chip on" data-share-send${!card || leaks ? " disabled" : ""}>Share…</button>` : ""}
              ${window.TokenmeterApp ? "" : `<button class="chip" data-share-page${!card || leaks ? " disabled" : ""} title="One HTML file with the picture and its figures as text, to keep or put on a website. Nothing on it loads or runs.">Save Page</button>`}
            </div>
          </div>
        </div></div>`;
    if (card) {
        const box = sheet.querySelector(".share-preview");
        const size = Share.logical(card), width = Math.min(box.clientWidth || 640, 760);
        const scale = width / size.width, dpr = window.devicePixelRatio || 1;
        const canvas = document.createElement("canvas");
        canvas.style.width = width + "px";
        canvas.style.height = Math.round(size.height * scale) + "px";
        canvas.width = Math.round(size.width * scale * dpr);
        canvas.height = Math.round(size.height * scale * dpr);
        Share.paint(canvas.getContext("2d"), answer, scale * dpr, 0);
        box.appendChild(canvas);
    }
}

async function loadShare() {
    try {
        // Cut to what it shows, so boxes left unticked leave no empty band at the bottom or on the right.
        sharing.answer = Share.shrink(await get(shareQuery()));
        renderShare();
    } catch (error) {
        renderShare(error instanceof SignedOut ? "Sign in again to share." : "This Tokenmeter can't make that card yet.");
    }
}

function openShare(kind, params) {
    Object.assign(sharing, { kind, params: params || {}, off: new Set(), on: new Set(), answer: null, format: "png" });
    try { sharing.size = localStorage.getItem("tm-share-size") || "wide"; } catch (e) { sharing.size = "wide"; }
    try {
        const kept = JSON.parse(localStorage.getItem("tm-share-boxes-" + kind) || "{}");
        sharing.off = new Set(kept.off || []);
        sharing.on = new Set(kept.on || []);
    } catch (e) { /* fresh boxes */ }
    renderShare();
    loadShare();
}

async function shareClick(event) {
    const target = event.target.closest("button");
    if (event.target.id === "sharesheet" || (target && target.dataset.shareClose !== undefined)) {
        document.getElementById("sharesheet").remove();
        return;
    }
    if (!target) return;
    if (target.dataset.shareSize) {
        sharing.size = target.dataset.shareSize;
        try { localStorage.setItem("tm-share-size", sharing.size); } catch (e) { /* kept for this visit only */ }
        loadShare();
        return;
    }
    if (target.dataset.shareFormat) {
        sharing.format = target.dataset.shareFormat;
        renderShare();
        return;
    }
    if (target.dataset.shareRange) {
        sharing.params = { ...sharing.params, range: target.dataset.shareRange };
        loadShare();
        return;
    }
    // The card as a page: the picture inside it, its figures as text, and the card in its head for a friend's Tokenmeter.
    if (target.dataset.sharePage !== undefined) {
        const canvas = shareCanvas(2);
        if (!canvas || !sharing.answer) return;
        const html = Share.page(sharing.answer.card, canvas.toDataURL("image/png"));
        const link = document.createElement("a");
        link.href = URL.createObjectURL(new Blob([html], { type: "text/html" }));
        link.download = shareFileName().replace(/\.[a-z0-9]+$/, ".html");
        link.click();
        setTimeout(() => URL.revokeObjectURL(link.href), 4000);
        return;
    }
    if (sharing.format !== "png") {
        renderShare(sharing.format === "gif" ? "Making the GIF…" : "Making the video…");
        await new Promise((done) => setTimeout(done, 30));
    }
    let blob = null;
    try { blob = await shareBlob(); } catch (e) { blob = null; }
    if (!blob) { renderShare(sharing.format === "png" ? "" : "This browser couldn't make the loop. Save a picture instead."); return; }
    if (sharing.format !== "png") renderShare();
    // In the Android app the page hands the picture to the app (Android/…/SharedPictures.java), which has the
    // share sheet and the Pictures folder a WebView lacks.
    if (window.TokenmeterApp && (target.dataset.shareSave !== undefined || target.dataset.shareSend !== undefined)) {
        const base64 = await new Promise((done) => {
            const reader = new FileReader();
            reader.onload = () => done(String(reader.result).split(",")[1] || "");
            reader.readAsDataURL(blob);
        });
        if (target.dataset.shareSend !== undefined) {
            if (!window.TokenmeterApp.share(base64, shareFileName(), "Share " + sharing.answer.card.title)) renderShare("The picture couldn't be handed over.");
        } else {
            const where = window.TokenmeterApp.save(base64, shareFileName());
            renderShare(where ? "Saved in " + where + "." : "The picture couldn't be saved.");
        }
        return;
    }
    if (target.dataset.shareSave !== undefined) {
        const link = document.createElement("a");
        link.href = URL.createObjectURL(blob);
        link.download = shareFileName();
        link.click();
        setTimeout(() => URL.revokeObjectURL(link.href), 4000);
    } else if (target.dataset.shareCopy !== undefined) {
        try { await navigator.clipboard.write([new ClipboardItem({ "image/png": blob })]); renderShare("Copied. Paste it into a post."); }
        catch (e) { renderShare("This browser didn't let the picture be copied. Save it instead."); }
    } else if (target.dataset.shareSend !== undefined) {
        const file = new File([blob], shareFileName(), { type: shareFormats[sharing.format][1] });
        if (navigator.canShare({ files: [file] })) {
            try { await navigator.share({ files: [file] }); } catch (e) { /* closed without sharing */ }
        } else renderShare("This browser can't hand a picture to other apps. Save it instead.");
    }
}

document.addEventListener("click", (event) => {
    const button = event.target.closest("button.share-open");
    if (!button) return;
    event.preventDefault();
    event.stopPropagation();
    let params = {};
    try { params = JSON.parse(button.dataset.params || "{}"); } catch (e) { params = {}; }
    openShare(button.dataset.share, params);
});

// MARK: Gizmo on the pages

// Gizmo in the corner of the pages (not the Machine Room or a drill), as in the apps: the outfit picked on his page,
// drawn once and again only when it changes. A viewer only reads, so what was already said is remembered in this
// browser, and the presence picked in the app (Chatty, Helpful, Quiet, Off) decides whether he pops up: Helpful
// and Chatty say a note worth knowing the first time this browser sees it, Quiet shows a count on him, Off keeps
// him away. "Show Me" scrolls to the figure and points at it.
//
// On a phone: press and hold a figure and he explains just that one; swipe his bubble aside to close it.
//
// His bubble offers the page's tour (three figures pointed at and explained in turn), kept as taken in this browser.
//
// Explain mode (?, or Explain This Page in his bubble; Esc ends it): he says what the figure under the pointer is,
// or, on a phone, the one tapped (a tap then explains rather than opens). Figures carry data-figure="<id>", the ids
// of App/GizmoGlossary.swift.
const gizmo = {
    pages: ["mesh", "monitor", "insights", "sessions", "usage"],
    page: "",
    answer: null,
    glossary: null,
    note: null,
    index: 0,
    line: "",
    explaining: false,
    touring: false,
    stop: 0,
    spotted: null,
    drawn: "",
    fade: null,
    throttled: false,
    el: null,

    build() {
        if (this.el) return;
        const el = document.createElement("div");
        el.id = "gizmo";
        el.hidden = true;
        el.innerHTML = `<div id="gizmo-bubble" hidden></div>
            <button id="gizmo-body" aria-label="Gizmo: what's worth knowing here"><canvas width="120" height="148"></canvas><b id="gizmo-badge" hidden></b></button>`;
        document.body.appendChild(el);
        const laser = document.createElement("div");
        laser.id = "gizmo-laser";
        laser.hidden = true;
        laser.innerHTML = `<svg><line/><circle r="5"/></svg><div class="ring"></div>`;
        document.body.appendChild(laser);
        this.el = el;
        el.querySelector("#gizmo-body").addEventListener("click", () => this.clicked());
        el.querySelector("#gizmo-bubble").addEventListener("click", (event) => {
            const button = event.target.closest("button[data-gizmo]");
            if (!button) return;
            const act = button.dataset.gizmo;
            if (act === "show" && this.note) this.point(this.note.figure);
            else if (act === "next") this.next();
            else if (act === "explain") this.explain(!this.explaining);
            else if (act === "tour") this.startTour();
            else if (act === "tour-next") this.nextStop();
            else if (act === "tour-skip") this.endTour(false);
            else if (act === "close") this.close();
        });
    },

    seen() {
        try { return JSON.parse(localStorage.getItem("gizmo.seen") || "{}"); } catch (e) { return {}; }
    },
    remember(key) {
        try {
            const seen = this.seen(), day = new Date().toISOString().slice(0, 10);
            seen[key] = day;
            // Only the last 200 notes.
            const keys = Object.keys(seen);
            for (const old of keys.slice(0, Math.max(0, keys.length - 200))) delete seen[old];
            localStorage.setItem("gizmo.seen", JSON.stringify(seen));
        } catch (e) { /* private window: he may say it again */ }
    },

    async open(page) {
        this.build();
        this.touring = false;
        this.explain(false);
        this.close();
        this.page = page;
        if (!this.pages.includes(page) || drill.id) { this.answer = null; this.el.hidden = true; return; }
        let answer = null;
        try { answer = await get(`/gizmo/notes?page=${encodeURIComponent(page)}`); } catch (e) { answer = null; }
        if (this.page !== page) return;
        this.answer = answer;
        this.render();
        if (!answer || !answer.shown || answer.muted || answer.snoozed) return;
        if (answer.presence !== "helpful" && answer.presence !== "chatty") return;
        const seen = this.seen();
        const worth = (answer.notes || []).find((n) => n.weight >= 2 && !seen[n.key]);
        if (worth) {
            this.remember(worth.key);
            // Wait for the page to draw, so Show Me finds the figure.
            setTimeout(() => { if (this.page === page && !this.explaining) this.say(worth); }, 600);
        }
    },

    render() {
        const a = this.answer;
        this.el.hidden = !a || !(a.shown || this.explaining);
        if (!a) return;
        const badge = this.el.querySelector("#gizmo-badge");
        badge.hidden = !(a.presence === "quiet" && a.badge > 0) || this.talking();
        badge.textContent = String(a.badge || "");
        // Drawn only when how he looks changes.
        const look = JSON.stringify([a.stage, a.mood, a.wearing]);
        if (look !== this.drawn && typeof Figure !== "undefined") {
            this.drawn = look;
            const canvas = this.el.querySelector("canvas"), ctx = canvas.getContext("2d");
            ctx.clearRect(0, 0, canvas.width, canvas.height);
            const size = Math.min(canvas.width, canvas.height);
            Figure.draw(ctx, canvas.width / 2, canvas.height / 2 + size * 0.43, size * 0.6,
                        { stage: a.stage || 0, mood: a.mood || "content", wear: a.wearing || [], clock: 0, still: true });
        }
        this.bubble();
    },

    talking() { return this.note !== null || this.line !== "" || this.explaining || this.touring; },
    tour() { return (this.answer && this.answer.tour) || []; },
    toured(page) {
        try { return (JSON.parse(localStorage.getItem("gizmo.toured") || "[]")).includes(page); } catch (e) { return false; }
    },

    bubble() {
        const box = this.el.querySelector("#gizmo-bubble");
        if (!this.talking()) { box.hidden = true; return; }
        const notes = (this.answer && this.answer.notes) || [];
        let head = "Gizmo", body = "", buttons = "";
        if (this.touring) {
            const stop = this.tour()[this.stop];
            head = `Gizmo · Tour <span class="count">${this.stop + 1} of ${this.tour().length}</span>`;
            body = stop ? `<b>${esc(stop.title)}</b><br>${esc(stop.text)}` : "";
            buttons = `<button class="btn primary" data-gizmo="tour-next">${this.stop + 1 < this.tour().length ? "Next" : "Done"}</button><button class="btn" data-gizmo="tour-skip">Skip Tour</button>`;
        } else if (this.explaining) {
            head = "Gizmo · Explaining";
            const e = this.spotted && this.entry(this.spotted.dataset.figure);
            body = e ? `<b>${esc(e.title)}</b><br>${esc(e.what)}${this.nowAbout(this.spotted.dataset.figure).map((t) => `<br><br><b>Right now:</b> ${esc(t)}`).join("")}`
                     : (matchMedia("(hover: hover)").matches ? "Point at any figure on the page and I'll tell you what it is. Esc when you're done."
                                                             : "Tap any figure on the page and I'll tell you what it is.");
            buttons = `<button class="btn primary" data-gizmo="explain">Stop Explaining</button>`;
        } else if (this.note) {
            head = `Gizmo · ${esc((this.answer && this.answer.page) || this.page)}`;
            body = `<b>${esc(this.note.text)}</b>${this.note.flourish ? ` <i>${esc(this.note.flourish)}</i>` : ""}`;
            buttons = (this.note.figure ? `<button class="btn primary" data-gizmo="show">Show Me</button>` : "")
                + (notes.length > 1 ? `<button class="btn" data-gizmo="next">Next</button>` : "")
                + `<button class="btn" data-gizmo="close">×</button>`;
            if (notes.length > 1) head += ` <span class="count">${this.index + 1} of ${notes.length}</span>`;
        } else {
            body = esc(this.line);
            const tour = this.tour().length && !this.toured(this.page) ? `<button class="btn primary" data-gizmo="tour">Take the Tour</button>` : "";
            buttons = `${tour}<button class="btn" data-gizmo="explain">Explain This Page</button><button class="btn" data-gizmo="close">×</button>`;
        }
        box.innerHTML = `<div class="head">${head}</div><div class="says">${body}</div><div class="acts">${buttons}</div>`;
        box.hidden = false;
    },

    say(note) {
        const notes = (this.answer && this.answer.notes) || [];
        this.index = Math.max(0, notes.findIndex((n) => n.key === note.key));
        this.note = note;
        this.line = "";
        this.render();
    },
    next() {
        const notes = (this.answer && this.answer.notes) || [];
        if (notes.length) this.say(notes[(this.index + 1) % notes.length]);
    },
    close() {
        this.note = null;
        this.line = "";
        this.laser(null);
        if (this.el) this.render();
    },
    clicked() {
        if (this.explaining) { this.explain(false); return; }
        if (this.talking()) { this.close(); return; }
        const notes = (this.answer && this.answer.notes) || [];
        if (notes.length) this.say(notes[0]);
        else { this.line = "Nothing new on this page. I can explain what anything on it is."; this.render(); }
    },

    // MARK: Pointing

    find(id) {
        const all = [...main.querySelectorAll("[data-figure]")].filter((e) => e.offsetParent !== null);
        return all.find((e) => e.dataset.figure === id) || all.find((e) => e.dataset.figure.split(":")[0] === id.split(":")[0]) || null;
    },
    point(id) {
        const target = id && this.find(id);
        if (!target) { this.note = null; this.line = "That figure isn't on this page right now."; this.render(); return; }
        target.scrollIntoView({ block: "center", behavior: "instant" });
        this.laser(target);
    },
    // The ring around the figure and the dashed line from his hand: placed once, gone after a few seconds.
    laser(target) {
        const laser = document.getElementById("gizmo-laser");
        if (!laser) return;
        clearTimeout(this.fade);
        if (!target) { laser.hidden = true; return; }
        const r = target.getBoundingClientRect(), body = this.el.querySelector("#gizmo-body").getBoundingClientRect();
        const ring = laser.querySelector(".ring");
        Object.assign(ring.style, { left: `${r.left - 4}px`, top: `${r.top - 4}px`, width: `${r.width + 8}px`, height: `${r.height + 8}px` });
        const hx = body.left + body.width * 0.22, hy = body.top + body.height * 0.5;
        const tx = Math.max(r.left, Math.min(r.right, hx)), ty = Math.max(r.top, Math.min(r.bottom, hy));
        const line = laser.querySelector("line"), dot = laser.querySelector("circle");
        line.setAttribute("x1", hx); line.setAttribute("y1", hy); line.setAttribute("x2", tx); line.setAttribute("y2", ty);
        dot.setAttribute("cx", tx); dot.setAttribute("cy", ty);
        laser.hidden = false;
        if (!this.explaining && !this.touring) this.fade = setTimeout(() => { laser.hidden = true; }, 6000);
    },

    // MARK: Tour

    startTour() {
        if (!this.tour().length) return;
        this.explain(false);
        this.note = null;
        this.line = "";
        this.touring = true;
        this.showStop(0);
    },
    showStop(at) {
        this.stop = at;
        const target = this.find(this.tour()[at].figure);
        if (target) { target.scrollIntoView({ block: "center", behavior: "instant" }); this.laser(target); } else this.laser(null);
        this.render();
    },
    nextStop() {
        if (this.stop + 1 < this.tour().length) this.showStop(this.stop + 1);
        else this.endTour(true);
    },
    // Taken or turned down, it isn't offered again on this page in this browser.
    endTour(taken) {
        try {
            const done = JSON.parse(localStorage.getItem("gizmo.toured") || "[]");
            if (!done.includes(this.page)) done.push(this.page);
            localStorage.setItem("gizmo.toured", JSON.stringify(done));
        } catch (e) { /* private window */ }
        this.touring = false;
        this.laser(null);
        this.line = taken ? "That's the tour. Press ? any time and point at anything else." : "";
        this.render();
    },

    // MARK: Explain mode

    async explain(on) {
        if (on === this.explaining) return;
        if (on && (!this.pages.includes(this.page) || drill.id)) return;
        if (on) this.touring = false;
        this.explaining = on;
        this.spotted = null;
        this.note = null;
        this.line = "";
        this.laser(null);
        document.body.classList.toggle("gizmo-explaining", on);
        if (on && !this.glossary) {
            try { this.glossary = await get("/gizmo/glossary"); } catch (e) { this.glossary = []; }
        }
        if (this.el) this.render();
    },
    entry(id) {
        const base = (id || "").split(":")[0];
        return (this.glossary || []).find((f) => f.id === base) || null;
    },
    nowAbout(id) {
        const base = id.split(":")[0];
        return ((this.answer && this.answer.notes) || []).filter((n) => n.figure && n.figure.split(":")[0] === base).map((n) => n.text);
    },
    // A figure held on a phone: explained on its own, without Explain mode.
    async held(figure) {
        if (!this.glossary) { try { this.glossary = await get("/gizmo/glossary"); } catch (e) { this.glossary = []; } }
        const e = this.entry(figure.dataset.figure);
        if (!e || this.explaining) return;
        this.touring = false;
        this.note = null;
        const now = this.nowAbout(figure.dataset.figure);
        this.line = `${e.title}: ${e.what}` + now.map((t) => ` Right now: ${t}`).join("");
        if (navigator.vibrate) navigator.vibrate(15);
        this.render();
        this.laser(figure);
    },
    look(target) {
        const figure = target && target.closest ? target.closest("#main [data-figure]") : null;
        if (figure === this.spotted) return;
        this.spotted = figure;
        this.laser(figure);
        this.bubble();
    },
};

// A move is looked at once a tenth of a second at most, and only while explaining.
document.addEventListener("pointermove", (event) => {
    if (!gizmo.explaining || event.pointerType === "touch" || gizmo.throttled) return;
    gizmo.throttled = true;
    const target = event.target;
    setTimeout(() => { gizmo.throttled = false; if (gizmo.explaining) gizmo.look(document.elementFromPoint(event.clientX, event.clientY) || target); }, 100);
});
// While explaining, a tap or click on a figure explains it instead of opening it.
document.addEventListener("click", (event) => {
    if (!gizmo.explaining || !event.target.closest("#main")) return;
    const figure = event.target.closest("[data-figure]");
    if (!figure) return;
    event.preventDefault();
    event.stopPropagation();
    gizmo.look(figure);
}, true);
document.addEventListener("keydown", (event) => {
    const typing = event.target.closest && event.target.closest("input, textarea, select, [contenteditable]");
    if (event.key === "?" && !typing && !event.metaKey && !event.ctrlKey) { event.preventDefault(); gizmo.explain(!gizmo.explaining); }
    else if (event.key === "Escape" && gizmo.explaining) gizmo.explain(false);
});
// The page redraws with each new answer: the figure pointed at is found again.
new MutationObserver(() => {
    if (gizmo.explaining && gizmo.spotted && !document.contains(gizmo.spotted)) {
        const again = gizmo.find(gizmo.spotted.dataset.figure);
        gizmo.spotted = again;
        gizmo.laser(again);
    }
}).observe(main, { childList: true });

// Press and hold a figure (half a second, without moving) and Gizmo explains it; the tap that ends the hold does
// nothing else, and the browser's own long-press menu stays away from figures.
(() => {
    let timer = null, start = null, fired = false;
    const cancel = () => { clearTimeout(timer); timer = null; };
    document.addEventListener("touchstart", (event) => {
        fired = false;
        const figure = gizmo.pages.includes(gizmo.page) && !drill.id && event.touches.length === 1 && event.target.closest("#main [data-figure]");
        if (!figure || gizmo.explaining) return;
        start = { x: event.touches[0].clientX, y: event.touches[0].clientY };
        timer = setTimeout(() => { fired = true; timer = null; gizmo.held(figure); }, 500);
    }, { passive: true });
    document.addEventListener("touchmove", (event) => {
        if (timer && start && Math.hypot(event.touches[0].clientX - start.x, event.touches[0].clientY - start.y) > 10) cancel();
    }, { passive: true });
    document.addEventListener("touchend", (event) => {
        cancel();
        if (fired) { event.preventDefault(); fired = false; }
    });
    document.addEventListener("contextmenu", (event) => { if (event.target.closest && event.target.closest("#main [data-figure]")) event.preventDefault(); });
    // Swiping his bubble right (or down) closes it.
    let swipe = null;
    document.addEventListener("touchstart", (event) => {
        swipe = event.target.closest && event.target.closest("#gizmo-bubble") && event.touches.length === 1
            ? { x: event.touches[0].clientX, y: event.touches[0].clientY } : null;
    }, { passive: true });
    document.addEventListener("touchend", (event) => {
        if (!swipe || !event.changedTouches.length) return;
        const dx = event.changedTouches[0].clientX - swipe.x, dy = event.changedTouches[0].clientY - swipe.y;
        swipe = null;
        if (dx > 60 || dy > 60) {
            if (gizmo.explaining) gizmo.explain(false);
            else if (gizmo.touring) gizmo.endTour(false);
            else gizmo.close();
        }
    });
})();
