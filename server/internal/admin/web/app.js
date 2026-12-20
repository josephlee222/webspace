// wsd admin page (0.4.0 R-C): a tab shell over the JSON API. A side rail
// on desktop, a scrolling tab bar on phones; each tab loads on its own, so
// one that fails shows its error with Retry and the others keep working.
// Status and rooms are polled for every tab (badges, health); a tab
// fetches whatever else it shows while it is open.

import { get } from "./api.js";
import { $, el, icon, toast, duration } from "./ui.js";
import { logout, reloadConfig } from "./actions.js";
import overview from "./tab-overview.js";
import rooms from "./tab-rooms.js";
import people from "./tab-people.js";
import reports from "./tab-reports.js";
import builds from "./tab-builds.js";
import saved from "./tab-saved.js";
import spaces from "./tab-spaces.js";
import settings from "./tab-settings.js";

export const POLL_MS = 3000;
const TABS = [overview, rooms, people, reports, builds, saved, spaces, settings];

// app is what tabs see: the latest status and rooms, navigation, and a
// way to refresh at once after a change.
const app = {
  status: null,
  rooms: [],
  params: {},
  go(tab, params = {}) {
    const q = new URLSearchParams(params).toString();
    location.hash = tab + (q ? "?" + q : "");
  },
  refresh: () => poll(true),
  reloadConfig: () => reloadConfig().then((r) => { if (r) poll(true); }),
  people: () => app.rooms.reduce((n, r) => n + r.users.length, 0),
};

let current = null;
const mounted = new Map(); // tab id -> {root, ok}

function route() {
  const [id, q] = location.hash.slice(1).split("?");
  const tab = TABS.find((t) => t.id === id) || overview;
  app.params = Object.fromEntries(new URLSearchParams(q || ""));
  if (current !== tab) {
    current = tab;
    for (const t of TABS) {
      const m = mounted.get(t.id);
      if (m) m.root.hidden = t !== tab;
    }
    if (!mounted.has(tab.id)) {
      const root = el("div", { class: "tab", id: "tab-" + tab.id });
      $("main").append(root);
      tab.mount(root, app);
      mounted.set(tab.id, { root, ok: false });
    }
    document.title = tab.title + " · wsd admin";
    for (const a of document.querySelectorAll("[data-tab]")) {
      const on = a.dataset.tab === tab.id;
      a.classList.toggle("active", on);
      if (on) a.setAttribute("aria-current", "page"); else a.removeAttribute("aria-current");
      if (on && a.closest(".tabbar")) a.scrollIntoView({ block: "nearest", inline: "nearest" });
    }
    $("main").focus({ preventScroll: true });
  }
  if (tab.route) tab.route(app.params);
  loadTab(tab);
}

async function loadTab(tab) {
  const m = mounted.get(tab.id);
  try {
    await tab.refresh(app);
    m.ok = true;
  } catch (e) {
    if (e.message === "signed out") return;
    if (!m.ok && tab.fail) tab.fail(e, () => loadTab(tab));
    toast(tab.title + " could not load. Other tabs still work.", { error: true, action: { label: "Retry", run: () => loadTab(tab) } });
  }
}

let polling = false;
async function poll(now) {
  if (polling) return;
  polling = true;
  try {
    const [st, rs] = await Promise.allSettled([get("status"), get("rooms")]);
    if (st.status === "fulfilled") app.status = st.value;
    if (rs.status === "fulfilled") app.rooms = rs.value;
    badges();
    if (current && (now || !current.manual)) await loadTab(current);
  } finally {
    polling = false;
  }
}

function badges() {
  const st = app.status;
  if (!st) return;
  const set = (id, text, cls) => {
    for (const b of document.querySelectorAll('[data-badge="' + id + '"]')) {
      b.textContent = text;
      b.className = "badge " + (cls || "");
      b.hidden = text === "" || text === 0;
    }
  };
  set("rooms", app.rooms.length || "");
  set("people", app.people() || "");
  set("reports", st.open_reports || "", "warn-fill");
  const broken = st.spaces.filter((s) => !s.ok).length;
  set("spaces", broken ? broken + " broken" : "", "danger-text");
  const healthy = !st.health || st.health.ok;
  const problems = broken + (healthy ? 0 : 1);
  for (const p of document.querySelectorAll(".health-pill")) {
    p.className = "health-pill " + (problems ? "bad" : "good");
    p.lastChild.textContent = problems ? (problems === 1 ? "1 problem" : problems + " problems") : "Healthy";
  }
  const where = location.host || "this server";
  $("rail-host").textContent = where;
  $("rail-version").textContent = "wsd " + st.version;
  $("menu-version").textContent = "wsd " + st.version + " · up " + duration(st.uptime_seconds);
}

function shell() {
  const rail = $("rail-tabs"), bar = $("tabbar");
  for (const t of TABS) {
    rail.append(el("a", { href: "#" + t.id, class: "rail-item", dataset: { tab: t.id } },
      icon(t.icon), el("span", null, t.title), el("span", { class: "badge", hidden: true, dataset: { badge: t.id } })));
    bar.append(el("a", { href: "#" + t.id, class: "pill", dataset: { tab: t.id } },
      t.title, el("span", { class: "badge", hidden: true, dataset: { badge: t.id } })));
  }
  $("rail-logout").addEventListener("click", logout);
  const menu = $("phone-menu"), more = $("phone-more");
  const closeMenu = () => { menu.hidden = true; more.setAttribute("aria-expanded", "false"); };
  more.addEventListener("click", () => {
    menu.hidden = !menu.hidden;
    more.setAttribute("aria-expanded", String(!menu.hidden));
    if (!menu.hidden) menu.querySelector("button").focus();
  });
  document.addEventListener("click", (ev) => { if (!menu.hidden && !menu.contains(ev.target) && ev.target !== more && !more.contains(ev.target)) closeMenu(); });
  menu.addEventListener("keydown", (ev) => { if (ev.key === "Escape") { closeMenu(); more.focus(); } });
  $("menu-reload").addEventListener("click", () => { closeMenu(); app.reloadConfig(); });
  $("menu-logout").addEventListener("click", logout);
  window.addEventListener("hashchange", route);
}

shell();
route();
poll(false);
setInterval(() => { if (!document.hidden) poll(false); }, POLL_MS);
document.addEventListener("visibilitychange", () => { if (!document.hidden) poll(false); });
