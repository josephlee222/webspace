// Overview (0.4.0 R.14): health, stat tiles, busiest rooms, broadcast with
// presets, recent actions.

import { act, get, post } from "./api.js";
import { bytes, card, duration, el, empty, failed, loading, ms, plural, table, timeOf } from "./ui.js";

const PRESETS = [
  { label: "Restarting in 5 minutes", text: "Restarting in 5 minutes for an update. Your progress is saved." },
  { label: "Back in a moment", text: "Back in a moment: the server restarts now." },
  { label: "Be kind in chat", text: "Be kind in chat, please. Moderators are around." },
];
const BUSIEST = 5;

let root, view = {}, draft = "";

function tile(label, value, sub, cls, tileCls) {
  return el("div", { class: "tile " + (tileCls || "") }, el("span", { class: "tile-label" }, label),
    el("span", { class: "tile-value " + (cls || "") }, value), el("span", { class: "tile-sub" }, sub));
}

function dot(state) {
  return el("span", { class: "dot " + state, "aria-hidden": "true" });
}

export default {
  id: "overview",
  title: "Overview",
  icon: "overview",

  mount(r, app) {
    root = r;
    const reload = el("button", { type: "button", class: "desktop-only", onclick: () => app.reloadConfig() }, "Reload config…");
    view.pill = el("span", { class: "health-pill" }, dot(""), el("span", null, "…"));
    view.up = el("span", { class: "muted" });
    view.tiles = el("div", { class: "tiles" });
    view.rooms = el("div");
    view.health = el("ul", { class: "checks" });
    view.actions = el("div");
    const text = el("textarea", { id: "broadcast-text", rows: 3, maxlength: 500, "aria-label": "Message to every room", placeholder: "A line every room sees in chat" });
    text.addEventListener("input", () => { draft = text.value; sendLabel(app); });
    view.text = text;
    view.send = el("button", { type: "submit", class: "primary" });
    const chips = el("div", { class: "chips" }, ...PRESETS.map((p) =>
      el("button", { type: "button", class: "chip-button", onclick: () => { text.value = draft = p.text; sendLabel(app); text.focus(); } }, p.label)));
    const form = el("form", { class: "broadcast" }, text, chips, el("div", { class: "end" }, view.send));
    form.addEventListener("submit", async (ev) => {
      ev.preventDefault();
      const t = text.value.trim();
      if (!t) return;
      const n = app.people();
      const r = await act(() => post("broadcast", { text: t }), "Broadcast sent to " + plural(n, "person", "people"));
      if (r) { text.value = draft = ""; sendLabel(app); app.refresh(); }
    });
    root.append(
      el("header", { class: "page-head" }, el("h1", null, "Overview"), view.pill, view.up, el("span", { class: "grow" }), reload),
      view.tiles,
      el("div", { class: "overview-grid" },
        el("div", { class: "col" }, card("Busiest rooms", view.rooms), card("Health checks", view.health)),
        el("div", { class: "col" },
          card("Broadcast to every room", el("p", { class: "muted small card-sub" }, "Shows as a server line in chat, in all spaces"), form),
          card("Recent actions", view.actions))));
    // On phones the cards line up as the mockup has them: health first.
    const [rooms, health, broadcast, actions] = root.querySelectorAll(".overview-grid .card");
    rooms.dataset.order = 3; health.dataset.order = 1; broadcast.dataset.order = 2; actions.dataset.order = 4;
    view.rooms.append(loading());
    sendLabel(app);
  },

  fail(err, retry) {
    view.tiles.replaceChildren(failed("The overview", err, retry));
  },

  async refresh(app) {
    const [stats, actions] = await Promise.all([get("stats"), get("actions")]);
    const st = app.status;
    if (!st) return;
    const healthy = !st.health || st.health.ok;
    const broken = st.spaces.filter((s) => !s.ok);
    const problems = broken.length + (healthy ? 0 : 1);
    view.pill.className = "health-pill " + (problems ? "bad" : "good");
    view.pill.lastChild.textContent = problems ? plural(problems, "problem") : "Healthy";
    view.up.textContent = "Up " + duration(st.uptime_seconds) + " · updates every 3 s";

    const spacesWithRooms = new Set(app.rooms.map((r) => r.space)).size;
    const budget = st.tick_budget_ms || 50;
    const tickCls = stats.tick_ms_p95 > budget ? "danger-text" : stats.tick_ms_p95 > budget / 2 ? "warn-text" : "";
    view.tiles.replaceChildren(
      tile("Players now", String(stats.players), el("span", { class: "good-text" }, "peak today " + Math.max(st.peak_today, stats.players))),
      tile("Rooms open", String(stats.rooms), "in " + plural(spacesWithRooms, "space")),
      tile("Tick time p95", ms(stats.tick_ms_p95), "budget " + ms(budget), tickCls),
      tile("Bandwidth out", bytes(stats.bytes_per_second) + "/s", "snapshots to apps", "", "hide-phone"),
      tile("Open reports", String(st.open_reports), st.open_reports ? el("a", { href: "#reports" }, "Review") : "none open", st.open_reports ? "warn-text" : ""),
      tile("Last backup", stats.last_backup ? timeOf(stats.last_backup) : "Never", stats.store_bytes ? "store " + bytes(stats.store_bytes) : "no saved data yet", "", "hide-phone"));

    const titles = Object.fromEntries(st.spaces.map((s) => [s.path, s]));
    const busiest = [...app.rooms].sort((a, b) => b.users.length - a.users.length).slice(0, BUSIEST);
    view.rooms.replaceChildren(busiest.length ? table(["Room", "Players", "Tick p95", "Logic", el("th", { scope: "col" }, el("span", { class: "sr-only" }, "Open"))],
      busiest.map((r) => {
        const sp = titles[r.space] || {};
        const logic = !r.logic ? el("span", { class: "muted" }, "None") : r.logic === "on" ? el("span", { class: "good-text" }, "On") : el("span", { class: "warn-text", title: r.logic }, "Off");
        return el("tr", null,
          el("td", null, el("strong", null, sp.title || r.space), " ", el("span", { class: "muted" }, r.space + " #" + r.instance)),
          el("td", null, r.users.length + (sp.max_users ? " / " + sp.max_users : "")),
          el("td", null, ms(r.tick_p95_ms)),
          el("td", null, logic),
          el("td", { class: "end" }, el("a", { href: "#rooms?" + new URLSearchParams({ space: r.space, instance: r.instance }) }, "Open")));
      })) : empty("No one is in a room.", "Rooms open when the first person joins a space."));

    const items = [];
    const h = st.health;
    if (h) {
      if (h.store === "ok") items.push(el("li", null, dot("good"), el("span", null, "Saved data store open"), el("span", { class: "muted end" }, bytes(stats.store_bytes))));
      else if (h.store === "off") items.push(el("li", null, dot(""), el("span", { class: "muted" }, "No saved data store ([store] is off)")));
      else items.push(el("li", null, dot("bad"), el("span", null, "Saved data store failed: " + h.store)));
      if (h.stalled.length) items.push(el("li", null, dot("bad"), el("span", null, "Stuck rooms (no tick for 5 s): " + h.stalled.join(", "))));
      else items.push(el("li", null, dot("good"), el("span", null, "All rooms ticked in the last 5 s")));
    }
    const total = st.spaces.length;
    if (broken.length) {
      items.push(el("li", null, dot("bad"),
        el("span", null, (total - broken.length) + " of " + total + " spaces load. ", el("strong", null, broken[0].path), ": " + broken[0].problem.replace(/^manifest: /, "")),
        el("a", { class: "end", href: "#spaces" }, "See Spaces")));
    } else {
      items.push(el("li", null, dot("good"), el("span", null, total === 1 ? "The space loads" : "All " + total + " spaces load")));
    }
    const noLogic = st.spaces.filter((s) => s.ok && s.logic);
    if (noLogic.length) {
      items.push(el("li", null, dot("warn"),
        el("span", null, plural(noLogic.length, "space runs", "spaces run") + " without logic. ", el("strong", null, noLogic[0].path), ": " + noLogic[0].logic),
        el("a", { class: "end", href: "#spaces" }, "See Spaces")));
    }
    view.health.replaceChildren(...items);

    view.actions.replaceChildren(actions.length ? el("ul", { class: "actions-list" }, ...actions.slice(0, 8).map((a) =>
      el("li", null, el("span", { class: "muted time" }, timeOf(a.at)), el("span", null, a.text, a.by !== "admin" ? el("span", { class: "muted" }, " · " + a.by) : "")))) :
      empty("Nothing yet.", "Kicks, bans, messages and reloads show here."));
    sendLabel(app);
  },
};

function sendLabel(app) {
  if (!view.send) return;
  const n = app.people();
  view.send.textContent = n ? "Send to " + plural(n, "person", "people") : "Nobody is in a room";
  view.send.disabled = !n || !draft.trim();
}

