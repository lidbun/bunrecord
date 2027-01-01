// bunrecord Bridge — quiet interval capture (0.6).
// Photoshop 26.5 requires a short modal scope even for getPixels.
// The scope contains only read-only document inspection and pixel extraction.
// No document duplicate, saveAs, layer writes, clipboard, or network.
const { app, imaging, core } = require("photoshop");
const { entrypoints, storage } = require("uxp");
const fs = storage.localFileSystem;
const protocol = 1;
const tokenKey = "bunrecord.bridge.folder.v1";
const validID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
let folder = null, marker = null, timer = null, inFlight = false, lastID = "";
let lifetime = 0, connectionError = "", lastHeartbeat = 0;
let lastCaptureInfo = "Waiting for a capture request.";

async function readJSON(dir, name) {
    return JSON.parse(await (await dir.getEntry(name)).read());
}
async function writeJSON(dir, name, data) {
    const file = await dir.createFile(name, { overwrite: true });
    await file.write(JSON.stringify(data));
}
async function checkFolder(dir) {
    if (!dir || !dir.isFolder || dir.name !== "bridge-v1") throw Error("Select bunrecord's bridge-v1 folder only.");
    const config = await readJSON(dir, "bridge.json");
    if (config.protocol !== protocol || typeof config.token !== "string" || !validID.test(config.token)) {
        throw Error("Not a valid bunrecord bridge folder. Run the installer first.");
    }
    return config;
}
function alive(req, config) {
    return req && req.protocol === protocol && req.token === config.token &&
        typeof req.id === "string" && validID.test(req.id) &&
        Number.isFinite(req.expires) && req.expires > Date.now() && req.expires < Date.now() + 20000 &&
        (req.startBy === undefined || (Number.isFinite(req.startBy) && req.startBy <= req.expires)) &&
        [1280, 1600, 1920, 2560].includes(req.maxEdge) && typeof req.expected === "string";
}
function isLocalDocument(path) {
    return typeof path === "string" && path.startsWith("/") && /\.(psd|psb)$/i.test(path);
}
function geometry(w, h, maxEdge, bounds, level) {
    const scale = Math.min(1, maxEdge / Math.max(w, h));
    const width = Math.max(1, Math.round(w * scale));
    const height = Math.max(1, Math.round(h * scale));
    // Photoshop reports source bounds in the chosen pyramid level, not screen coordinates.
    if (bounds && (!Number.isFinite(bounds.right) || !Number.isFinite(bounds.bottom))) {
        bounds = { ...bounds, right: bounds.left + bounds.width, bottom: bounds.top + bounds.height };
    }
    if (!bounds || ![bounds.left, bounds.top, bounds.right, bounds.bottom].every(Number.isFinite) ||
        !Number.isInteger(level) || level < 0 || level > 20) throw Error("Unexpected pixel bounds");
    const factor = Math.pow(2, level);
    const left = Math.max(0, Math.min(width, Math.round(bounds.left * factor * width / w)));
    const top = Math.max(0, Math.min(height, Math.round(bounds.top * factor * height / h)));
    const right = Math.max(left, Math.min(width, Math.round(bounds.right * factor * width / w)));
    const bottom = Math.max(top, Math.min(height, Math.round(bounds.bottom * factor * height / h)));
    return { width, height, left, top, right, bottom };
}
async function capture(req, stillCurrent) {
    let outcome = null;
    let phase = "before pixel read";
    try {
        // Filesystem I/O is deliberately outside the Photoshop modal scope.
        if (!(await stillCurrent())) return { kind: "WAIT", message: "CANCELLED" };
        // Only the start deadline is short; results may complete later.
        if (req.startBy !== undefined && Date.now() >= req.startBy) {
            return { kind: "WAIT", message: "CANCELLED", detail: "Quiet capture window expired." };
        }
        const requestedAt = Date.now();
        phase = "enter pixel scope";
        await core.executeAsModal(async (context) => {
            // Do not begin a delayed read if Photoshop was busy or the request expired.
            if (context.isCancelled || Date.now() >= req.expires || (req.startBy !== undefined && Date.now() >= req.startBy) || Date.now() - requestedAt > 100) {
                outcome = { kind: "WAIT", message: "CANCELLED", detail: "Photoshop was busy; skipped delayed capture." };
                return;
            }
            let image = null;
            try {
                phase = "inspect document";
                if (!app.documents.length) { outcome = { kind: "WAIT", message: "NO_DOCUMENT" }; return; }
                const doc = app.activeDocument;
                let path;
                try { path = doc.path; } catch (_) { outcome = { kind: "WAIT", message: "NOT_SAVED" }; return; }
                if (!isLocalDocument(path)) { outcome = { kind: "WAIT", message: "NOT_SAVED" }; return; }
                if (req.expected && path.normalize("NFC") !== req.expected.normalize("NFC")) {
                    outcome = { kind: "WAIT", message: "OTHER_DOCUMENT" }; return;
                }
                const w = Number(doc.width), h = Number(doc.height), id = doc.id;
                if (![w,h].every(x => Number.isFinite(x) && x >= 1)) throw Error("Invalid canvas dimensions");
                const edge = Math.min(req.maxEdge, Math.max(w,h));
                const targetSize = w >= h ? { width: edge } : { height: edge };
                const start = Date.now();
                phase = "getPixels";
                const result = await imaging.getPixels({
                    documentID: id, sourceBounds: { left: 0, top: 0, right: w, bottom: h },
                    targetSize, colorSpace: "RGB", colorProfile: "sRGB IEC61966-2.1", componentSize: 8, applyAlpha: true
                });
                image = result.imageData;
                if (context.isCancelled || Date.now() >= req.expires) {
                    outcome = { kind: "WAIT", message: "CANCELLED" }; return;
                }
                phase = "validate pixel bounds";
                const g = geometry(w, h, req.maxEdge, result.sourceBounds, result.level);
                if (image.components !== 3 || image.componentSize !== 8 || image.width < 1 || image.height < 1 ||
                    image.width > req.maxEdge || image.height > req.maxEdge || g.right <= g.left || g.bottom <= g.top) {
                    throw Error("Invalid RGB pixel buffer: components=" + image.components +
                        ", depth=" + image.componentSize + ", size=" + image.width + "x" + image.height);
                }
                phase = "getData";
                const bytes = new Uint8Array(await image.getData({ chunky: true }));
                if (bytes.byteLength !== image.width * image.height * 3) throw Error("Unexpected pixel data length");
                outcome = { kind: "OK", message: path, ...g, pixelWidth: image.width, pixelHeight: image.height, readMs: Date.now() - start, bytes };
            } finally {
                // Release Photoshop's internal image resource while still in scope.
                if (image) try { image.dispose(); } catch (_) {}
            }
        }, { commandName: "bunrecord pixel read", interactive: true, timeOut: 0.1 });
        // The scope has ended before file writes, encoding, or bridge polling.
        return outcome || { kind: "WAIT", message: "CANCELLED", detail: "No pixel result." };
    } catch (e) {
        if (phase === "enter pixel scope" && e && e.number === 9) {
            return { kind: "WAIT", message: "CANCELLED", detail: "Photoshop busy; no waiting capture." };
        }
        return { kind: "WAIT", message: "PIXELS_UNAVAILABLE", detail: phase + ": " + String(e && e.message || e) };
    }
}
async function poll() {
    if (!folder || inFlight) return;
    const dir = folder, config = marker, life = lifetime;
    inFlight = true;
    try {
        if (Date.now() - lastHeartbeat > 4000) {
            await writeJSON(dir, "ready.json", { protocol, token: config.token, time: Date.now() });
            lastHeartbeat = Date.now();
        }
        let request;
        try { request = await readJSON(dir, "request.json"); } catch (_) { return; }
        if (!alive(request, config) || request.id === lastID) return;
        lastID = request.id;
        const current = async () => {
            if (life !== lifetime || !alive(request, config)) return false;
            try { const r = await readJSON(dir, "request.json"); return r.id === request.id && alive(r, config); }
            catch (_) { return false; }
        };
        let result = await capture(request, current);
        if (!(await current())) return;
        const bytes = result.bytes;
        delete result.bytes;
        if (bytes) {
            const file = await dir.createFile("pixels-" + request.id + ".rgb", { overwrite: true });
            const buffer = bytes.byteOffset === 0 && bytes.byteLength === bytes.buffer.byteLength ?
                bytes.buffer : bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength);
            await file.write(buffer, { format: storage.formats.binary });
            if (!(await current())) { try { await file.delete(); } catch (_) {} return; }
        }
        await writeJSON(dir, "reply-" + request.id + ".json", { protocol, id: request.id, token: config.token, ...result });
        connectionError = result.detail || "";
        lastCaptureInfo = result.kind === "OK" ?
            "Last pixel read: " + result.pixelWidth + " x " + result.pixelHeight + " · " + result.readMs + " ms" :
            "Last request: " + result.message;
    } catch (e) { connectionError = String(e && e.message || e); }
    finally { inFlight = false; }
}
function startPolling() {
    if (!timer) timer = setInterval(() => { poll().catch(() => {}); }, 550);
    poll().catch(() => {});
}
async function restore() {
    const life = ++lifetime;
    try {
        const token = localStorage.getItem(tokenKey);
        if (!token) return;
        const dir = await fs.getEntryForPersistentToken(token);
        const config = await checkFolder(dir);
        if (life !== lifetime) return;
        folder = dir; marker = config; lastHeartbeat = 0; lastID = ""; startPolling();
    } catch (e) { connectionError = String(e && e.message || e); }
}
async function connect() {
    try {
        const dir = await fs.getFolder();
        if (!dir) return;
        const config = await checkFolder(dir);
        const token = await fs.createPersistentToken(dir);
        localStorage.setItem(tokenKey, token);
        lifetime++; folder = dir; marker = config; lastHeartbeat = 0; lastID = "";
        connectionError = "";
        startPolling();
        await core.showAlert("bunrecord connected. You can close this dialog and use bunrecord.\n连接成功，可以继续绘画。");
    } catch (e) { await core.showAlert("bunrecord: " + String(e && e.message || e)); }
}
async function status() {
    await core.showAlert(folder ? "bunrecord Bridge connected (modal-read patch).\n" + lastCaptureInfo + "\n" + (connectionError || "Ready. No artwork is sent over the network.") :
        "bunrecord Bridge not connected. Use Plugins > bunrecord Bridge > Connect to bunrecord.\n" + connectionError);
}
entrypoints.setup({
    plugin: {
        create() { restore().catch(() => {}); },
        destroy() { lifetime++; if (timer) clearInterval(timer); timer = null; folder = null; marker = null; }
    },
    commands: { connect, status }
});
