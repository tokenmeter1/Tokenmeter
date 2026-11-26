// The web dashboard's service worker: keeps the dashboard's own files, so the home-screen app (an iPhone's, or
// any browser's installed app) opens when the mesh can't be reached and shows what it read last (app.js keeps
// that in the browser's storage). Each file is asked of the service first, so an updated service's dashboard is
// what opens next; the kept copy is used only when the service doesn't answer. Nothing outside /view/ is kept:
// the pages' figures go to the network as they would without it. Browsers run it over HTTPS only, such as the
// address `tailscale serve` gives (docs/wiki/Mesh.md).
"use strict";

const SHELF = "tokenmeter-view";
const FILES = ["./", "style.css", "app.js", "campus.js", "inside.js", "live.js", "figure.js", "share.js", "loop.js", "manifest.webmanifest", "icons/icon-180.png", "icons/icon-192.png"];

self.addEventListener("install", (event) => {
    event.waitUntil(caches.open(SHELF).then((shelf) => shelf.addAll(FILES)).then(() => self.skipWaiting()));
});

self.addEventListener("activate", (event) => {
    event.waitUntil(self.clients.claim());
});

self.addEventListener("fetch", (event) => {
    const request = event.request;
    const url = new URL(request.url);
    if (request.method !== "GET" || url.origin !== location.origin || !url.pathname.startsWith("/view/")) return;
    event.respondWith((async () => {
        try {
            const answer = await fetch(request);
            if (answer.ok) {
                const copy = answer.clone();
                caches.open(SHELF).then((shelf) => shelf.put(request, copy)).catch(() => {});
            }
            return answer;
        } catch (error) {
            const kept = await caches.match(request, { ignoreSearch: true });
            if (kept) return kept;
            throw error;
        }
    })());
});
