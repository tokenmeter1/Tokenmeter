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
    constructor(paths, onChange) {
        this.paths = paths;
        this.onChange = onChange;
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
                    this.onChange(this.bodies);
                } else if (answer.status === 204) {
                    connected(true);
                    this.failures = 0;
                } else {
                    throw new Error(String(answer.status));
                }
            } catch (error) {
                if (this.stopped) return;
                this.failures += 1;
                connected(false);
                await new Promise((done) => setTimeout(done, Math.min(30000, 2000 * this.failures)));
            }
        }
    }
}

let lastHeard = null;
function connected(yes) {
    if (yes) {
        lastHeard = new Date();
        banner.hidden = true;
    } else {
        banner.textContent = lastHeard ? `Not connected. Showing what was read at ${clock(lastHeard)}.` : "Can't reach Tokenmeter. Is the Tailscale app on, or are you on the same network?";
        banner.hidden = false;
    }
}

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
                <div class="grid">${cards || `<p class="empty">No machines yet.</p>`}</div>`;
        },
    },

    // Every inference server the mesh watches, with the totals.
    monitor: {
        paths: () => ["/status", "/machines"],
        render([status, machines]) {
            if (!status) return loading();
            const reports = [{ name: status.host, report: status, here: true }]
                .concat(((machines && machines.machines) || []).filter((m) => m.online && m.report).map((m) => ({ name: m.report.host || m.address, report: m.report })));
            let throughput = 0, active = 0, online = 0, total = 0;
            for (const { report } of reports) {
                const t = report.totals || {};
                if (num(t.throughput)) throughput += t.throughput;
                if (num(t.activeRequests)) active += t.activeRequests;
                if (num(t.online)) online += t.online;
                if (num(t.servers)) total += t.servers;
            }
            const sections = reports.map(({ name, report, here }) => {
                const servers = report.servers || [];
                const list = servers.map((s) => `<div class="card">
                    <div class="row"><span class="dot ${statusDot(s.status)}"></span><span class="name grow ellipsis">${esc(s.model || s.engine)}</span><span class="pill">${esc(s.engine)}</span></div>
                    <div class="figures">
                      <div class="figure"><div class="v">${esc(speed(s.generationTPS))}</div><div class="t">Writing</div></div>
                      <div class="figure"><div class="v">${num(s.activeRequests) ? s.activeRequests : "–"}</div><div class="t">Requests now</div></div>
                      <div class="figure"><div class="v">${esc(tokens(s.tokensGenerated))}</div><div class="t">Tokens written</div></div>
                      ${num(s.memoryUsedGB) ? `<div class="figure"><div class="v">${esc(gb(s.memoryUsedGB))}</div><div class="t">Memory</div></div>` : ""}
                    </div>
                    <div class="muted small ellipsis" style="margin-top:8px">${esc(s.processDetail || [s.host, s.port].filter(Boolean).join(":"))}</div>
                  </div>`).join("");
                return `<h2>${esc(name)}${here ? ` <span class="pill">this machine</span>` : ""}</h2>
                    <div class="grid">${list || `<p class="empty">No inference server here.</p>`}</div>`;
            }).join(`<div style="height:22px"></div>`);
            return `<h1>Monitor</h1><p class="sub">${online} of ${total} servers online</p>
                <div class="card" style="margin-bottom:22px"><div class="totals">
                  <div class="figure"><div class="big">${esc(speed(throughput))}</div><div class="t">Writing now, all machines</div></div>
                  <div class="figure"><div class="big">${active}</div><div class="t">Requests now</div></div>
                </div></div>${sections}`;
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
                <div class="muted small" style="margin-top:6px">${esc(f.advice)}</div></div>`).join("");
            const cards = (page.cards || []).map((c) => `<div class="card">
                <div class="name">${esc(c.name)}</div>
                ${c.status ? `<div class="small ${c.status.tone ? "tone-" + esc(c.status.tone) : ""}">${esc(c.status.value)}</div>` : ""}
                <div class="figures">${(c.figures || []).map((f) => `<div class="figure"><div class="v ${f.tone ? "tone-" + esc(f.tone) : ""}" style="font-size:16px">${esc(f.value)}</div><div class="t">${esc(f.title)}</div></div>`).join("")}</div>
              </div>`).join("");
            return `${back}<h1>${esc(page.name)}</h1>
                <p class="sub">${esc([info.chip, info.os].filter(Boolean).join(" · "))}</p>
                <div class="stack">
                  <div class="card">${meters}${figures ? `<div class="figures">${figures}</div>` : ""}</div>
                  ${doctor ? `<h2 style="margin-top:22px">Why it might be slow</h2>${doctor}` : ""}
                  <h2 style="margin-top:22px">Servers</h2>
                  <div class="grid">${engines || `<p class="empty">No inference server on this machine.</p>`}</div>
                  ${cards ? `<h2 style="margin-top:22px">Graphics</h2><div class="grid">${cards}</div>` : ""}
                </div>`;
        },
    },
};

function loading() { return `<p class="empty">Reading…</p>`; }

function route() {
    const hash = location.hash.replace(/^#\/?/, "");
    const [name, ...rest] = hash.split("/");
    if (name === "machine" && rest.length) return { page: "machine", arg: decodeURIComponent(rest.join("/")) };
    return { page: pages[name] ? name : "mesh", arg: null };
}

function show() {
    if (!who) return;
    const { page, arg } = route();
    for (const link of nav.querySelectorAll("a[data-page]")) link.classList.toggle("on", link.dataset.page === (page === "machine" ? "mesh" : page));
    if (feed) feed.stop();
    const spec = pages[page];
    main.innerHTML = loading();
    window.scrollTo(0, 0);
    feed = new Feed(spec.paths(arg), (bodies) => { main.innerHTML = spec.render(bodies); });
}

// MARK: Signing in

function pairCode() {
    const match = location.hash.match(/pair=(\d{6})/);
    return match ? match[1] : "";
}

function signedOut() {
    who = null;
    if (feed) feed.stop();
    nav.hidden = true;
    banner.hidden = true;
    main.innerHTML = `<form class="signin card" id="signin">
        <h1>Tokenmeter</h1>
        <p class="sub">Type the code shown under Viewers on a Mesh page (Add a Viewer). This device will see the mesh and change nothing.</p>
        <label for="code">Code</label>
        <input id="code" class="code" inputmode="numeric" autocomplete="one-time-code" maxlength="7" placeholder="000000" value="${esc(pairCode())}">
        <label for="device">This device's name</label>
        <input id="device" maxlength="60" value="${esc(deviceName())}">
        <button class="btn" type="submit">Pair</button>
        <div class="problem" id="problem"></div>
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

async function start() {
    try {
        who = await get("/viewer");
    } catch (error) {
        if (error instanceof SignedOut) return signedOut();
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
start();
