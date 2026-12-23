// Creator spaces on the Spaces tab: spaces people made in the app, with
// their revisions, Upload source (a zipped voxel space folder), who may remix
// them, Delete and Restore, and the creators with their invite links.
// The admin page acts as an owner. Shown only when [creator] is on.

import { act, get, post, query } from "./api.js";
import { bytes, el, empty, fill, plural, sheet, shortKey, table, timeOf, toast } from "./ui.js";

const KEEP_DAYS = 7;
const REMIX = { nobody: "nobody may remix", allowed: "people allowed may remix", anyone: "anyone may remix" };

let box;
let state = null;

export function mountCreator(root) {
  box = el("section", { class: "creator", hidden: true });
  root.append(box);
}

export async function refreshCreator(app) {
  state = await get("creator");
  box.hidden = !state.enabled;
  if (!state.enabled) return;
  const s = state.settings;
  fill(box,
    el("div", { class: "section-head" }, el("h2", null, "Creator spaces"), el("span", { class: "grow" }),
      el("button", { type: "button", onclick: () => newSpace(app) }, "New space")),
    el("p", { class: "muted small lead" }, "Spaces made in the app, under " + s.prefix + ". Each creator can have " +
      plural(s.spaces_per_creator, "space") + " of up to " + s.source_mb + " MB; " + plural(s.revisions_kept, "revision") +
      " are kept. Deleted spaces can be restored for " + KEEP_DAYS + " days."),
    state.spaces.length ? el("div", { class: "space-list" }, ...state.spaces.map((sp) => spaceCard(app, sp))) :
      empty("No creator spaces yet.", "Make an invite link below, or upload a zipped voxel space folder with New space."),
    el("div", { class: "section-head" }, el("h2", null, "Creators"), el("span", { class: "grow" }),
      el("button", { type: "button", onclick: () => makeInvite(app) }, "Make invite link")),
    creatorsTable(app),
    invitesTable(app));
}

function spaceCard(app, sp) {
  const gone = !!sp.deleted;
  const status = gone ? el("span", { class: "danger-text" }, "Deleted " + timeOf(sp.deleted) + ", restorable for " + KEEP_DAYS + " days") :
    sp.live ? el("span", { class: "good-text" }, "Live: revision " + sp.live) : el("span", { class: "warn-text" }, "Not published");
  const facts = [sp.creator ? "by " + shortKey(sp.creator) : "made here", plural(sp.revisions.length, "revision")];
  if (sp.editors.length) facts.push(plural(sp.editors.length, "editor"));
  if (sp.source) facts.push("source " + bytes(sp.source.bytes));
  if (sp.draft) facts.push(sp.draft.report && sp.draft.report.ok ? "draft ready" : "last draft failed");
  facts.push(REMIX[sp.remix.who]);
  const buttons = gone ?
    [el("button", { type: "button", class: "small-button", onclick: () => restore(app, sp) }, "Restore")] :
    [el("button", { type: "button", class: "small-button", onclick: () => upload(app, sp) }, "Upload source"),
      el("button", { type: "button", class: "small-button", disabled: !sp.revisions.length, onclick: () => revisions(app, sp) }, "Revisions"),
      el("button", { type: "button", class: "small-button", onclick: () => remixing(app, sp) },
        sp.remix.asks.length ? "Remixing (" + sp.remix.asks.length + ")" : "Remixing"),
      el("button", { type: "button", class: "small-button danger-outline", onclick: () => remove(app, sp) }, "Delete")];
  return el("article", { class: "space-card" + (gone ? " broken" : "") },
    el("div", { class: "space-text" },
      el("div", null, el("strong", null, sp.title || sp.path), " ", el("span", { class: "muted" }, sp.path)),
      el("div", { class: "small" }, status),
      el("div", { class: "muted small" }, facts.join(" · "))),
    el("div", { class: "card-buttons" },
      ...buttons,
      sp.live && !gone ? el("a", { href: sp.path, target: "_blank", rel: "noopener", "aria-label": "Open " + (sp.title || sp.path) + " in a new tab" }, "Open") : null));
}

async function newSpace(app) {
  const v = await sheet({
    title: "New creator space",
    body: "Reserve an address, then upload a zipped voxel space folder (voxspace.json at its top) to build and publish it.",
    fields: [
      { id: "path", label: "Address", placeholder: state.settings.prefix === "/" ? "/garden" : state.settings.prefix + "/garden", max: 120 },
      { id: "name", label: "Title", placeholder: "Garden", max: 64 }, // "title" is the sheet heading's id
    ],
    confirm: "Make space",
  });
  if (!v) return;
  const sp = await act(() => post("creator/new", { path: v.path, title: v.name }), (r) => r.path + " is ready for a source");
  if (sp) await refreshCreator(app);
}

// upload asks for a zip, stores it as the source, builds the draft and
// offers to publish it.
function upload(app, sp) {
  const input = el("input", { type: "file", accept: ".zip,application/zip", hidden: true });
  input.addEventListener("change", async () => {
    const file = input.files[0];
    input.remove();
    if (!file) return;
    if (file.size > (state.settings.source_mb + 1) * 1048576) {
      toast(file.name + " is bigger than " + state.settings.source_mb + " MB", { error: true });
      return;
    }
    toast("Uploading " + file.name + "…");
    const up = await act(() => post("creator/upload?" + query({ id: sp.id }), null, file));
    if (!up) return;
    toast("Building " + sp.path + "…");
    const rep = await act(() => post("creator/draft", { id: sp.id }));
    await refreshCreator(app);
    if (rep) showReport(app, sp, rep);
  });
  document.body.append(input);
  input.click();
}

async function showReport(app, sp, rep) {
  const body = el("div", { class: "build-report" },
    el("p", { class: rep.ok ? "good-text" : "danger-text" }, rep.ok ?
      "Built in " + rep.seconds.toFixed(1) + " s: " + bytes(rep.bytes) + (rep.min_app ? ", needs app " + rep.min_app + "+" : "") + "." :
      "The build has " + plural(rep.problems.length, "problem") + "; nothing changed for visitors."),
    rep.problems.length ? el("ul", { class: "small" }, ...rep.problems.slice(0, 20).map((p) => el("li", null, p))) : null,
    (rep.saved || []).length ? el("div", { class: "small" }, el("strong", null, "Saved data: "), rep.saved.join("; ")) : null,
    (rep.budgets || []).some((b) => b.over && b.over.length) ?
      el("p", { class: "warn-text small" }, "Over budget: " + rep.budgets.filter((b) => b.over && b.over.length).map((b) => b.label + " (" + b.over.join(", ") + ")").join("; ")) : null);
  if (!rep.ok) {
    await sheet({ title: "Draft of " + sp.path, body, confirm: "Close", wide: true });
    return;
  }
  const v = await sheet({ title: "Draft of " + sp.path, body, confirm: "Publish as revision " + nextRevision(sp), wide: true });
  if (!v) return;
  const rev = await act(() => post("creator/publish", { id: sp.id }), (r) => sp.path + " revision " + r.n + " is live");
  if (rev) await refreshCreator(app);
}

function nextRevision(sp) {
  return sp.revisions.reduce((n, r) => Math.max(n, r.n), 0) + 1;
}

async function revisions(app, sp) {
  const rows = [...sp.revisions].reverse().map((r) => el("tr", null,
    el("td", null, "Revision " + r.n + (r.n === sp.live ? " (live)" : "")),
    el("td", { class: "muted small" }, timeOf(r.at) + " · " + (r.by === "admin" ? "admin page" : shortKey(r.by)) + " · " + bytes(r.bytes)),
    el("td", { class: "row-buttons" },
      el("a", { class: "small-button", href: "api/creator/source?" + query({ id: sp.id, revision: r.n }), download: "" }, "Download source"))));
  const older = sp.revisions.filter((r) => r.n !== sp.live).reverse();
  const v = await sheet({
    title: "Revisions of " + sp.path,
    body: table(["Revision", "Published", ""], rows),
    fields: older.length ? [{ id: "n", kind: "select", label: "Make an older revision live", value: String(older[0].n),
      options: older.map((r) => ({ value: String(r.n), label: "Revision " + r.n + ", " + timeOf(r.at) }))}] : [],
    confirm: older.length ? (x) => "Make revision " + x.n + " live" : "Close",
    wide: true,
  });
  if (!v || !older.length) return;
  const n = Number(v.n);
  if (await act(() => post("creator/live", { id: sp.id, revision: n }), sp.path + " is back to revision " + n)) await refreshCreator(app);
}

// Who may remix the space, who asks to and who was allowed. An answer counts
// at once; the choice of who when it is saved.
async function remixing(app, sp) {
  const answer = (who, allow, done) => async (ev) => {
    const cell = ev.target.closest("td");
    if (await act(() => post("creator/remix/answer", { id: sp.id, key: who.key, name: who.name, allow }))) {
      cell.replaceChildren(el("span", { class: allow ? "good-text" : "muted" }, done));
    }
  };
  const small = (text, onclick) => el("button", { type: "button", class: "small-button", onclick }, text);
  const row = (who, note, ...buttons) => el("tr", null,
    el("td", null, el("div", null, who.name || shortKey(who.key)), el("div", { class: "muted small" }, note)),
    el("td", { class: "row-buttons" }, ...buttons));
  const asks = sp.remix.asks.map((a) => row(a, a.message || "No message",
    small("Not now", answer(a, false, "Not now")), small("Allow", answer(a, true, "Allowed"))));
  const allowed = sp.remix.allowed.map((a) => row(a, "Since " + timeOf(a.at), small("Take back", answer(a, false, "Taken back"))));
  const v = await sheet({
    title: "Remixing " + sp.path,
    body: el("div", { class: "remix" },
      el("p", { class: "muted" }, "A remix is a copy of the published space that someone else changes and publishes as their own. " +
        "It shows everything in the space, quiz answers too, and names the space it came from. Nobody gets the draft or saved data."),
      asks.length ? table(["Asked to remix", ""], asks) : null,
      allowed.length ? table(["Allowed", ""], allowed) : null),
    fields: [{ id: "who", kind: "choice", label: "Who may remix it", value: sp.remix.who, options: [
      { value: "nobody", label: "Nobody" }, { value: "allowed", label: "People allowed" }, { value: "anyone", label: "Anyone" }] }],
    confirm: "Save", wide: asks.length + allowed.length > 0,
  });
  if (v && v.who !== sp.remix.who) await act(() => post("creator/remix", { id: sp.id, who: v.who }), sp.path + ": " + REMIX[v.who]);
  await refreshCreator(app);
}

async function remove(app, sp) {
  const v = await sheet({
    title: "Delete " + sp.path + "?",
    body: "It goes offline now and people in it are asked to leave. You can restore it from this tab for " + KEEP_DAYS + " days.",
    confirm: "Delete", danger: true,
  });
  if (v && await act(() => post("creator/delete", { id: sp.id }), sp.path + " deleted")) await refreshCreator(app);
}

async function restore(app, sp) {
  if (await act(() => post("creator/restore", { id: sp.id }), sp.path + " restored")) await refreshCreator(app);
}

function creatorsTable(app) {
  if (!state.creators.length) return empty("No creators yet.", "Make an invite link, or list keys under [roles] creator in wsd.toml.");
  return table(["Creator", "From", "Spaces", ""], state.creators.map((c) => el("tr", null,
    el("td", { class: "mono" }, shortKey(c.key)),
    el("td", { class: "muted small" }, c.from === "invite" ? "invite, " + timeOf(c.at) : "wsd.toml"),
    el("td", null, String(c.spaces)),
    el("td", { class: "row-buttons" }, c.from === "invite" ?
      el("button", { type: "button", class: "small-button danger-outline", onclick: () => revoke(app, c) }, "Revoke") :
      el("span", { class: "muted small" }, "edit wsd.toml")))));
}

async function revoke(app, c) {
  const v = await sheet({
    title: "Revoke " + shortKey(c.key) + "?",
    body: "They stop being a creator, and their " + plural(c.spaces, "space") + " go offline (restorable for " + KEEP_DAYS + " days).",
    confirm: "Revoke", danger: true,
  });
  if (v && await act(() => post("creator/revoke", { key: c.key }), (r) => "Revoked; " + plural(r.spaces, "space") + " offline")) {
    await refreshCreator(app);
  }
}

function invitesTable(app) {
  if (!state.invites.length) return null;
  return table(["Open invite", "Used", "Expires", ""], state.invites.map((i) => el("tr", null,
    el("td", { class: "muted small" }, "Made " + timeOf(i.made) + (i.by ? " on the " + i.by : "")),
    el("td", null, i.used + " of " + (i.uses || "any")),
    el("td", { class: "muted small" }, timeOf(i.expires)),
    el("td", { class: "row-buttons" }, el("button", { type: "button", class: "small-button danger-outline", onclick: async () => {
      if (await act(() => post("creator/invite/delete", { id: i.id }), "Invite deleted")) await refreshCreator(app);
    } }, "Delete")))));
}

async function makeInvite(app) {
  const v = await sheet({
    title: "Make an invite link",
    body: "Whoever opens the link in the app becomes a creator on this server.",
    fields: [
      { id: "uses", kind: "choice", label: "Who can use it", value: "1",
        options: [{ value: "1", label: "One person" }, { value: "10", label: "Up to 10" }, { value: "0", label: "Anyone with it" }] },
      { id: "days", kind: "select", label: "Expires after", value: "7",
        options: [{ value: "1", label: "1 day" }, { value: "7", label: "7 days" }, { value: "30", label: "30 days" }] },
    ],
    confirm: "Make link",
  });
  if (!v) return;
  const r = await act(() => post("creator/invite", { uses: Number(v.uses), days: Number(v.days) }));
  if (!r) return;
  await refreshCreator(app);
  const link = el("input", { class: "mono", readonly: true, value: r.link, "aria-label": "Invite link" });
  const copy = el("button", { type: "button", onclick: async () => {
    try { await navigator.clipboard.writeText(r.link); toast("Link copied"); } catch { link.select(); }
  } }, "Copy");
  await sheet({
    title: "Invite link",
    body: el("div", { class: "invite" },
      el("p", { class: "muted small" }, "Shown once: copy it now. Send it to the person, or let them scan the code with their phone."),
      el("div", { class: "row" }, link, copy),
      r.qr ? el("img", { class: "qr", src: r.qr, alt: "QR code of the invite link", width: 180, height: 180 }) : null),
    confirm: "Done",
  });
}
