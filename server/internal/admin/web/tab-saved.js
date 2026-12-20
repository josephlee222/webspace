// Saved data (v0.3, tab since 0.4.0 R.17): spaces by size, one space's
// room values, player search, edits, resets, export and import. Not
// polled: listing scans the whole store, so it loads when opened and after
// each change (or Refresh).

import { act, get, post, query } from "./api.js";
import { bytes, el, empty, failed, fill, sheet, shortKey, table, timeOf } from "./ui.js";

let root, info, spacesBox, detail, space = "", player = null, searchText = "";

export default {
  id: "saved",
  title: "Saved data",
  icon: "saved",
  manual: true,

  mount(r, app) {
    root = r;
    info = el("p", { class: "muted small lead" });
    spacesBox = el("section", { class: "card flush" });
    detail = el("div");
    root.append(
      el("header", { class: "page-head" }, el("h1", null, "Saved data"), el("span", { class: "grow" }),
        el("button", { type: "button", onclick: () => app.refresh() }, "Refresh"),
        el("a", { class: "button", id: "saved-backup", href: "api/saved/backup", download: true }, "Download backup")),
      info, spacesBox, detail);
  },

  route(params) {
    if (params.space && params.space !== space) { space = params.space; player = null; }
  },

  fail(err, retry) {
    spacesBox.replaceChildren(failed("Saved data", err, retry));
  },

  async refresh(app) {
    const ov = await get("saved");
    const backup = root.querySelector("#saved-backup");
    backup.hidden = !ov.on || !ov.spaces.length;
    if (!ov.on) {
      info.textContent = "";
      spacesBox.replaceChildren(empty("Saved data is off.", "Set [store] path in wsd.toml to keep players' coins, crops and scores."));
      detail.replaceChildren();
      return;
    }
    const st = ov.store;
    const parts = [(st.path || "store") + " · " + bytes(st.bytes)];
    parts.push(st.backup_dir ? "backups in " + st.backup_dir + ", newest " + (st.last_backup ? timeOf(st.last_backup) : "never") : "no backup folder ([store] backup_dir)");
    if (st.error) parts.push("error: " + st.error);
    info.textContent = parts.join(" · ");
    spacesBox.replaceChildren(ov.spaces.length ? table(["Space", "Size", "Players", el("th", { scope: "col", class: "hide-phone" }, "Room values"), el("th", { scope: "col", class: "hide-phone" }, "Timers"), el("th", { scope: "col" }, el("span", { class: "sr-only" }, "View"))],
      ov.spaces.map((s) => el("tr", { class: s.space === space ? "picked" : "" },
        el("td", null, el("strong", null, s.space), s.open ? el("span", { class: "chip" }, "room open") : ""),
        el("td", null, bytes(s.bytes)), el("td", null, String(s.players)),
        el("td", { class: "hide-phone" }, String(s.room)), el("td", { class: "hide-phone" }, String(s.timers)),
        el("td", { class: "end" }, el("a", { class: "button small-button", href: "#saved?" + query({ space: s.space }) }, "View"))))) :
      empty("No space has saved anything yet."));
    const cur = ov.spaces.find((s) => s.space === space);
    if (!space || !cur) { detail.replaceChildren(); return; }
    await renderSpace(app, cur);
  },
};

function valueRows(app, vals, key) {
  return Object.keys(vals).sort().map((name) => {
    const input = el("input", { value: JSON.stringify(vals[name]), "aria-label": name, spellcheck: "false", class: "mono" });
    const save = el("button", { type: "button", class: "small-button", onclick: async () => {
      let v;
      try { v = JSON.parse(input.value); } catch (e) { input.setCustomValidity("Not JSON: " + e.message); input.reportValidity(); return; }
      input.setCustomValidity("");
      if (await act(() => post("saved/set", { space, key, name, value: v }), "Saved " + name)) app.refresh();
    } }, "Save");
    input.addEventListener("keydown", (ev) => { if (ev.key === "Enter") save.click(); });
    return el("tr", null, el("td", { class: "mono accent" }, name), el("td", { class: "value" }, input), el("td", { class: "end" }, save));
  });
}

async function renderSpace(app, s) {
  const [roomVals, players] = await Promise.all([get("saved/values?" + query({ space })), get("saved/players?" + query({ space, q: searchText }))]);
  const box = el("input", { type: "search", value: searchText, placeholder: "Name or key", "aria-label": "Search saved players", autocomplete: "off", spellcheck: "false" });
  const search = el("form", { class: "toolbar" }, box, el("button", { type: "submit" }, "Search"));
  search.addEventListener("submit", (ev) => { ev.preventDefault(); searchText = box.value.trim(); app.refresh(); });
  let playerBox = null;
  if (player) {
    const vals = await get("saved/values?" + query({ space, key: player.key }));
    playerBox = el("section", { class: "card" },
      el("div", { class: "card-head" }, el("h2", null, (player.name || "(no name)") + " ", el("span", { class: "muted mono small" }, shortKey(player.key))),
        el("span", { class: "grow" }),
        el("button", { type: "button", class: "danger-outline", disabled: player.online, title: player.online ? "They are in a room" : null, onclick: async () => {
          const ok = await sheet({ title: "Reset " + (player.name || "this player") + "?", body: "Everything " + space + " saved for them goes. They start over on their next visit.", confirm: "Reset player", danger: true });
          if (ok && await act(() => post("saved/reset", { space, key: player.key }), "Player reset")) { player = null; app.refresh(); }
        } }, "Reset player"),
        el("button", { type: "button", class: "icon-button", "aria-label": "Close player", onclick: () => { player = null; app.refresh(); } }, "×")),
      table([], valueRows(app, vals, player.key), "kv"));
  }
  const file = el("input", { type: "file", accept: ".json,application/json", required: true });
  const replace = el("input", { type: "checkbox", id: "saved-replace" });
  const imp = el("form", { class: "toolbar" }, file, el("label", { class: "check", for: "saved-replace" }, replace, "Replace everything this space saved"), el("button", { type: "submit" }, "Import"));
  imp.addEventListener("submit", async (ev) => {
    ev.preventDefault();
    const f = file.files[0];
    if (!f) return;
    if (replace.checked && !await sheet({ title: "Replace " + space + "'s saved data?", body: "Everything it saved now is replaced with " + f.name + ".", confirm: "Replace", danger: true })) return;
    const r = await act(() => post("saved/import?" + query({ space, replace: replace.checked ? "1" : "0" }), null, f), (r) => "Imported " + r.players + " players");
    if (r) app.refresh();
  });
  fill(detail,
    el("div", { class: "section-head" }, el("h2", null, s.space), el("span", { class: "grow" }),
      el("a", { class: "button", href: "api/saved/export?" + query({ space }), download: true }, "Export"),
      el("button", { type: "button", class: "danger-outline", disabled: s.open, title: s.open ? "A room of this space is open" : null, onclick: async () => {
        const ok = await sheet({ title: "Reset all of " + space + "?", body: "Everything it saved, for every player, goes. Export it first if you may want it back.", confirm: "Reset space", danger: true });
        if (ok && await act(() => post("saved/reset", { space }), "Space reset")) { space = ""; app.go("saved"); }
      } }, "Reset space"),
      el("a", { class: "button icon-button", href: "#saved", "aria-label": "Close space" }, "×")),
    el("section", { class: "card" }, el("h2", null, "Room values"),
      Object.keys(roomVals).length ? table([], valueRows(app, roomVals, ""), "kv") : empty("No saved room values.")),
    el("section", { class: "card" }, el("h2", null, "Players"), search,
      players.length ? table(["Name", el("th", { scope: "col", class: "hide-phone" }, "Key"), "Seen", "Size", el("th", { scope: "col" }, el("span", { class: "sr-only" }, "View"))],
        players.map((p) => el("tr", { class: player && p.key === player.key ? "picked" : "" },
          el("td", null, p.name || "(no name)", p.online ? el("span", { class: "chip" }, "in a room") : ""),
          el("td", { class: "hide-phone mono muted" }, shortKey(p.key)),
          el("td", { class: "muted" }, p.seen ? timeOf(p.seen) : "never"),
          el("td", null, bytes(p.bytes)),
          el("td", { class: "end" }, el("button", { type: "button", class: "small-button", onclick: () => { player = p; app.refresh(); } }, "View"))))) :
        empty("No saved players match.")),
    playerBox,
    el("section", { class: "card" }, el("h2", null, "Import"), imp,
      el("p", { class: "muted small" }, "Values are JSON: numbers, \"text\", true/false, [lists] and {maps}. An edit keeps the value's kind. Players who are in a room, and spaces with an open room, can't be reset or imported into: their rooms hold the values.")));
}
