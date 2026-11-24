#!/bin/bash
# Draws the web dashboard's home-screen icons (web/icons/*.png) from web/icons/icon.svg with the browser Playwright
# drives: 180 px for the iPhone and iPad home screen, 192 and 512 px for the web app manifest. Run it after changing
# the SVG, then scripts/embed-web.sh. Needs Node with Playwright (`npm i -g playwright`, then `npx playwright install chromium`)
# and Python with Pillow, which keeps each PNG small (128 colours) since every service carries them.
set -euo pipefail
cd "$(dirname "$0")/.."
node - "$PWD/web/icons" <<'JS'
const { chromium } = require("playwright");
const fs = require("fs");
(async () => {
    const dir = process.argv[2];
    const svg = fs.readFileSync(`${dir}/icon.svg`, "utf8");
    const browser = await chromium.launch();
    for (const size of [180, 192, 512]) {
        const page = await browser.newPage({ viewport: { width: size, height: size }, deviceScaleFactor: 1 });
        await page.setContent(`<style>html,body{margin:0}svg{display:block;width:${size}px;height:${size}px}</style>${svg}`);
        await page.screenshot({ path: `${dir}/icon-${size}.png`, omitBackground: false });
        await page.close();
    }
    await browser.close();
})();
JS
python3 - web/icons <<'PY'
import sys
from PIL import Image
for size in (180, 192, 512):
    path = f"{sys.argv[1]}/icon-{size}.png"
    Image.open(path).convert("RGB").quantize(colors=128, method=Image.Quantize.MEDIANCUT).save(path, optimize=True)
PY
