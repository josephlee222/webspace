// The web build's network worker: requests and room sockets for the app's
// own threads, which block and so never hear a browser event. It shares the
// app's memory. The app's side is web_channel.hpp: each request or socket has
// a channel, a struct of 32-bit words and two byte rings; the numbers below
// are its fields. What to do comes through one inbox in the same memory. Runs
// apart from the page, so a busy frame delays nothing.
"use strict";

const STATE = 0, RELEASED = 1, CANCEL = 2, SIGNAL = 3, IN_W = 4, IN_R = 5, OUT_W = 6, OUT_R = 7;
const IN_CAP = 8, OUT_CAP = 9, IN_PTR = 10, OUT_PTR = 11, STATUS = 12, TEXT_PTR = 13, TEXT_LEN = 14;
const BODY_PTR = 15, BODY_LEN = 16;
// The inbox: how often it rang, how many slots were written and read, then the
// slots (what to do, on which channel).
const BELL = 0, WRITTEN = 1, READ = 2, SLOTS = 3;
const HTTP_HEAD = 1, HTTP_DONE = 2, HTTP_FAILED = 3;
const WS_CLOSED = 0, WS_OPEN = 2;
const MAX_BUFFERED = 1024;  // bytes the browser may hold back before frames wait here
// The browser sets these itself.
const OWN_HEADERS = /^(user-agent|host|accept-encoding|connection|content-length)$/i;

let memory = null;
let words = null;
let bytes = null;
let inbox = 0;
let slots = 0;
const sockets = new Map();

// The memory can grow, which leaves old views short.
function refresh() {
    if (!words || words.buffer !== memory.buffer) {
        words = new Int32Array(memory.buffer);
        bytes = new Uint8Array(memory.buffer);
    }
}

function get(ch, field) {
    refresh();
    return Atomics.load(words, (ch >>> 2) + field);
}

function set(ch, field, value) {
    refresh();
    Atomics.store(words, (ch >>> 2) + field, value);
}

function wake(ch) {
    refresh();
    Atomics.add(words, (ch >>> 2) + SIGNAL, 1);
    Atomics.notify(words, (ch >>> 2) + SIGNAL);
}

function copy(ptr, len) {
    refresh();
    return bytes.slice(ptr >>> 0, (ptr >>> 0) + len);
}

function nap() {
    return new Promise((done) => setTimeout(done, 2));
}

// Writes into the channel's inward ring, waiting for room. False once the app
// has given the channel up.
async function put(ch, data) {
    const cap = get(ch, IN_CAP);
    const ring = get(ch, IN_PTR) >>> 0;
    let at = 0;
    while (at < data.length) {
        if (get(ch, CANCEL)) return false;
        const w = get(ch, IN_W) >>> 0;
        const room = cap - ((w - (get(ch, IN_R) >>> 0)) >>> 0);
        if (room === 0) {
            await nap();
            continue;
        }
        const from = w % cap;
        const n = Math.min(room, cap - from, data.length - at);
        refresh();
        bytes.set(data.subarray(at, at + n), ring + from);
        at += n;
        set(ch, IN_W, (w + n) | 0);
        wake(ch);
    }
    return !get(ch, CANCEL);
}

function framed(data) {
    const out = new Uint8Array(4 + data.length);
    new DataView(out.buffer).setUint32(0, data.length, true);
    out.set(data, 4);
    return out;
}

// Text: method, url, idle timeout in ms, then a header a line. The answer is
// its headers as one frame, then the body.
async function request(ch) {
    const [method, url, timeout, ...lines] = new TextDecoder().decode(copy(get(ch, TEXT_PTR), get(ch, TEXT_LEN))).split("\n");
    const headers = new Headers();
    const abort = new AbortController();
    let idle = 0;
    const waiting = (on) => {
        clearTimeout(idle);
        if (on) idle = setTimeout(() => abort.abort(), Number(timeout));
    };
    const watch = setInterval(() => { if (get(ch, CANCEL)) abort.abort(); }, 50);
    let end = HTTP_FAILED;
    try {
        for (const line of lines) {
            const colon = line.indexOf(":");
            const name = line.slice(0, colon);
            if (colon > 0 && !OWN_HEADERS.test(name)) headers.append(name, line.slice(colon + 1).trim());
        }
        const body = method === "POST" || method === "PUT" ? copy(get(ch, BODY_PTR), get(ch, BODY_LEN)) : undefined;
        waiting(true);
        // No cookies. The app checks what it keeps in memory itself; what it no
        // longer has, such as on the next visit, the browser may still have.
        const r = await fetch(url, { method, headers, body, signal: abort.signal, credentials: "omit" });
        let status = r.status;
        const out = [];
        // The app checks every hop itself: hand it the redirect the browser has
        // already followed, or the one to another server that wsd names in a
        // header because the browser would not follow it.
        const moved = r.redirected ? r.url : r.headers.get("webspace-location");
        if (moved) {
            status = 302;
            out.push(`location: ${moved}`);
        } else {
            const encoded = r.headers.has("content-encoding");
            r.headers.forEach((value, name) => {
                // The browser has undone any compression, so its length is not the body's.
                if (name !== "content-encoding" && !(encoded && name === "content-length")) out.push(`${name}: ${value}`);
            });
        }
        waiting(false);
        set(ch, STATUS, status);
        if (await put(ch, framed(new TextEncoder().encode(out.join("\n"))))) {
            set(ch, STATE, HTTP_HEAD);
            wake(ch);
            end = HTTP_DONE;
            if (moved) {
                abort.abort();
            } else if (r.body) {
                const reader = r.body.getReader();
                for (;;) {
                    waiting(true);
                    const { done, value } = await reader.read();
                    waiting(false);
                    if (done) break;
                    if (!(await put(ch, value))) {
                        abort.abort();
                        break;
                    }
                }
            }
        }
    } catch (e) {
        end = HTTP_FAILED;
    }
    waiting(false);
    clearInterval(watch);
    set(ch, STATE, end);
    wake(ch);
    set(ch, RELEASED, 1);  // the last touch: the app frees the channel now
}

// Text: url, then a subprotocol a line. Frames go both ways as a length and
// the bytes.
function open(ch) {
    const [url, ...protocols] = new TextDecoder().decode(copy(get(ch, TEXT_PTR), get(ch, TEXT_LEN))).split("\n");
    const s = { ws: null, queue: [], busy: null };
    sockets.set(ch, s);
    const kept = () => sockets.get(ch) === s;  // once closed the channel may be gone
    const state = (value) => {
        if (!kept()) return;
        set(ch, STATE, value);
        wake(ch);
    };
    const drain = async () => {
        while (s.queue.length > 0 && (await put(ch, s.queue[0]))) s.queue.shift();
        s.busy = null;
    };
    try {
        s.ws = new WebSocket(url, protocols);
    } catch (e) {
        state(WS_CLOSED);
        return;
    }
    s.ws.binaryType = "arraybuffer";
    s.ws.onopen = () => state(WS_OPEN);
    s.ws.onmessage = (e) => {
        if (typeof e.data === "string" || !kept()) return;  // the protocol is binary only
        s.queue.push(framed(new Uint8Array(e.data)));
        s.busy = s.busy || drain();
    };
    s.ws.onclose = async () => {
        await s.busy;
        state(WS_CLOSED);
    };
}

// Hands waiting frames to the socket, as long as the network takes them: what
// waits in the ring is what the app counts as unsent. True when some still wait.
function flush(ch, all) {
    const s = sockets.get(ch);
    if (!s || !s.ws || s.ws.readyState === WebSocket.CONNECTING) return false;
    const cap = get(ch, OUT_CAP);
    const ring = get(ch, OUT_PTR) >>> 0;
    const read = (at, n) => {
        const from = (at >>> 0) % cap;
        const first = Math.min(n, cap - from);
        const out = new Uint8Array(n);
        out.set(copy(ring + from, first));
        out.set(copy(ring, n - first), first);
        return out;
    };
    for (;;) {
        const r = get(ch, OUT_R) >>> 0;
        if (r === get(ch, OUT_W) >>> 0) return false;
        const open = s.ws.readyState === WebSocket.OPEN;
        if (open && !all && s.ws.bufferedAmount > MAX_BUFFERED) return true;
        const n = new DataView(read(r, 4).buffer).getUint32(0, true);
        const frame = read((r + 4) >>> 0, n);
        set(ch, OUT_R, (r + 4 + n) | 0);
        if (open) s.ws.send(frame);
    }
}

async function close(ch) {
    const s = sockets.get(ch);
    if (!s) return;
    flush(ch, true);
    sockets.delete(ch);
    if (s.ws) s.ws.close(1000, "bye");
    await s.busy;
    set(ch, RELEASED, 1);
}

const OPS = [request, open, close];

async function run() {
    for (;;) {
        const rung = get(inbox, BELL);
        for (let r = get(inbox, READ); r !== get(inbox, WRITTEN); r = (r + 1) | 0) {
            const slot = SLOTS + 2 * (r % slots);
            const op = get(inbox, slot);
            const ch = get(inbox, slot + 1);
            set(inbox, READ, (r + 1) | 0);
            OPS[op](ch);
        }
        let waiting = false;
        for (const ch of sockets.keys()) waiting = flush(ch, false) || waiting;
        await ring(rung, waiting ? 10 : 1000);
    }
}

// Until the bell rings (or some time has passed). Browsers without
// Atomics.waitAsync look every few milliseconds instead.
function ring(rung, ms) {
    refresh();
    if (!Atomics.waitAsync) return get(inbox, BELL) === rung ? new Promise((done) => setTimeout(done, 5)) : null;
    return Atomics.waitAsync(words, (inbox >>> 2) + BELL, rung, ms).value;
}

onmessage = (e) => {
    ({ memory, inbox, slots } = e.data);
    run();
};
