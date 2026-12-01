// Checks that each of Gizmo's incident drills can be played and solved in the web dashboard (/view/), as a
// player would in a browser: pairs a browser as a viewer, starts each drill, taps every building and machine of
// its Machine Room, opens its session, and checks that every figure the drill rests on (GET /drill/check: the
// ones that prove the answer and the red herrings) is offered to pin. Then it pins a proof, gives the right
// verdict and expects "Solved." A change to the pages that hides a figure fails here.
//
//   node Linux/tests/drill-web.js http://127.0.0.1:7799
//
// Needs Playwright with Chromium (require('playwright')).
const { chromium } = require("playwright");

const base = process.argv[2] || "http://127.0.0.1:7799";

function fail(message) {
    console.error(`FAILED: ${message}`);
    process.exit(1);
}

async function json(path, options) {
    const answer = await fetch(base + path, options);
    if (!answer.ok) fail(`${path}: ${answer.status}`);
    return answer.json();
}

// Every figure offered to pin on the page now.
async function offered(page) {
    return page.$$eval("[data-anchor]", (list) => list.map((e) => e.dataset.anchor));
}

// A point on the stage over each building or machine the room has a drawer for, found with the painter's own
// hit tests, and not under Gizmo's card.
async function spots(page) {
    return page.evaluate(async (path) => {
        const answer = await (await fetch(path, { credentials: "same-origin" })).json();
        const stage = document.getElementById("stage"), box = stage.getBoundingClientRect();
        const view = Campus.projection(answer.scene, stage.clientWidth, stage.clientHeight, 24);
        const wanted = new Set(answer.drawers.map((d) => d.id)), points = {}, found = {};
        for (let y = 4; y < stage.clientHeight; y += 5) {
            for (let x = 4; x < stage.clientWidth; x += 5) {
                const hit = Campus.buildingAt(answer.scene, view, x, y) || Campus.plotAt(answer.scene, view, x, y);
                if (!hit || !wanted.has(hit.id)) continue;
                const top = document.elementFromPoint(box.left + x, box.top + y);
                if (top && top.tagName === "CANVAS") (points[hit.id] = points[hit.id] || []).push({ x: box.left + x, y: box.top + y });
            }
        }
        // The middle one of each, well inside its edges.
        for (const id in points) found[id] = points[id][Math.floor(points[id].length / 2)];
        return { found, wanted: [...wanted] };
    }, `/drill/room/campus?drill=${encodeURIComponent(await page.evaluate(() => drill.id))}`);
}

(async () => {
    const browser = await chromium.launch();
    // bypassCSP: the dashboard's policy (no 'unsafe-eval') would refuse waitForFunction's checks, which Playwright
    // runs as text in the page. The page itself still gets the policy the service sends.
    const page = await browser.newPage({ viewport: { width: 1280, height: 900 }, bypassCSP: true });
    page.on("pageerror", (error) => fail(`the page threw: ${error.message}`));

    // Pair the browser as a viewer with a code shown on this machine.
    const { pairing } = await json("/mesh", { method: "POST", body: JSON.stringify({ viewerCode: true }) });
    await page.goto(`${base}/view/#pair=${pairing.code}`);
    await page.waitForSelector("#signin button, nav:not([hidden])");
    if (await page.$("#signin button")) await page.click("#signin button");
    await page.waitForSelector("nav:not([hidden])");

    const { drills } = await json("/drills");
    if (!drills.length) fail("no drills listed");
    for (const d of drills) {
        await page.goto(`${base}/view/#/drill/${d.id}`);
        await page.waitForSelector("#drillbar:not([hidden])");
        await page.waitForFunction(() => location.hash === "#/room" && document.querySelector("#scrub"));
        if (!(await page.textContent("#drillbar")).includes("not yours")) fail(`${d.id}: the bar doesn't say the machines aren't yours`);
        if (!(await page.$("nav a[data-page=usage].closed"))) fail(`${d.id}: Usage isn't closed during a drill`);
        await page.click("#drillcard [data-fold]");

        // Every drawer of the room, then the drill's session.
        const seen = new Set();
        const { wanted } = await spots(page);
        for (const id of wanted) {
            // Opening a drawer scrolls it into view: back to the top, and find the building again.
            await page.evaluate(() => window.scrollTo(0, 0));
            await page.waitForTimeout(400);
            const { found } = await spots(page);
            if (!found[id]) fail(`${d.id}: ${id} can't be tapped on the campus`);
            await page.mouse.click(found[id].x, found[id].y);
            await page.waitForFunction(() => {
                const card = document.querySelector("#room-drawer .card");
                return card && card.querySelector("[data-anchor]");
            });
            for (const anchor of await offered(page)) seen.add(anchor);
        }
        await page.click("nav a[data-page=sessions]");
        await page.waitForSelector("a.card[href^='#/session/']");
        await page.click("a.card[href^='#/session/']");
        await page.waitForSelector(".wait-strip");
        for (const anchor of await offered(page)) seen.add(anchor);

        const check = await json(`/drill/check?drill=${d.id}`);
        const missing = check.proofs.concat(check.herrings).map((c) => c.anchor).filter((a) => !seen.has(a));
        if (missing.length) fail(`${d.id}: not offered to pin on screen: ${missing.join(", ")}`);

        // Pin a proof from Sessions and give the right verdict: solved.
        const proof = check.proofs.find((c) => c.page === "sessions");
        await page.click("#drillcard [data-fold]");
        await page.click(`[data-anchor="${proof.anchor}"]`);
        if (!(await page.textContent("#drill-pinned")).startsWith("Your evidence")) fail(`${d.id}: pinning didn't show the evidence`);
        const verdict = (await json(`/drill/reveal?drill=${d.id}&verdict=model`)).verdict;
        await page.click(`#drillcard [data-verdict="${verdict}"]`);
        await page.waitForFunction(() => document.querySelector("#drillcard").textContent.includes("What proves it"));
        if (!(await page.textContent("#drillcard")).includes("Solved.")) fail(`${d.id}: the right verdict with a proof pinned isn't solved`);
        await page.click("#drillcard [data-leave]");
        await page.waitForSelector("#drillbar[hidden]", { state: "attached" });
        console.log(`${d.id}: every figure the drill rests on can be pinned in the browser, and it solves`);
    }
    await browser.close();
})().catch((error) => fail(error.message));
