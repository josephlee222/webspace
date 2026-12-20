// Settings (0.4.0 R.17): roles (wsd.toml and granted), Reload config with
// a preview of what changes, this server, and signing out.

import { get } from "./api.js";
import * as acts from "./actions.js";
import { bytes, card, duration, el, empty, failed, roleChip, shortKey, table, timeOf, isZeroTime } from "./ui.js";

let root, rolesBox, serverBox;

export default {
  id: "settings",
  title: "Settings",
  icon: "settings",

  mount(r, app) {
    root = r;
    rolesBox = el("div");
    serverBox = el("dl", { class: "facts-list" });
    const key = el("input", { id: "grant-key", placeholder: "Public key", autocomplete: "off", spellcheck: "false", required: true, maxlength: 64 });
    const role = el("select", { id: "grant-role", "aria-label": "Role" }, el("option", { value: "moderator" }, "Moderator"), el("option", { value: "owner" }, "Owner"));
    const grant = el("form", { class: "toolbar" }, key, role, el("button", { type: "submit" }, "Give role"));
    grant.addEventListener("submit", async (ev) => {
      ev.preventDefault();
      if (await acts.setRole({ key: key.value.trim() }, role.value)) { key.value = ""; app.refresh(); }
    });
    root.append(el("header", { class: "page-head" }, el("h1", null, "Settings")),
      el("div", { class: "settings-grid" },
        card("Roles",
          el("p", { class: "muted small card-sub" }, "Moderators can kick and mute in the app; owners can also act on moderators. Roles given here are kept in the saved data file; roles in wsd.toml change only there."),
          rolesBox, grant),
        card("Config",
          el("p", { class: "muted small card-sub" }, "wsd reads wsd.toml again: spaces, roles, bans, home, redirects, the admin token and the front page. You see what changes before it applies."),
          el("button", { type: "button", onclick: () => app.reloadConfig() }, "Reload config…")),
        card("This server", serverBox),
        card("Signed in",
          el("p", { class: "muted small card-sub" }, "Signing in lasts 12 hours on this browser. Changing the admin token signs everyone out."),
          el("button", { type: "button", onclick: acts.logout }, "Log out"))));
  },

  fail(err, retry) {
    rolesBox.replaceChildren(failed("Roles", err, retry));
  },

  async refresh(app) {
    const roles = await get("roles");
    rolesBox.replaceChildren(roles.length ? table(["Key", "Role", el("th", { scope: "col", class: "hide-phone" }, "From"), el("th", { scope: "col" }, el("span", { class: "sr-only" }, "Take back"))],
      roles.map((g) => el("tr", null,
        el("td", { class: "mono", title: g.key }, el("a", { href: "#people?" + new URLSearchParams({ key: g.key }) }, shortKey(g.key))),
        el("td", null, roleChip(g.role)),
        el("td", { class: "hide-phone muted" }, g.source === "granted" ? "given here" + (isZeroTime(g.at) ? "" : ", " + timeOf(g.at)) : "wsd.toml"),
        el("td", { class: "end" }, g.source === "granted" ? el("button", { type: "button", class: "small-button", onclick: async () => { if (await acts.setRole(g, "")) app.refresh(); } }, "Take back") : null)))) :
      empty("Nobody has a role.", "Give one below, from a person's card, or with [roles] in wsd.toml."));
    const st = app.status;
    if (!st) return;
    const row = (k, v) => [el("dt", null, k), el("dd", null, v)];
    serverBox.replaceChildren(...row("Version", st.version), ...row("System", st.os), ...row("Up", duration(st.uptime_seconds)),
      ...row("Memory", bytes(st.heap_bytes)), ...row("Goroutines", String(st.goroutines)));
  },
};
