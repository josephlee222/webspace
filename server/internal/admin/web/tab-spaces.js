// Spaces (0.4.0 R.17): every served space with its picture, status, people
// now, min_app, size, and a link to its page.

import { mountCreator, refreshCreator } from "./creator.js";
import { bytes, el, empty, failed, plural } from "./ui.js";

let root, head, list;

export default {
  id: "spaces",
  title: "Spaces",
  icon: "spaces",

  mount(r) {
    root = r;
    head = el("span", { class: "muted" });
    list = el("div", { class: "space-list" });
    root.append(el("header", { class: "page-head" }, el("h1", null, "Spaces"), el("span", { class: "grow" }), head), list,
      el("p", { class: "muted small" }, "Broken spaces stay off the front page and the app's space list until they load again. Hidden spaces ([[space]] hidden = true) keep their link but are not listed."));
    mountCreator(root);
  },

  fail(err, retry) {
    list.replaceChildren(failed("Spaces", err, retry));
  },

  async refresh(app) {
    const st = app.status;
    if (!st) return;
    const creator = refreshCreator(app);
    // Creator drafts are listed with their space below, not here.
    const spaces = st.spaces.filter((s) => s.auth !== "editors");
    const ok = spaces.filter((s) => s.ok).length;
    head.textContent = ok + " of " + spaces.length + " load";
    if (!spaces.length) {
      list.replaceChildren(empty("No spaces.", "Put space folders in data_dir, or list them as [[space]] in wsd.toml."));
      await creator;
      return;
    }
    list.replaceChildren(...spaces.map((s) => {
      const status = !s.ok ? el("span", { class: "danger-text" }, "Broken: " + s.problem.replace(/^manifest: /, "")) :
        s.logic ? el("span", { class: "warn-text" }, "Logic off: " + s.logic) : el("span", { class: "good-text" }, "OK");
      const facts = [plural(s.players, "person", "people") + " now"];
      if (s.min_app) facts.push("app " + s.min_app + "+");
      facts.push(bytes(s.bytes));
      if (s.auth && s.auth !== "open") facts.push(s.auth);
      if (s.hidden) facts.push("hidden");
      if (!s.ok) facts.push("not listed for players");
      const pic = s.thumbnail && s.ok ? el("img", { class: "thumb", src: s.thumbnail, alt: "", loading: "lazy" }) : el("div", { class: "thumb none", "aria-hidden": "true" });
      return el("article", { class: "space-card" + (s.ok ? "" : " broken") }, pic,
        el("div", { class: "space-text" },
          el("div", null, el("strong", null, s.title || s.path), " ", el("span", { class: "muted" }, s.path)),
          el("div", { class: "small" }, status),
          el("div", { class: "muted small" }, facts.join(" · "))),
        el("a", { href: s.path, target: "_blank", rel: "noopener", "aria-label": "Open " + (s.title || s.path) + " in a new tab" }, "Open"));
    }));
    await creator;
  },
};
