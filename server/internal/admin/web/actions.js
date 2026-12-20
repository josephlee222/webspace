// What the admin does to people and the server, with the confirm sheets
// (0.4.0 R.16, R.17): used by the People, Rooms, Reports and Settings tabs.

import { act, get, post } from "./api.js";
import { el, sheet } from "./ui.js";

const BAN_LENGTHS = [
  { value: 15, label: "15 min" },
  { value: 60, label: "1 hour" },
  { value: 1440, label: "1 day" },
  { value: 0, label: "Forever" },
];

const lengthName = (m) => (BAN_LENGTHS.find((l) => l.value === m) || { label: m + " min" }).label;

// person: {key, name, space?, instance?, id?}
export async function ban(person) {
  const who = person.name || "this person";
  const v = await sheet({
    title: "Ban " + who + "?",
    body: "They leave every space now and can't join until the ban ends. The reason is shown to them.",
    fields: [
      { id: "reason", kind: "text", label: "Reason", placeholder: "Spamming chat with ads", max: 200 },
      { id: "minutes", kind: "choice", label: "How long", value: 1440, options: BAN_LENGTHS },
      { id: "address", kind: "check", label: "Also ban other keys from this address" },
    ],
    confirm: (v) => (v.minutes === 0 ? "Ban with no end" : "Ban for " + lengthName(v.minutes)),
    danger: true,
  });
  if (!v) return null;
  return act(() => post("ban", { key: person.key, minutes: v.minutes, address: v.address, reason: v.reason.trim(), name: person.name || "" }),
    (r) => (v.address && r.address ? "Banned " + who + ", with address " + r.address : "Banned " + who));
}

export function unban(b) {
  return act(() => post("unban", { key: b.key, name: b.name || "" }), "Ban lifted");
}

export async function kick(person) {
  const who = person.name || "this person";
  const v = await sheet({
    title: "Kick " + who + "?",
    body: "They leave " + person.space + " now and can join again. The reason is shown to them.",
    fields: [{ id: "reason", kind: "text", label: "Reason (optional)", placeholder: "Spamming chat", max: 200 }],
    confirm: "Kick",
    danger: true,
  });
  if (!v) return null;
  return act(() => post("kick", { space: person.space, instance: person.instance, id: person.id, name: person.name || "", reason: v.reason.trim() }),
    "Kicked " + who);
}

export async function message(person) {
  const v = await sheet({
    title: "Message " + (person.name || "them"),
    body: "Only they see it, in chat, as a line from Server.",
    fields: [{ id: "text", kind: "textarea", label: "Message", max: 500, required: true }],
    confirm: "Send",
  });
  if (!v || !v.text.trim()) return null;
  return act(() => post("message", { space: person.space, instance: person.instance, id: person.id, name: person.name || "", text: v.text }),
    "Sent to " + (person.name || "them"));
}

export async function messageRoom(r) {
  const v = await sheet({
    title: "Message " + r.space + " #" + r.instance,
    body: "Everyone in this room sees it in chat, as a line from Server.",
    fields: [{ id: "text", kind: "textarea", label: "Message", max: 500, required: true }],
    confirm: "Send to " + (r.users.length === 1 ? "1 person" : r.users.length + " people"),
  });
  if (!v || !v.text.trim()) return null;
  return act(() => post("message", { space: r.space, instance: r.instance, text: v.text }), "Sent");
}

export async function closeRoom(r) {
  const v = await sheet({
    title: "Close " + r.space + " #" + r.instance + "?",
    body: "Everyone in it is sent back to the space list with this reason. They can come straight back into a new room.",
    fields: [{ id: "reason", kind: "text", label: "Reason (optional)", placeholder: "Restarting the game", max: 200 }],
    confirm: "Close room",
    danger: true,
  });
  if (!v) return null;
  return act(() => post("close", { space: r.space, instance: r.instance, reason: v.reason.trim() }), "Room closed");
}

const MUTE_LENGTHS = [
  { value: 60, label: "1 hour" },
  { value: 1440, label: "1 day" },
  { value: 10080, label: "7 days" },
  { value: 0, label: "Forever" },
];

export async function mute(person) {
  const who = person.name || "this person";
  const v = await sheet({
    title: "Mute " + who + " in " + person.space + "?",
    body: "Nobody in this space gets their chat until the mute ends. They are told they are muted.",
    fields: [{ id: "minutes", kind: "choice", label: "How long", value: 1440, options: MUTE_LENGTHS }],
    confirm: (v) => (v.minutes === 0 ? "Mute with no end" : "Mute for " + MUTE_LENGTHS.find((l) => l.value === v.minutes).label),
    danger: true,
  });
  if (!v) return null;
  return act(() => post("mute", { space: person.space, key: person.key, minutes: v.minutes, name: person.name || "" }), "Muted " + who);
}

export function unmute(m) {
  return act(() => post("unmute", { space: m.space, key: m.key, name: m.name || "" }), "Unmuted");
}

export function setRole(person, role) {
  return act(() => post("role", { key: person.key, role, name: person.name || "" }),
    role ? (person.name || "They") + " is now " + role : "Role taken back");
}

// reloadConfig shows what Reload config would change, then reloads.
export async function reloadConfig() {
  let p;
  try {
    p = await get("reload/preview");
  } catch (e) {
    p = { changes: [], error: e.message, available: true };
  }
  if (!p.available) {
    await sheet({ title: "Nothing to reload", body: "This wsd runs without wsd.toml, so there is no config file to read again.", confirm: "OK" });
    return null;
  }
  let body;
  if (p.error) body = el("div", null, el("p", { class: "error-text" }, "wsd.toml has a problem, so nothing would change:"), el("pre", { class: "code" }, p.error));
  else if (!p.changes.length) body = el("p", { class: "muted" }, "wsd.toml is the same as what wsd runs now. Reload anyway?");
  else body = el("div", null, el("p", { class: "muted" }, "Reloading wsd.toml changes:"), el("ul", { class: "changes" }, ...p.changes.map((c) => el("li", null, c))));
  const v = await sheet({ title: "Reload config?", body, confirm: p.error ? "Try anyway" : "Reload", wide: true });
  if (!v) return null;
  return act(async () => {
    const r = await post("reload");
    if (r.error) throw new Error(r.error);
    return r;
  }, (r) => (r.changed ? "Config reloaded" : "Config reloaded, nothing changed"));
}

export async function logout() {
  try {
    await post("logout");
  } catch {
    // signed in from this machine: there is no session to end
  }
  location.reload();
}
