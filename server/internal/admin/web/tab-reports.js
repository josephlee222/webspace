// Reports (0.4.0 R.17): what people reported from the app's person card,
// open ones first, each with the room's last chat lines.

import { act, get, post } from "./api.js";
import * as acts from "./actions.js";
import { el, empty, failed, plural, shortKey, timeOf } from "./ui.js";

let root, list, filters, show = "open";

export default {
  id: "reports",
  title: "Reports",
  icon: "reports",

  mount(r, app) {
    root = r;
    filters = el("div", { class: "filters", role: "group", "aria-label": "Show" });
    list = el("div", { class: "report-list" });
    root.append(el("header", { class: "page-head" }, el("h1", null, "Reports")),
      el("p", { class: "muted small lead" }, "People report someone from the person card in the app. Each report keeps the last 20 chat lines of the room it was made in."),
      filters, list);
    this.app = app;
  },

  fail(err, retry) {
    list.replaceChildren(failed("Reports", err, retry));
  },

  async refresh(app) {
    const ans = await get("reports");
    if (!ans.on) {
      filters.replaceChildren();
      list.replaceChildren(empty("Reports are off.", "Turn them on with [reports] enabled = true in wsd.toml."));
      return;
    }
    const open = ans.reports.filter((r) => !r.resolved), done = ans.reports.filter((r) => r.resolved);
    filters.replaceChildren(...[["open", "Open " + open.length], ["resolved", "Resolved " + done.length]].map(([id, label]) =>
      el("button", { type: "button", class: "filter" + (show === id ? " active" : ""), "aria-pressed": String(show === id), onclick: () => { show = id; app.refresh(); } }, label)));
    const shown = show === "open" ? open : done;
    list.replaceChildren(...(shown.length ? shown.map((r) => report(app, r)) :
      [empty(show === "open" ? "No open reports." : "No resolved reports.", show === "open" ? "Nice and quiet." : "")]));
  },
};

function report(app, r) {
  const who = r.target_name || shortKey(r.target);
  const chat = el("details", null, el("summary", { class: "muted small" }, plural(r.chat.length, "chat line")),
    el("ol", { class: "chat-lines" }, ...r.chat.map((c) => el("li", { class: c.key === r.target ? "picked" : "" },
      el("span", { class: "muted time" }, timeOf(c.at)), el("strong", null, c.name || "(no name)"), el("span", null, c.text)))));
  return el("article", { class: "card report" + (r.resolved ? " resolved" : "") },
    el("div", { class: "card-head wrap" },
      el("h2", null, el("button", { type: "button", class: "link strong", onclick: () => app.go("people", { key: r.target }) }, who)),
      el("span", { class: "chip warn" }, r.reason),
      el("span", { class: "muted small" }, r.space + " #" + r.instance + " · " + timeOf(r.at)),
      el("span", { class: "grow" }),
      el("button", { type: "button", onclick: async () => { if (await act(() => post("reports/resolve", { id: r.id, done: !r.resolved }), r.resolved ? "Opened again" : "Resolved")) app.refresh(); } },
        r.resolved ? "Reopen" : "Resolve"),
      el("button", { type: "button", class: "danger-outline", onclick: async () => { if (await acts.ban({ key: r.target, name: r.target_name })) app.refresh(); } }, "Ban…")),
    r.note ? el("p", null, "“" + r.note + "”") : null,
    el("p", { class: "muted small mono" }, "Reported by " + shortKey(r.reporter)),
    chat);
}
