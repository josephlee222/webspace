// Shared pieces of the admin page: element builder, icons, formatting,
// toasts, the confirm sheet and per-tab loading/empty/error states.

export const $ = (id) => document.getElementById(id);

// el("button", {class: "x", onclick: fn}, "text", child...) builds an
// element. Attributes whose value is false, null or undefined are left out.
export function el(tag, attrs, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === false || v === null || v === undefined) continue;
    if (k.startsWith("on") && typeof v === "function") e.addEventListener(k.slice(2), v);
    else if (k === "dataset") Object.assign(e.dataset, v);
    else e.setAttribute(k, v === true ? "" : v);
  }
  for (const k of kids.flat()) {
    if (k === null || k === undefined || k === false) continue;
    e.append(k instanceof Node ? k : String(k));
  }
  return e;
}

const SVG = "http://www.w3.org/2000/svg";
const ICONS = {
  overview: '<rect x="3" y="3" width="7" height="9" rx="1"/><rect x="14" y="3" width="7" height="5" rx="1"/><rect x="14" y="12" width="7" height="9" rx="1"/><rect x="3" y="16" width="7" height="5" rx="1"/>',
  rooms: '<path d="M3 21V9l9-6 9 6v12"/><path d="M9 21v-7h6v7"/>',
  people: '<circle cx="9" cy="8" r="4"/><path d="M2 21c0-4 3-6 7-6s7 2 7 6"/><path d="M16 4a4 4 0 0 1 0 8M22 21c0-3-2-5-4-6"/>',
  reports: '<path d="M5 21V4h11l-2 4 2 4H5"/>',
  builds: '<path d="M12 2l8 4.5v9L12 20l-8-4.5v-9L12 2z"/><path d="M4 6.5l8 4.5 8-4.5M12 11v9"/>',
  saved: '<ellipse cx="12" cy="5" rx="8" ry="3"/><path d="M4 5v14c0 1.7 3.6 3 8 3s8-1.3 8-3V5M4 12c0 1.7 3.6 3 8 3s8-1.3 8-3"/>',
  spaces: '<path d="M12 2l9 5-9 5-9-5 9-5z"/><path d="M3 12l9 5 9-5M3 17l9 5 9-5"/>',
  settings: '<circle cx="12" cy="12" r="3"/><path d="M12 2v3M12 19v3M2 12h3M19 12h3M4.9 4.9l2.1 2.1M17 17l2.1 2.1M4.9 19.1L7 17M17 7l2.1-2.1"/>',
  more: '<circle cx="5" cy="12" r="1.5"/><circle cx="12" cy="12" r="1.5"/><circle cx="19" cy="12" r="1.5"/>',
  close: '<path d="M6 6l12 12M18 6L6 18"/>',
};

export function icon(name, size = 18) {
  const s = document.createElementNS(SVG, "svg");
  s.setAttribute("width", size);
  s.setAttribute("height", size);
  s.setAttribute("viewBox", "0 0 24 24");
  s.setAttribute("fill", "none");
  s.setAttribute("stroke", "currentColor");
  s.setAttribute("stroke-width", "2");
  s.setAttribute("aria-hidden", "true");
  s.innerHTML = ICONS[name] || "";
  return s;
}

// --- formatting -------------------------------------------------------------

export function bytes(n) {
  const u = ["B", "KB", "MB", "GB", "TB"];
  let i = 0;
  n = Number(n) || 0;
  while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; }
  return n.toFixed(i ? 1 : 0) + " " + u[i];
}

// duration(3725) = "1 h 2 min"
export function duration(s) {
  s = Math.max(0, Math.floor(s));
  const d = Math.floor(s / 86400), h = Math.floor(s / 3600) % 24, m = Math.floor(s / 60) % 60;
  if (d) return d + " d " + h + " h";
  if (h) return h + " h " + m + " min";
  if (m) return m + " min";
  return s + " s";
}

// clock(161) = "2:41"
export function clock(s) {
  s = Math.max(0, Math.round(s));
  const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, sec = s % 60;
  const mm = h ? String(m).padStart(2, "0") : String(m);
  return (h ? h + ":" : "") + mm + ":" + String(sec).padStart(2, "0");
}

const ZERO_TIME = "0001-01-01";

// since(iso) = "14 min" (how long ago), "" for no time.
export function since(iso) {
  if (!iso || iso.startsWith(ZERO_TIME)) return "";
  return duration((Date.now() - Date.parse(iso)) / 1000);
}

export function timeOf(iso) {
  if (!iso || iso.startsWith(ZERO_TIME)) return "";
  const d = new Date(iso);
  const today = new Date().toDateString() === d.toDateString();
  return today ? d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" }) : d.toLocaleString([], { dateStyle: "short", timeStyle: "short" });
}

export function isZeroTime(iso) {
  return !iso || iso.startsWith(ZERO_TIME);
}

// shortKey("7f3a...c19e") as people read keys.
export function shortKey(key) {
  return key && key.length > 12 ? key.slice(0, 4) + "…" + key.slice(-4) : key || "";
}

export function ms(v) {
  v = Number(v) || 0;
  return (v >= 10 ? v.toFixed(0) : v.toFixed(1)) + " ms";
}

// app("0.3.1 (Android)") = {version: "0.3.1", platform: "Android"}
export function appOf(s) {
  const m = /^\s*(\d+\.\d+\.\d+)\S*\s*(?:\((.*)\))?/.exec(s || "");
  return m ? { version: m[1], platform: m[2] || "" } : { version: s || "", platform: "" };
}

// older("0.3.0", "0.4.0-dev+abc") is true: a minor version behind.
export function older(app, server) {
  const a = /^(\d+)\.(\d+)/.exec(app || ""), b = /^(\d+)\.(\d+)/.exec(server || "");
  if (!a || !b) return false;
  return Number(a[1]) < Number(b[1]) || (a[1] === b[1] && Number(a[2]) < Number(b[2]));
}

export function plural(n, one, many) {
  return n + " " + (n === 1 ? one : many || one + "s");
}

export const roleName = (r) => (r === "owner" ? "Owner" : r === "moderator" ? "Moderator" : "Player");

export function roleChip(role) {
  return el("span", { class: "chip role-" + (role || "player") }, roleName(role));
}

// --- toasts -----------------------------------------------------------------

let toastTimer = 0;

// toast("Saved") or toast("Reports could not load.", {error: true,
// action: {label: "Retry", run: fn}}). One at a time, at the bottom.
export function toast(text, opts = {}) {
  const t = $("toast");
  t.replaceChildren(el("span", null, text));
  if (opts.action) {
    t.append(el("button", { type: "button", class: "link", onclick: () => { t.hidden = true; opts.action.run(); } }, opts.action.label));
  }
  t.className = opts.error ? "error" : "";
  t.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { t.hidden = true; }, opts.action ? 8000 : 3500);
}

// --- sheets -----------------------------------------------------------------

// sheet({title, body, fields, confirm, danger}) shows a modal and resolves
// with the field values on confirm, or null on cancel. fields:
//   {id, kind: "text"|"textarea"|"choice"|"check"|"select", label, value,
//    options: [{value, label}], placeholder, max}
// confirm is a label or a function of the values ("Ban for 1 day").
export function sheet({ title, body, fields = [], confirm = "OK", danger = false, wide = false }) {
  return new Promise((resolve) => {
    const prev = document.activeElement;
    const values = {};
    const inputs = [];
    const button = el("button", { type: "submit", class: danger ? "danger-fill" : "primary" });
    const relabel = () => { button.textContent = typeof confirm === "function" ? confirm(values) : confirm; };
    const form = el("form", { class: "sheet" + (wide ? " wide" : ""), role: "dialog", "aria-modal": "true", "aria-labelledby": "sheet-title" },
      el("h2", { id: "sheet-title" }, title),
      body ? (body instanceof Node ? body : el("p", { class: "muted" }, body)) : null);
    for (const f of fields) {
      values[f.id] = f.value ?? (f.kind === "check" ? false : "");
      const id = "sheet-" + f.id;
      if (f.kind === "choice") {
        const group = el("div", { class: "segmented", role: "radiogroup", "aria-label": f.label });
        for (const o of f.options) {
          const b = el("button", { type: "button", role: "radio", "aria-checked": String(o.value === values[f.id]) }, o.label);
          b.addEventListener("click", () => {
            values[f.id] = o.value;
            for (const x of group.children) x.setAttribute("aria-checked", String(x === b));
            relabel();
          });
          group.append(b);
        }
        form.append(el("span", { class: "field-label" }, f.label), group);
      } else if (f.kind === "check") {
        const box = el("input", { id, type: "checkbox" });
        box.checked = !!values[f.id];
        box.addEventListener("change", () => { values[f.id] = box.checked; relabel(); });
        form.append(el("label", { class: "check", for: id }, box, f.label));
      } else if (f.kind === "select") {
        const sel = el("select", { id }, ...f.options.map((o) => el("option", { value: o.value, selected: o.value === values[f.id] }, o.label)));
        sel.addEventListener("change", () => { values[f.id] = sel.value; relabel(); });
        form.append(el("label", { class: "field-label", for: id }, f.label), sel);
        inputs.push(sel);
      } else {
        const input = el(f.kind === "textarea" ? "textarea" : "input", {
          id, maxlength: f.max || 500, placeholder: f.placeholder || "", autocomplete: "off",
          required: f.required, rows: f.kind === "textarea" ? 3 : null,
        });
        input.value = values[f.id];
        input.addEventListener("input", () => { values[f.id] = input.value; relabel(); });
        form.append(el("label", { class: "field-label", for: id }, f.label), input);
        inputs.push(input);
      }
    }
    const cancel = el("button", { type: "button" }, "Cancel");
    form.append(el("div", { class: "sheet-buttons" }, cancel, button));
    relabel();
    const scrim = el("div", { class: "scrim" }, form);
    const done = (v) => {
      scrim.remove();
      document.removeEventListener("keydown", onKey, true);
      if (prev && prev.focus) prev.focus();
      resolve(v);
    };
    const onKey = (ev) => {
      if (ev.key === "Escape") { ev.preventDefault(); done(null); }
      if (ev.key === "Tab") trapFocus(form, ev);
    };
    cancel.addEventListener("click", () => done(null));
    scrim.addEventListener("mousedown", (ev) => { if (ev.target === scrim) done(null); });
    form.addEventListener("submit", (ev) => { ev.preventDefault(); done({ ...values }); });
    document.addEventListener("keydown", onKey, true);
    document.body.append(scrim);
    (inputs[0] || button).focus();
  });
}

function trapFocus(root, ev) {
  const list = [...root.querySelectorAll("button, input, select, textarea, a[href]")].filter((x) => !x.disabled);
  if (!list.length) return;
  const first = list[0], last = list[list.length - 1];
  if (ev.shiftKey && document.activeElement === first) { ev.preventDefault(); last.focus(); }
  else if (!ev.shiftKey && document.activeElement === last) { ev.preventDefault(); first.focus(); }
}

// --- states -----------------------------------------------------------------

export function loading(text = "Loading…") {
  return el("div", { class: "state" }, el("span", { class: "spinner", "aria-hidden": "true" }), el("span", null, text));
}

export function empty(text, hint) {
  return el("div", { class: "state empty" }, el("strong", null, text), hint ? el("span", { class: "muted" }, hint) : null);
}

export function failed(what, err, retry) {
  return el("div", { class: "state error", role: "alert" },
    el("strong", null, what + " could not load."),
    el("span", { class: "muted" }, err && err.message ? err.message : String(err || "")),
    retry ? el("button", { type: "button", onclick: retry }, "Retry") : null);
}

// table(["Name", "Role"], rows) with rows of <tr>.
export function table(head, rows, cls) {
  return el("table", { class: cls || "" },
    el("thead", null, el("tr", null, ...head.map((h) => (h instanceof Node ? h : el("th", { scope: "col" }, h))))),
    el("tbody", null, ...rows));
}

// fill(node, ...kids) replaces node's children, leaving out null, false
// and undefined (replaceChildren would show them as text).
export function fill(node, ...kids) {
  node.replaceChildren(...kids.flat().filter((k) => k !== null && k !== undefined && k !== false));
  return node;
}

export function card(title, ...kids) {
  return el("section", { class: "card" }, title ? el("h2", null, title) : null, ...kids);
}
