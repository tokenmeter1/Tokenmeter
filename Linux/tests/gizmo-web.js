// Checks Gizmo on the web dashboard's pages (/view/): he stands in the corner of Monitor, ? starts Explain mode
// and the figure under the pointer is explained, a click on a figure explains it instead of opening it, Esc ends
// it, he stays off the Machine Room, and on a phone he stands above the tab bar.
//
//   node Linux/tests/gizmo-web.js http://127.0.0.1:7798
//
// Needs Playwright with Chromium (require('playwright')).
const { chromium } = require("playwright");

const base = process.argv[2] || "http://127.0.0.1:7798";

function fail(message) {
    console.error(`FAILED: ${message}`);
    process.exit(1);
}

async function pair(page) {
    const answer = await fetch(base + "/mesh", { method: "POST", body: JSON.stringify({ viewerCode: true }) });
    if (!answer.ok) fail(`POST /mesh: ${answer.status}`);
    const { pairing } = await answer.json();
    await page.goto(`${base}/view/#pair=${pairing.code}`);
    await page.waitForSelector("nav:not([hidden])", { timeout: 15000 });
}

async function bubble(page) {
    return page.$eval("#gizmo-bubble", (e) => (e.hidden ? "" : e.textContent));
}

(async () => {
    const browser = await chromium.launch();
    const page = await browser.newPage({ viewport: { width: 1280, height: 900 } });
    page.on("pageerror", (error) => fail(`the page threw: ${error.message}`));
    await pair(page);

    await page.goto(`${base}/view/#/monitor`);
    await page.waitForSelector("#gizmo:not([hidden])", { timeout: 10000 }).catch(() => fail("Gizmo isn't on Monitor"));
    await page.waitForSelector('[data-figure="monitor.throughput"]');
    await page.keyboard.press("?");
    await page.waitForSelector("body.gizmo-explaining", { timeout: 3000 }).catch(() => fail("? didn't start Explain mode"));
    await page.hover('[data-figure="monitor.throughput"]');
    await page.waitForFunction(() => /Total Throughput/.test(document.getElementById("gizmo-bubble").textContent), null, { timeout: 3000 })
        .catch(async () => fail(`the figure under the pointer wasn't explained: ${await bubble(page)}`));
    if (await page.$eval("#gizmo-laser", (e) => e.hidden)) fail("no laser on the figure explained");
    console.log("monitor: ? and the pointer explain Total Throughput");
    await page.keyboard.press("Escape");
    if (await page.evaluate(() => document.body.classList.contains("gizmo-explaining"))) fail("Esc didn't end Explain mode");

    // The tour: offered from his bubble, three stops, then not offered again in this browser.
    await page.click("#gizmo-body");
    await page.click('#gizmo-bubble button[data-gizmo="tour"]').catch(() => fail("no Take the Tour on Monitor"));
    if (!/Servers Online/.test(await bubble(page))) fail(`the tour doesn't start at Servers Online: ${await bubble(page)}`);
    for (let i = 0; i < 3; i++) await page.click('#gizmo-bubble button[data-gizmo="tour-next"]');
    if (!/That's the tour/.test(await bubble(page))) fail(`the tour didn't end: ${await bubble(page)}`);
    if (await page.$('#gizmo-bubble button[data-gizmo="tour"]')) fail("the tour is offered again");
    console.log("monitor: the tour, three stops");
    await page.click('#gizmo-bubble button[data-gizmo="close"]');

    // A click on a figure while explaining explains it and stays on the page.
    await page.goto(`${base}/view/#/sessions`);
    await page.waitForSelector('[data-figure="sessions.list"]');
    await page.click("#gizmo-body");
    const offer = await page.$('#gizmo-bubble button[data-gizmo="explain"]');
    if (offer) await offer.click(); else await page.keyboard.press("?");
    await page.waitForSelector("body.gizmo-explaining");
    await page.click('[data-figure="sessions.list"]');
    await page.waitForFunction(() => /Recent Sessions/.test(document.getElementById("gizmo-bubble").textContent), null, { timeout: 3000 })
        .catch(async () => fail(`a click didn't explain the figure: ${await bubble(page)}`));
    if (!page.url().endsWith("#/sessions")) fail("a click while explaining opened something");
    console.log("sessions: a click explains Recent Sessions");
    await page.keyboard.press("Escape");

    await page.goto(`${base}/view/#/room`);
    await page.waitForTimeout(800);
    if (!(await page.$eval("#gizmo", (e) => e.hidden))) fail("Gizmo stands on the Machine Room");
    console.log("room: no Gizmo");

    // On a phone he stands above the tab bar.
    const phone = await browser.newPage({ viewport: { width: 390, height: 844 }, hasTouch: true, isMobile: true });
    phone.on("pageerror", (error) => fail(`the phone page threw: ${error.message}`));
    await pair(phone);
    await phone.goto(`${base}/view/#/usage`);
    await phone.waitForSelector("#gizmo:not([hidden])", { timeout: 10000 }).catch(() => fail("Gizmo isn't on Usage on a phone"));
    const [dock, bar] = await phone.evaluate(() => [document.getElementById("gizmo").getBoundingClientRect().bottom, document.getElementById("nav").getBoundingClientRect().top]);
    if (dock > bar) fail(`on a phone Gizmo is under the tab bar (${dock} > ${bar})`);
    console.log("phone: above the tab bar");
    // Press and hold a figure: Gizmo explains it.
    const chart = await phone.$('[data-figure="usage.chart"]');
    const box = await chart.boundingBox();
    const cdp = await phone.context().newCDPSession(phone);
    const point = [{ x: box.x + box.width / 2, y: box.y + box.height / 2 }];
    await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: point });
    await phone.waitForTimeout(800);
    await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
    await phone.waitForFunction(() => /Tokens by Day/.test(document.getElementById("gizmo-bubble").textContent), null, { timeout: 3000 })
        .catch(async () => fail(`a press and hold didn't explain the figure: ${await bubble(phone)}`));
    console.log("phone: press and hold explains Tokens by Day");
    if (process.argv[3]) {
        await phone.tap("#gizmo-body");
        await phone.waitForTimeout(300);
        await phone.screenshot({ path: process.argv[3] });
    }
    await browser.close();
    console.log("Gizmo on the web pages: ok");
})().catch((error) => fail(error.message));
