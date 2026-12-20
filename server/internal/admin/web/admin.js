// wsd admin page. Polls the JSON API every few seconds; every change is a
// POST with the X-WSD-Admin header (the server refuses POSTs without it).
"use strict";

const API = "api/";
const POLL_MS = 3000;
const $ = (id) => document.getElementById(id);

async function get(path) {
  const r = await fetch(API + path, { credentials: "same-origin" });
  if (r.status === 403 && path !== "session") location.reload(); // signed out: back to the sign-in page
  if (!r.ok) throw new Error(await r.text());
  return r.json();
}

async function post(path, body) {
  const r = await fetch(API + path, {
    method: "POST",
    credentials: "same-origin",
    headers: { "Content-Type": "application/json", "X-WSD-Admin": "1" },
    body: JSON.stringify(body || {}),
  });
  if (!r.ok) throw new Error(await r.text());
  return r.json();
}

let toastTimer = 0;
function toast(text, isError) {
  const t = $("toast");
  t.textContent = text;
  t.className = isError ? "error" : "";
  t.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { t.hidden = true; }, 3000);
}

function el(tag, attrs, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (k === "onclick") e.addEventListener("click", v);
    else e.setAttribute(k, v);
  }
  for (const k of kids) e.append(k);
  return e;
}

function bytes(n) {
  const u = ["B", "KB", "MB", "GB", "TB"];
  let i = 0;
  while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; }
  return n.toFixed(i ? 1 : 0) + " " + u[i];
}

function duration(s) {
  const d = Math.floor(s / 86400), h = Math.floor(s / 3600) % 24, m = Math.floor(s / 60) % 60;
  if (d) return d + "d " + h + "h";
  if (h) return h + "h " + m + "m";
  return m + "m " + (s % 60) + "s";
}

async function act(fn, done) {
  try {
    const res = await fn();
    const text = typeof done === "function" ? done(res) : done;
    // A change that applies but was not saved ends when wsd restarts.
    toast(res && res.warning ? text + " (not saved: " + res.warning + ")" : text, !!(res && res.warning));
    pollCount = 0; // the next poll lists saved data again
    refresh();
    return true;
  } catch (e) {
    toast(e.message, true);
    return false;
  }
}

function renderStatus(st) {
  $("version").textContent = "v" + st.version + " · " + st.os;
  $("uptime").textContent = duration(st.uptime_seconds);
  $("room-count").textContent = st.rooms;
  $("user-count").textContent = st.users;
  $("heap").textContent = bytes(st.heap_bytes);
  $("report-count").textContent = st.open_reports;
  const body = $("spaces").tBodies[0];
  body.replaceChildren(...st.spaces.map((s) =>
    el("tr", null, el("td", null, s.path), el("td", null, s.dir), el("td", null, s.auth), el("td", null, String(s.max_users)),
      el("td", { class: s.ok && !s.problem ? "muted" : "warn" },
        !s.ok ? "Broken: " + s.problem : s.problem ? s.problem : "OK" + (s.min_app ? " · app " + s.min_app + "+" : "")))));
}

function renderStats(s) {
  $("tick").textContent = s.tick_ms_p95.toFixed(1) + " ms";
  $("tick").title = "median " + s.tick_ms_p50.toFixed(1) + " ms over the last ticks";
  $("rate").textContent = bytes(s.bytes_per_second) + "/s";
  $("rate").title = bytes(s.snapshot_bytes) + " since start";
  $("logic-errors").textContent = s.logic_errors;
}

function renderRooms(rooms) {
  $("rooms-empty").hidden = rooms.length > 0;
  $("rooms").replaceChildren(...rooms.map((r) => {
    const rows = r.users.map((u) => el("tr", null,
      el("td", null, u.name || "(no name)"),
      el("td", { class: "key" }, u.key),
      el("td", { class: "actions" },
        el("button", { type: "button", onclick: () => act(() => post("kick", { space: r.space, instance: r.instance, id: u.id }), "Kicked " + u.name) }, "Kick"),
        el("button", { type: "button", class: "danger", onclick: () => act(() => post("ban", { key: u.key, minutes: 60 }), "Banned " + u.name + " for 1 hour") }, "Ban 1 h"))));
    return el("div", { class: "room" },
      el("h3", null, r.space + " ", el("span", { class: "muted" }, "#" + r.instance + " · " + r.users.length + " users" + (r.logic ? " · logic " + r.logic : ""))),
      el("table", null, el("tbody", null, ...rows)));
  }));
}

function renderBans(bans) {
  $("bans-empty").hidden = bans.length > 0;
  $("bans").tBodies[0].replaceChildren(...bans.map((b) => {
    const until = b.until.startsWith("0001-") ? "no end" : "until " + new Date(b.until).toLocaleString();
    const notes = [until];
    if (b.address) notes.push("address " + b.address);
    if (b.reason) notes.push("“" + b.reason + "”");
    if (b.by && b.by !== "admin") notes.push("by " + b.by);
    return el("tr", null,
      el("td", { class: "key" }, b.key),
      el("td", { class: "muted" }, notes.join(" · ")),
      el("td", { class: "actions" },
        el("button", { type: "button", onclick: () => act(() => post("unban", { key: b.key }), "Ban lifted") }, "Lift")));
  }));
}

// Reports (v0.3): newest first, open ones unless "Show resolved"; each with
// the room's last chat lines, Resolve and a one-day ban of the reported key.
let reportsSeen = -1;

function renderReports(ans) {
  if (!ans.on) {
    $("reports-info").textContent = "Reports are off ([reports] enabled = false in wsd.toml).";
    $("reports-empty").hidden = true;
    $("reports").replaceChildren();
    return;
  }
  const list = ans.reports.filter((r) => $("reports-all").checked || !r.resolved);
  $("reports-empty").hidden = list.length > 0;
  $("reports").replaceChildren(...list.map((r) => {
    const chat = el("details", null, el("summary", { class: "muted small" }, r.chat.length + " chat lines"),
      el("table", { class: "chat" }, el("tbody", null, ...r.chat.map((c) => el("tr", { class: c.key === r.target ? "picked" : "" },
        el("td", { class: "muted small" }, new Date(c.at).toLocaleTimeString()),
        el("td", { class: "name" }, c.name || "(no name)"),
        el("td", null, c.text))))));
    const who = r.target_name || "(left before the report)";
    return el("div", { class: "room" + (r.resolved ? " resolved" : "") },
      el("div", { class: "row head" },
        el("h3", null, who + " ", el("span", { class: "badge" }, r.reason), r.resolved ? el("span", { class: "badge muted" }, "resolved") : ""),
        el("span", { class: "grow" }),
        el("button", { type: "button", onclick: () => act(() => post("reports/resolve", { id: r.id, done: !r.resolved }), r.resolved ? "Opened again" : "Resolved") }, r.resolved ? "Reopen" : "Resolve"),
        el("button", { type: "button", class: "danger", onclick: () => act(() => post("ban", { key: r.target, minutes: 1440 }), "Banned " + who + " for 1 day") }, "Ban 1 day")),
      el("p", { class: "muted small" }, r.space + " #" + r.instance + " · " + new Date(r.at).toLocaleString()),
      r.note ? el("p", null, r.note) : "",
      el("p", { class: "key small" }, "Reported: " + r.target),
      el("p", { class: "key small" }, "By: " + r.reporter),
      chat);
  }));
}

async function refreshReports() {
  renderReports(await get("reports"));
}

$("reports-all").addEventListener("change", () => refreshReports().catch((e) => toast(e.message, true)));

// Saved data (v0.3): spaces by size, one space's room values, player
// search, edits, resets, export and import. Polled less often than rooms:
// listing scans the whole store.
const SAVED_EVERY = 5; // polls
let savedSpace = "";
let savedKey = "";
let savedOpen = false;
let pollCount = 0;

function when(iso) {
  return iso ? new Date(iso).toLocaleString() : "never";
}

function q(params) {
  return new URLSearchParams(params).toString();
}

function renderSaved(ov) {
  const info = $("saved-info");
  $("saved-backup").hidden = !ov.on || ov.spaces.length === 0;
  if (!ov.on) {
    info.textContent = "Saved data is off: set [store] path in wsd.toml.";
    $("saved-empty").hidden = true;
    $("saved-spaces").hidden = true;
    return;
  }
  const st = ov.store;
  const parts = [(st.path || "store") + " · " + bytes(st.bytes)];
  parts.push(st.backup_dir ? "backups in " + st.backup_dir + ", newest " + when(st.last_backup) : "no backup folder ([store] backup_dir)");
  if (st.error) parts.push("error: " + st.error);
  info.textContent = parts.join(" · ");
  $("saved-empty").hidden = ov.spaces.length > 0;
  $("saved-spaces").hidden = ov.spaces.length === 0;
  $("saved-spaces").tBodies[0].replaceChildren(...ov.spaces.map((s) => {
    const name = el("td", null, s.space);
    if (s.open) name.append(el("span", { class: "badge" }, "open"));
    return el("tr", { class: s.space === savedSpace ? "picked" : "" },
      name,
      el("td", { class: "num" }, bytes(s.bytes)),
      el("td", { class: "num" }, String(s.players)),
      el("td", { class: "num" }, String(s.room)),
      el("td", { class: "num" }, String(s.timers)),
      el("td", { class: "actions" }, el("button", { type: "button", onclick: () => openSpace(s.space, s.open) }, "View")));
  }));
  const cur = ov.spaces.find((s) => s.space === savedSpace);
  if (cur) savedOpen = cur.open;
  $("saved-reset-space").disabled = savedOpen;
  $("saved-reset-space").title = savedOpen ? "A room of this space is open" : "";
}

// valueRows makes one editable row per value; save posts it as JSON.
function valueRows(vals, key) {
  return Object.keys(vals).sort().map((name) => {
    const input = el("input", { value: JSON.stringify(vals[name]), "aria-label": name, spellcheck: "false" });
    const save = el("button", { type: "button", onclick: () => {
      let v;
      try { v = JSON.parse(input.value); } catch (e) { toast(name + ": not JSON (" + e.message + ")", true); return; }
      act(() => post("saved/set", { space: savedSpace, key, name, value: v }), "Saved " + name);
    } }, "Save");
    input.addEventListener("keydown", (ev) => { if (ev.key === "Enter") save.click(); });
    return el("tr", null, el("td", { class: "name" }, name), el("td", { class: "value" }, input), el("td", { class: "actions" }, save));
  });
}

async function loadRoomValues() {
  const vals = await get("saved/values?" + q({ space: savedSpace }));
  const rows = valueRows(vals, "");
  $("saved-room-empty").hidden = rows.length > 0;
  $("saved-room").tBodies[0].replaceChildren(...rows);
}

async function searchPlayers() {
  const list = await get("saved/players?" + q({ space: savedSpace, q: $("saved-q").value.trim() }));
  $("saved-players-empty").hidden = list.length > 0;
  $("saved-players").tBodies[0].replaceChildren(...list.map((p) => el("tr", { class: p.key === savedKey ? "picked" : "" },
    el("td", null, p.name || "(no name)", p.online ? el("span", { class: "badge" }, "in a room") : ""),
    el("td", { class: "key" }, p.key),
    el("td", { class: "muted small" }, when(p.seen)),
    el("td", { class: "num" }, bytes(p.bytes)),
    el("td", { class: "actions" }, el("button", { type: "button", onclick: () => openPlayer(p) }, "View")))));
}

async function openPlayer(p) {
  try {
    const vals = await get("saved/values?" + q({ space: savedSpace, key: p.key }));
    savedKey = p.key;
    $("saved-player-title").textContent = (p.name || "(no name)") + " · " + p.key;
    $("saved-player-values").tBodies[0].replaceChildren(...valueRows(vals, p.key));
    $("saved-reset-player").disabled = p.online;
    $("saved-reset-player").title = p.online ? "They are in a room" : "";
    $("saved-player").hidden = false;
    searchPlayers();
  } catch (e) {
    toast(e.message, true);
  }
}

async function openSpace(space, open) {
  savedSpace = space;
  savedKey = "";
  savedOpen = open;
  $("saved-space").textContent = space;
  $("saved-export").href = "api/saved/export?" + q({ space });
  $("saved-reset-space").disabled = open;
  $("saved-player").hidden = true;
  $("saved-q").value = "";
  $("saved-detail").hidden = false;
  try {
    await Promise.all([loadRoomValues(), searchPlayers(), refreshSaved()]);
  } catch (e) {
    toast(e.message, true);
  }
}

async function refreshSaved() {
  renderSaved(await get("saved"));
}

$("saved-close").addEventListener("click", () => {
  savedSpace = "";
  savedKey = "";
  $("saved-detail").hidden = true;
  refreshSaved().catch((e) => toast(e.message, true));
});

$("saved-search").addEventListener("submit", (ev) => {
  ev.preventDefault();
  searchPlayers().catch((e) => toast(e.message, true));
});

$("saved-reset-player").addEventListener("click", () => {
  if (!confirm("Delete everything " + savedSpace + " saved for this player? They start over on their next visit.")) return;
  act(() => post("saved/reset", { space: savedSpace, key: savedKey }), "Player reset").then((ok) => {
    if (ok) { $("saved-player").hidden = true; savedKey = ""; searchPlayers(); }
  });
});

$("saved-reset-space").addEventListener("click", () => {
  if (!confirm("Delete everything " + savedSpace + " saved, for every player? Export it first if you may want it back.")) return;
  act(() => post("saved/reset", { space: savedSpace }), "Space reset").then((ok) => {
    if (ok) { $("saved-detail").hidden = true; savedSpace = ""; }
  });
});

$("saved-import").addEventListener("submit", (ev) => {
  ev.preventDefault();
  const file = $("saved-file").files[0];
  const replace = $("saved-replace").checked;
  if (!file) return;
  if (replace && !confirm("Replace everything " + savedSpace + " saved with " + file.name + "?")) return;
  act(async () => {
    const r = await fetch(API + "saved/import?" + q({ space: savedSpace, replace: replace ? "1" : "0" }), {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json", "X-WSD-Admin": "1" },
      body: file,
    });
    if (!r.ok) throw new Error(await r.text());
    return r.json();
  }, (r) => "Imported " + r.players + " players").then((ok) => {
    if (ok) { $("saved-import").reset(); openSpace(savedSpace, savedOpen); }
  });
});

let polling = false;
async function refresh() {
  if (polling) return;
  polling = true;
  try {
    // Each section loads on its own: one that fails shows its error and
    // the rest still load (0.4.0 R1).
    const [st, rooms, bans, stats] = await Promise.allSettled([get("status"), get("rooms"), get("bans"), get("stats")]);
    const errors = [];
    const show = (res, render) => {
      if (res.status !== "fulfilled") { errors.push(res.reason.message); return; }
      try { render(res.value); } catch (e) { errors.push(e.message); }
    };
    show(st, renderStatus);
    show(rooms, renderRooms);
    show(bans, renderBans);
    show(stats, renderStats);
    const openReports = st.status === "fulfilled" ? st.value.open_reports : reportsSeen;
    const parts = [];
    if (pollCount % SAVED_EVERY === 0 || openReports !== reportsSeen) {
      reportsSeen = openReports;
      parts.push(refreshReports());
    }
    if (pollCount++ % SAVED_EVERY === 0) parts.push(refreshSaved());
    for (const res of await Promise.allSettled(parts)) {
      if (res.status !== "fulfilled") errors.push(res.reason.message);
    }
    if (errors.length) toast(errors[0], true);
  } finally {
    polling = false;
  }
}

$("reload").addEventListener("click", () => act(async () => {
  const r = await post("reload");
  if (r.error) throw new Error(r.error);
}, "Config reloaded"));

$("ban-form").addEventListener("submit", (ev) => {
  ev.preventDefault();
  const key = $("ban-key").value.trim();
  const address = $("ban-address").checked;
  const reason = $("ban-reason").value.trim();
  act(() => post("ban", { key, minutes: Number($("ban-minutes").value), address, reason }), (r) => !address ? "Banned" : r.address ? "Banned, with address " + r.address : "Banned (no address known: they have not joined since wsd started)")
    .then((ok) => { if (ok) { $("ban-key").value = ""; $("ban-reason").value = ""; $("ban-address").checked = false; } });
});

$("broadcast-form").addEventListener("submit", (ev) => {
  ev.preventDefault();
  const text = $("broadcast-text").value.trim();
  act(() => post("broadcast", { text }), (r) => "Sent to " + r.rooms + (r.rooms === 1 ? " room" : " rooms"))
    .then((ok) => { if (ok) $("broadcast-text").value = ""; });
});

$("logout").addEventListener("click", async () => {
  await post("logout").catch(() => {});
  location.reload();
});
get("session").then((s) => { $("logout").hidden = s.local; }).catch(() => {});

refresh();
setInterval(() => { if (!document.hidden) refresh(); }, POLL_MS);
