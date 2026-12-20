// Builds (0.4.0 M21.24): the build canvases of open rooms, drawn from
// their cells and polled, and the saved canvases and slots of each space,
// listed when the tab opens or after a change (a store scan). A moderator
// clears a live canvas for everyone in its room, or deletes a saved build.

import { act, get, post, query } from "./api.js";
import { bytes, el, empty, failed, fill, plural, sheet, shortKey, table, timeOf } from "./ui.js";
import { decodeCells, draw } from "./voxiso.js";

const PICTURE_PX = 128;
const SAVED_PX = 120;

let liveBox, savedBox, savedInfo;
let savedLoaded = false;
const pictures = new Map(); // "space#instance/name" -> {rev, canvas}
const opened = new Map(); // saved build key -> picture <canvas>, while shown

export default {
  id: "builds",
  title: "Builds",
  icon: "builds",

  mount(root, app) {
    liveBox = el("div", { class: "builds-grid" });
    savedBox = el("div");
    savedInfo = el("p", { class: "muted small lead" });
    root.append(
      el("header", { class: "page-head" }, el("h1", null, "Builds"), el("span", { class: "grow" }),
        el("button", { type: "button", onclick: () => { savedLoaded = false; app.refresh(); } }, "Refresh")),
      el("p", { class: "muted small lead" }, "What people are building in open rooms. Clear takes every block off a canvas for everyone in its room."),
      liveBox,
      el("div", { class: "section-head" }, el("h2", null, "Saved builds")),
      savedInfo, savedBox);
  },

  fail(err, retry) {
    liveBox.replaceChildren(failed("Builds", err, retry));
  },

  async refresh(app) {
    const ov = await get("builds" + (savedLoaded ? "" : "?saved=1"));
    renderLive(app, ov.live);
    if (!savedLoaded) {
      savedLoaded = true;
      renderSaved(app, ov);
    }
  },
};

function renderLive(app, rooms) {
  const cards = [];
  const seen = new Set();
  for (const r of rooms) {
    for (const cv of r.canvases) {
      const id = r.space + "#" + r.instance + "/" + cv.name;
      seen.add(id);
      let pic = pictures.get(id);
      if (!pic || pic.rev !== cv.rev) {
        const canvas = (pic && pic.canvas) || el("canvas", { class: "build-picture", role: "img" });
        const [sx, sy, sz] = cv.size;
        draw(canvas, decodeCells(cv.cells, sx * sy * sz), cv.size, cv.colours, PICTURE_PX);
        pic = { rev: cv.rev, canvas };
        pictures.set(id, pic);
      }
      pic.canvas.setAttribute("aria-label", cv.name + ": " + plural(cv.count, "block"));
      const who = cv.everyone ? "Everyone may build" : cv.builders ? plural(cv.builders, "builder") : "Nobody may build";
      cards.push(el("article", { class: "build-card" },
        pic.canvas,
        el("div", { class: "build-text" },
          el("strong", null, cv.name),
          el("span", { class: "muted small nowrap" }, r.space + " #" + r.instance),
          cv.label ? el("span", { class: "small" }, cv.label) : null,
          el("span", { class: "muted small" }, plural(cv.count, "block") + " · " + cv.size.join("×") + " · " + who),
          cv.owner ? el("span", { class: "muted small" }, "Owner " + (cv.owner_name || shortKey(cv.owner))) : null),
        el("button", { type: "button", class: "danger-outline small-button", disabled: cv.count === 0,
          onclick: () => clearLive(app, r, cv) }, "Clear")));
    }
  }
  for (const id of [...pictures.keys()]) if (!seen.has(id)) pictures.delete(id);
  if (cards.length) fill(liveBox, cards);
  else fill(liveBox, empty("No open room has a build canvas.", "Canvases show here while someone is in their space."));
}

async function clearLive(app, r, cv) {
  const ok = await sheet({
    title: "Clear " + cv.name + "?",
    body: "All " + plural(cv.count, "block") + " on it go, for everyone in " + r.space + " #" + r.instance +
      ". It can't be undone" + (cv.owner_name ? "; " + cv.owner_name + " loses their build." : "."),
    confirm: "Clear canvas",
    danger: true,
  });
  if (ok && await act(() => post("builds/clear", { space: r.space, instance: r.instance, canvas: cv.name }), "Cleared " + cv.name)) {
    app.refresh();
  }
}

function renderSaved(app, ov) {
  opened.clear();
  if (!ov.saved) {
    savedInfo.textContent = "";
    fill(savedBox, empty("Saved data is off.", "Set [store] path in wsd.toml to keep builds between visits."));
    return;
  }
  const spaces = ov.spaces || [];
  savedInfo.textContent = "Canvases a space keeps between visits, and slots: copies its rules stored, such as a player's build.";
  if (!spaces.length) {
    fill(savedBox, empty("No space has build canvases."));
    return;
  }
  fill(savedBox, spaces.map((s) => el("section", { class: "card" },
    el("div", { class: "card-head" }, el("h2", null, s.space),
      el("span", { class: "muted small" }, s.canvases.length ? plural(s.canvases.length, "canvas", "canvases") : "")),
    s.error ? el("p", { class: "error-text" }, s.error) : null,
    s.items.length ? table(["Saved", "Name", el("th", { scope: "col", class: "hide-phone" }, "Size"), "Blocks",
      el("th", { scope: "col", class: "hide-phone" }, "Owner"), el("th", { scope: "col", class: "hide-phone" }, "When"),
      el("th", { scope: "col" }, el("span", { class: "sr-only" }, "Actions"))],
    s.items.map((it) => savedRow(app, s, it))) : empty("Nothing saved yet."))));
}

function savedRow(app, s, it) {
  const key = s.space + "\u0000" + it.kind + "\u0000" + it.name;
  const pictureRow = el("tr", { class: "build-preview", hidden: true }, el("td", { colspan: 7 }));
  const view = el("button", { type: "button", class: "small-button", "aria-expanded": "false" }, "View");
  view.addEventListener("click", async () => {
    if (!pictureRow.hidden) {
      pictureRow.hidden = true;
      view.setAttribute("aria-expanded", "false");
      view.textContent = "View";
      return;
    }
    let canvas = opened.get(key);
    if (!canvas) {
      const got = await act(() => get("builds/cells?" + query({ space: s.space, kind: it.kind, name: it.name })));
      if (!got) return;
      canvas = el("canvas", { class: "build-picture", role: "img", "aria-label": it.name + ": " + plural(it.count, "block") });
      const [sx, sy, sz] = got.size;
      draw(canvas, decodeCells(got.cells, sx * sy * sz), got.size, got.colours, SAVED_PX);
      opened.set(key, canvas);
    }
    fill(pictureRow.firstChild, canvas);
    pictureRow.hidden = false;
    view.setAttribute("aria-expanded", "true");
    view.textContent = "Hide";
  });
  // A saved canvas is live while its space is open: clear it in the room.
  const live = it.kind === "canvas" && app.rooms.some((r) => r.space === s.space);
  const del = el("button", { type: "button", class: "danger-outline small-button", disabled: live,
    title: live ? "A room of this space is open: clear the canvas above" : null, onclick: async () => {
    const ok = await sheet({
      title: "Delete " + it.name + "?",
      body: it.kind === "slot" ? "The stored copy goes for good; a canvas showing it keeps its blocks until it loads another."
        : "The saved blocks go for good; the canvas starts from its first blocks next time the space opens.",
      confirm: "Delete " + (it.kind === "slot" ? "slot" : "saved canvas"),
      danger: true,
    });
    if (ok && await act(() => post("builds/delete", { space: s.space, kind: it.kind, name: it.name }), "Deleted " + it.name)) {
      savedLoaded = false;
      app.refresh();
    }
  } }, "Delete");
  const row = el("tr", null,
    el("td", null, el("span", { class: "chip" }, it.kind === "slot" ? "slot" : "canvas")),
    el("td", { class: "mono" }, it.name),
    el("td", { class: "hide-phone" }, it.size ? it.size.join("×") : ""),
    el("td", null, String(it.count)),
    el("td", { class: "hide-phone mono muted" }, shortKey(it.owner || "")),
    el("td", { class: "hide-phone muted" }, it.saved_at ? timeOf(new Date(it.saved_at * 1000).toISOString()) : ""),
    el("td", { class: "end nowrap" }, view, " ", del));
  row.title = bytes(it.bytes) + " stored";
  return [row, pictureRow];
}
