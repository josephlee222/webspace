// Rooms (0.4.0 R.15): the open rooms, and one room's live logic
// (variables, timers, the last 50 events with a filter), players, chat
// and saved data, with Message room, Pause updates and Close room.

import { get, query } from "./api.js";
import { closeRoom, kick, message, messageRoom } from "./actions.js";
import { appOf, clock, el, empty, failed, ms, plural, roleChip, since, table, timeOf } from "./ui.js";

const SUBTABS = [["logic", "Logic"], ["players", "Players"], ["chat", "Chat"], ["saved", "Saved data"]];

let root, list, detail, pick = null, sub = "logic", paused = false, filter = "", lastLogic = null;

const keyOf = (r) => r.space + "#" + r.instance;

export default {
  id: "rooms",
  title: "Rooms",
  icon: "rooms",

  mount(r) {
    root = r;
    list = el("div", { class: "room-list", role: "list" });
    detail = el("div", { class: "room-detail" });
    root.append(el("div", { class: "rooms-layout" },
      el("div", { class: "rooms-col" }, el("h1", null, "Rooms"), list), detail));
  },

  route(params) {
    if (params.space) pick = params.space + "#" + (params.instance || 1);
    root.classList.toggle("picked", !!params.space);
  },

  fail(err, retry) {
    detail.replaceChildren(failed("Rooms", err, retry));
  },

  async refresh(app) {
    const rooms = app.rooms;
    const titles = Object.fromEntries((app.status ? app.status.spaces : []).map((s) => [s.path, s]));
    if (!rooms.length) {
      list.replaceChildren(empty("No open rooms.", "A room opens when someone joins a space."));
      detail.replaceChildren();
      return;
    }
    const wide = matchMedia("(min-width: 761px)").matches;
    let room = rooms.find((r) => keyOf(r) === pick);
    if (!room && wide) { room = rooms[0]; pick = keyOf(room); }
    list.replaceChildren(...rooms.map((r) => {
      const sp = titles[r.space] || {};
      return el("a", {
        role: "listitem", class: "room-item" + (keyOf(r) === pick ? " active" : ""),
        href: "#rooms?" + query({ space: r.space, instance: r.instance }), "aria-current": keyOf(r) === pick ? "true" : null,
      },
      el("span", { class: "room-name" }, el("strong", null, sp.title || r.space), " ", el("span", { class: "muted" }, r.space + " #" + r.instance)),
      el("span", { class: "muted small" }, plural(r.users.length, "player") + " · tick " + ms(r.tick_p95_ms)));
    }));
    if (!room) { detail.replaceChildren(); return; }
    if (!paused || !lastLogic || lastLogic.key !== pick) {
      const logic = room.logic ? await get("logic?" + query({ space: room.space, instance: room.instance })).catch((e) => ({ error: e.message })) : null;
      lastLogic = { key: pick, logic, room };
    }
    render(app, room, titles[room.space] || {}, lastLogic.logic);
  },
};

function render(app, room, sp, logic) {
  const pill = !room.logic ? el("span", { class: "health-pill" }, el("span", { class: "dot" }), el("span", null, "No logic")) :
    room.logic === "on" ? el("span", { class: "health-pill good" }, el("span", { class: "dot" }), el("span", null, "Logic running")) :
      el("span", { class: "health-pill bad", title: room.logic }, el("span", { class: "dot" }), el("span", null, "Logic " + room.logic.split(":")[0]));
  const pause = el("button", { type: "button", "aria-pressed": String(paused), onclick: () => { paused = !paused; app.refresh(); } }, paused ? "Resume updates" : "Pause updates");
  const head = el("header", { class: "page-head wrap" },
    el("a", { class: "back phone-only", href: "#rooms" }, "← Rooms"),
    el("h1", null, sp.title || room.space, " ", el("span", { class: "muted light" }, room.space + " #" + room.instance)), pill,
    el("span", { class: "grow" }), el("span", { class: "break", "aria-hidden": "true" }),
    el("button", { type: "button", onclick: () => messageRoom(room) }, "Message room…"),
    pause,
    el("button", { type: "button", class: "danger-outline", onclick: async () => { if (await closeRoom(room)) app.refresh(); } }, "Close room…"));
  const tabs = el("div", { class: "subtabs", role: "tablist" }, ...SUBTABS.map(([id, label]) =>
    el("button", { type: "button", role: "tab", "aria-selected": String(sub === id), class: sub === id ? "active" : "", onclick: () => { sub = id; app.refresh(); } },
      label, id === "players" ? " " + room.users.length : "")));
  let body;
  if (sub === "logic") body = logicView(room, logic);
  else if (sub === "players") body = playersView(app, room);
  else if (sub === "chat") body = chatView(room);
  else body = el("section", { class: "card" }, el("p", null, "Saved values of " + room.space + " (room and players) are on the Saved data tab."),
    el("a", { class: "button", href: "#saved?" + query({ space: room.space }) }, "Open " + room.space + " in Saved data"));
  const focused = document.activeElement && document.activeElement.id === "event-filter";
  detail.replaceChildren(head, tabs, body);
  if (focused) {
    const f = detail.querySelector("#event-filter");
    f.focus();
    f.setSelectionRange(f.value.length, f.value.length);
  }
}

// json(v) is JSON with a space after each colon and comma, as people
// write it: {"2": 10, "4": 14}.
function json(v) {
  if (Array.isArray(v)) return "[" + v.map(json).join(", ") + "]";
  if (v && typeof v === "object") return "{" + Object.entries(v).map(([k, x]) => JSON.stringify(k) + ": " + json(x)).join(", ") + "}";
  return JSON.stringify(v);
}

function logicView(room, logic) {
  if (!room.logic) return el("section", { class: "card" }, empty("This space has no logic.", "Spaces get a game with logic.json (docs/logic.md)."));
  if (!logic || logic.error) return el("section", { class: "card" }, failed("The room's logic", logic ? logic.error : "", null));
  const st = logic.state || {};
  const vars = Object.entries(st.vars || {}).sort(([a], [b]) => a.localeCompare(b));
  const states = Object.entries(st.states || {});
  const varRows = [...states.map(([k, v]) => el("tr", null, el("td", { class: "mono accent" }, k), el("td", { class: "mono" }, "state " + v))),
    ...vars.map(([k, v]) => el("tr", null, el("td", { class: "mono accent" }, k), el("td", { class: "mono value" }, json(v))))];
  const timers = Object.entries(st.timers || {}).sort((a, b) => a[1] - b[1]);
  const timerRows = timers.map(([k, left]) => {
    const m = /^([^[]+)\[(.*)\]$/.exec(k);
    return el("li", null, el("span", { class: "mono" }, m ? m[1] : k), m ? el("span", { class: "muted small mono" }, "[" + m[2] + "]") : null,
      el("span", { class: "end strong" }, clock(left)));
  });
  const events = (logic.events || []).map((line) => {
    const m = /^(\S+)\s+(\S+)\s*(.*)$/.exec(line) || [line, "", line, ""];
    return { at: m[1], kind: m[2], text: m[3], line };
  });
  const filterBox = el("input", { id: "event-filter", type: "search", value: filter, placeholder: "Filter: timer, Ada, plots", "aria-label": "Filter events", autocomplete: "off" });
  const evList = el("ol", { class: "events" });
  const fill = () => {
    const f = filter.toLowerCase();
    const shown = events.filter((e) => !f || e.line.toLowerCase().includes(f));
    evList.replaceChildren(...(shown.length ? shown.map((e) => el("li", null, el("span", { class: "muted mono" }, e.at), el("span", { class: "mono accent" }, e.kind), el("span", { class: "mono" }, e.text))) :
      [el("li", { class: "muted" }, events.length ? "No event matches." : "No events yet.")]));
  };
  filterBox.addEventListener("input", () => { filter = filterBox.value; fill(); });
  fill();
  requestAnimationFrame(() => { evList.scrollTop = evList.scrollHeight; });
  return el("div", { class: "logic-grid" },
    el("section", { class: "card" }, el("h2", null, "Variables"), varRows.length ? table([], varRows, "kv") : empty("No variables.")),
    el("section", { class: "card" }, el("h2", null, "Timers running"),
      timerRows.length ? el("ul", { class: "timers" }, ...timerRows) : empty("No timer is running."),
      el("p", { class: "muted small" }, "Keyed timers show their key in brackets.")),
    el("section", { class: "card span2" },
      el("div", { class: "card-head" }, el("h2", null, "Events"), el("span", { class: "muted small" }, "last 50, newest at the bottom"), el("span", { class: "grow" }), filterBox),
      evList));
}

function playersView(app, room) {
  if (!room.users.length) return el("section", { class: "card" }, empty("Nobody is in this room."));
  return el("section", { class: "card" }, table(["Name", "Role", "App", "Ping", "Joined", el("th", { scope: "col" }, el("span", { class: "sr-only" }, "Actions"))],
    room.users.map((u) => {
      const a = appOf(u.app);
      const person = { ...u, space: room.space, instance: room.instance };
      return el("tr", null,
        el("td", null, el("a", { href: "#people?" + query({ key: u.key }) }, el("strong", null, u.name || "(no name)"))),
        el("td", null, roleChip(u.role)),
        el("td", null, a.version + (a.platform ? " · " + a.platform : "")),
        el("td", null, u.ping_ms ? ms(u.ping_ms) : "–"),
        el("td", { class: "muted" }, since(u.joined)),
        el("td", { class: "end nowrap" },
          el("button", { type: "button", class: "small-button", onclick: () => message(person) }, "Message"),
          el("button", { type: "button", class: "small-button danger-text", onclick: async () => { if (await kick(person)) app.refresh(); } }, "Kick…")));
    })));
}

function chatView(room) {
  if (!room.chat.length) return el("section", { class: "card" }, empty("No chat yet in this room."));
  return el("section", { class: "card" }, el("ol", { class: "chat-lines" }, ...room.chat.map((c) =>
    el("li", null, el("span", { class: "muted time" }, timeOf(c.at)), el("strong", null, c.name || "(no name)"), el("span", null, c.text)))));
}
