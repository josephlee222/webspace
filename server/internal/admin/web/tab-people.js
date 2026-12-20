// People (0.4.0 R.16): who is online with which app, staff and bans in
// one list with search and filters; a person drawer with role, message,
// mute, kick and ban; the bans list with Lift.

import { get, query } from "./api.js";
import * as acts from "./actions.js";
import { appOf, el, empty, failed, fill, icon, isZeroTime, ms, older, roleChip, sheet, shortKey, since, table, timeOf } from "./ui.js";

const FILTERS = [["online", "Online"], ["all", "All"], ["banned", "Banned"], ["staff", "Staff"]];

let root, head, controls, listBox, bansBox, drawer, search = "", filter = "online", openKey = "";

export default {
  id: "people",
  title: "People",
  icon: "people",

  mount(r, app) {
    root = r;
    head = el("span", { class: "muted" });
    const box = el("input", { type: "search", placeholder: "Search by name or key", "aria-label": "Search people", autocomplete: "off", spellcheck: "false" });
    box.addEventListener("input", () => { search = box.value.trim().toLowerCase(); app.refresh(); });
    controls = el("div", { class: "filters", role: "group", "aria-label": "Show" });
    listBox = el("section", { class: "card flush" });
    bansBox = el("section", { class: "card flush" });
    drawer = el("aside", { class: "drawer", "aria-label": "Person", hidden: true });
    const banKey = el("button", { type: "button", class: "small-button", onclick: async () => {
      const v = await sheet({ title: "Ban a key", body: "For someone who is not online now. Keys are on reports and in the server log.",
        fields: [{ id: "key", kind: "text", label: "Public key", max: 64, required: true }], confirm: "Next" });
      if (v && v.key.trim() && await acts.ban({ key: v.key.trim() })) app.refresh();
    } }, "Ban a key…");
    root.append(el("div", { class: "people-layout" },
      el("div", { class: "people-main" },
        el("header", { class: "page-head" }, el("h1", null, "People"), head),
        el("div", { class: "toolbar" }, box, controls),
        listBox,
        el("div", { class: "section-head" }, el("h2", null, "Bans"), el("span", { class: "grow" }), banKey),
        bansBox),
      drawer));
  },

  route(params) {
    openKey = params.key || "";
  },

  fail(err, retry) {
    listBox.replaceChildren(failed("People", err, retry));
  },

  async refresh(app) {
    const [roles, bans, mutes, reports] = await Promise.all([get("roles"), get("bans"), get("mutes"), get("reports")]);
    const people = new Map();
    const person = (key) => {
      if (!people.has(key)) people.set(key, { key, name: "", role: "", source: "", online: [], ban: null, mutes: [], reports: 0, chat: [] });
      return people.get(key);
    };
    for (const r of app.rooms) {
      for (const u of r.users) {
        const p = person(u.key);
        p.name = u.name;
        p.role = u.role || p.role;
        p.online.push({ space: r.space, instance: r.instance, id: u.id, app: u.app, ping: u.ping_ms, joined: u.joined });
      }
      for (const c of r.chat) {
        if (people.has(c.key)) people.get(c.key).chat.push(c);
      }
    }
    for (const g of roles) {
      const p = person(g.key);
      p.role = g.role;
      p.source = g.source;
    }
    for (const b of bans) person(b.key).ban = b;
    for (const m of mutes) person(m.key).mutes.push(m);
    for (const rep of reports.reports || []) {
      const p = person(rep.target);
      if (!rep.resolved) p.reports++;
      if (!p.name && rep.target_name) p.name = rep.target_name;
    }
    const all = [...people.values()];
    const online = all.filter((p) => p.online.length);
    const staff = all.filter((p) => p.role);
    const banned = all.filter((p) => p.ban);
    head.textContent = online.length + " online · " + staff.length + " staff · " + banned.length + " banned";
    const counts = { online: online.length, all: all.length, banned: banned.length, staff: staff.length };
    controls.replaceChildren(...FILTERS.map(([id, label]) => el("button", {
      type: "button", class: "filter" + (filter === id ? " active" : ""), "aria-pressed": String(filter === id),
      onclick: () => { filter = id; app.refresh(); },
    }, label + " " + counts[id])));
    let shown = { online, all, banned, staff }[filter];
    if (search) shown = shown.filter((p) => p.name.toLowerCase().includes(search) || p.key.toLowerCase().includes(search));
    shown.sort((a, b) => (b.online.length - a.online.length) || a.name.localeCompare(b.name) || a.key.localeCompare(b.key));
    const version = app.status ? app.status.version : "";
    listBox.replaceChildren(shown.length ? table(["Name", "Role", "Where", el("th", { scope: "col", class: "hide-phone" }, "App"),
      el("th", { scope: "col", class: "hide-phone" }, "Platform"), el("th", { scope: "col", class: "hide-phone" }, "Ping"), el("th", { scope: "col", class: "hide-phone" }, "Joined")],
    shown.map((p) => {
      const on = p.online[0];
      const a = on ? appOf(on.app) : { version: "", platform: "" };
      const open = () => app.go("people", { key: p.key });
      const name = el("button", { type: "button", class: "link strong", onclick: open }, p.name || shortKey(p.key));
      return el("tr", { class: (p.key === openKey ? "picked " : "") + "clickable", onclick: (ev) => { if (ev.target.tagName !== "BUTTON") open(); } },
        el("td", null, name),
        el("td", null, roleChip(p.role)),
        el("td", null, on ? on.space + " #" + on.instance : p.ban ? el("span", { class: "danger-text" }, "banned") : el("span", { class: "muted" }, "offline")),
        el("td", { class: "hide-phone" }, a.version, older(a.version, version) ? el("span", { class: "warn-text" }, " · old") : ""),
        el("td", { class: "hide-phone" }, a.platform || "–"),
        el("td", { class: "hide-phone" }, on && on.ping ? ms(on.ping) : "–"),
        el("td", { class: "hide-phone muted" }, on ? since(on.joined) : "–"));
    })) : empty(search ? "Nobody matches." : filter === "online" ? "Nobody is online." : "Nobody here.",
      filter === "staff" ? "Give someone a role from their card, or with [roles] in wsd.toml." : ""));

    bansBox.replaceChildren(bans.length ? table(["Who", "Reason", el("th", { scope: "col", class: "hide-phone" }, "By"), "Ends", el("th", { scope: "col" }, el("span", { class: "sr-only" }, "Lift"))],
      bans.map((b) => {
        const p = people.get(b.key);
        const who = (p && p.name) || shortKey(b.key);
        return el("tr", null,
          el("td", null, el("button", { type: "button", class: "link strong", onclick: () => app.go("people", { key: b.key }) }, who)),
          el("td", null, (b.reason || el("span", { class: "muted" }, "no reason")), b.address ? el("span", { class: "muted" }, ", same address") : ""),
          el("td", { class: "hide-phone muted" }, b.by || "admin"),
          el("td", null, isZeroTime(b.until) ? "never" : "in " + since2(b.until)),
          el("td", { class: "end" }, el("button", { type: "button", class: "small-button", onclick: async () => { if (await acts.unban({ key: b.key, name: who })) app.refresh(); } }, "Lift")));
      })) : empty("No bans."));

    renderDrawer(app, openKey ? people.get(openKey) || { key: openKey, name: "", role: "", source: "", online: [], ban: null, mutes: [], reports: 0, chat: [] } : null);
  },
};

function since2(iso) {
  // time until iso, as "23 h"
  const s = (Date.parse(iso) - Date.now()) / 1000;
  if (s <= 0) return "a moment";
  const d = Math.floor(s / 86400), h = Math.floor(s / 3600) % 24, m = Math.floor(s / 60) % 60;
  return d ? d + " d " + h + " h" : h ? h + " h" : Math.max(1, m) + " min";
}

function renderDrawer(app, p) {
  root.classList.toggle("drawer-open", !!p);
  if (!p) { drawer.hidden = true; drawer.replaceChildren(); return; }
  const keepFocus = drawer.contains(document.activeElement) ? document.activeElement.dataset.focus : null;
  drawer.hidden = false;
  const on = p.online[0];
  const a = on ? appOf(on.app) : null;
  const target = on ? { key: p.key, name: p.name, space: on.space, instance: on.instance, id: on.id } : { key: p.key, name: p.name };
  const close = el("button", { type: "button", class: "icon-button", "aria-label": "Close", "data-focus": "close", onclick: () => app.go("people") }, icon("close", 16));
  const fact = (label, value) => el("div", null, el("div", { class: "muted small" }, label), el("div", null, value));
  const role = el("select", { id: "person-role", "data-focus": "role", disabled: p.source === "wsd.toml" },
    ...[["", "Player"], ["moderator", "Moderator"], ["owner", "Owner"]].map(([v, l]) => el("option", { value: v, selected: (p.role || "") === v }, l)));
  role.addEventListener("change", async () => { if (await acts.setRole(p, role.value)) app.refresh(); });
  const button = (label, fn, cls, enabled = true) => el("button", { type: "button", class: cls || "", disabled: !enabled, "data-focus": label,
    onclick: async () => { if (await fn()) app.refresh(); } }, label);
  const mutedHere = on && p.mutes.find((m) => m.space === on.space);
  fill(drawer,
    el("div", { class: "drawer-head" },
      el("div", { class: "avatar", "aria-hidden": "true" }, (p.name || "?").slice(0, 1).toUpperCase()),
      el("div", { class: "drawer-title" }, el("strong", null, p.name || shortKey(p.key)), el("span", { class: "muted small mono", title: p.key }, "key " + shortKey(p.key))),
      close),
    el("div", { class: "facts" },
      fact("Where", on ? on.space + " #" + on.instance : p.ban ? "banned" : "offline"),
      fact("Joined", on ? since(on.joined) + " ago" : "–"),
      fact("App", a ? a.version + (a.platform ? " · " + a.platform : "") : "–"),
      fact("Ping", on && on.ping ? ms(on.ping) : "–"),
      fact("Ban", p.ban ? (isZeroTime(p.ban.until) ? "no end" : "ends in " + since2(p.ban.until)) : "none"),
      fact("Reports", p.reports ? el("span", { class: "warn-text" }, p.reports + " open") : "none open")),
    el("label", { class: "field-label", for: "person-role" }, "Role"),
    role,
    p.source === "wsd.toml" ? el("p", { class: "muted small" }, "Set in wsd.toml: change it there.") : null,
    el("div", { class: "button-grid" },
      button("Message", () => acts.message(target), "", !!on),
      mutedHere ? button("Unmute here", () => acts.unmute({ ...mutedHere, name: p.name })) : button("Mute here…", () => acts.mute(target), "", !!on),
      button("Kick…", () => acts.kick(target), "danger-text", !!on),
      p.ban ? button("Lift ban", () => acts.unban({ key: p.key, name: p.name })) : button("Ban…", () => acts.ban(target), "danger-outline")),
    p.mutes.length ? el("div", null, el("div", { class: "muted small" }, "Muted"), el("ul", { class: "plain" }, ...p.mutes.map((m) =>
      el("li", null, m.space + (isZeroTime(m.until) ? ", no end" : ", ends in " + since2(m.until)), " ",
        el("button", { type: "button", class: "link", onclick: async () => { if (await acts.unmute({ ...m, name: p.name })) app.refresh(); } }, "Unmute"))))) : null,
    el("div", { class: "muted small" }, "Last chat"),
    p.chat.length ? el("ol", { class: "chat-lines boxed" }, ...p.chat.slice(-8).map((c) =>
      el("li", null, el("span", { class: "muted time" }, timeOf(c.at)), el("span", null, c.text)))) :
      el("p", { class: "muted small" }, on ? "Nothing in this room's last 20 lines." : "Not online."));
  if (keepFocus) {
    const f = drawer.querySelector('[data-focus="' + keepFocus + '"]');
    if (f) f.focus();
  }
}
