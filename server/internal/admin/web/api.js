// The admin JSON API (docs/hosting.md#admin-page). Every change is a POST
// with the X-WSD-Admin header, which the server requires.

import { toast } from "./ui.js";

const API = "api/";

// Signing out aborts every request still running and refuses new ones,
// so a poll that races the sign-out never comes back as a 403.
const requests = new AbortController();
let leaving = false;

async function send(path, init) {
  if (leaving) throw new Error("signed out");
  try {
    return await fetch(API + path, { credentials: "same-origin", signal: requests.signal, ...init });
  } catch (e) {
    if (leaving) throw new Error("signed out");
    throw e;
  }
}

async function answer(r, path) {
  if (r.status === 403 && path !== "session") {
    location.reload(); // signed out (or the token changed): back to the sign-in page
    throw new Error("signed out");
  }
  if (!r.ok) throw new Error((await r.text()).trim() || r.statusText);
  return r.json();
}

export async function get(path) {
  return answer(await send(path), path);
}

export async function post(path, body, raw) {
  const r = await send(path, {
    method: "POST",
    headers: { "Content-Type": "application/json", "X-WSD-Admin": "1" },
    body: raw !== undefined ? raw : JSON.stringify(body || {}),
  });
  return answer(r, path);
}

// signOut ends this browser's session and reloads to the sign-in page.
export async function signOut() {
  leaving = true;
  requests.abort();
  try {
    await fetch(API + "logout", { method: "POST", credentials: "same-origin", headers: { "Content-Type": "application/json", "X-WSD-Admin": "1" }, body: "{}" });
  } catch {
    // signed in from this machine: there is no session to end
  }
  location.reload();
}

export function query(params) {
  return new URLSearchParams(params).toString();
}

// act runs a change and toasts how it went; done is a message or a
// function of the answer. It resolves with the answer, or null on failure.
export async function act(fn, done) {
  try {
    const r = await fn();
    if (r && r.warning) toast("Done, but not saved: " + r.warning, { error: true });
    else if (done) toast(typeof done === "function" ? done(r) : done);
    return r || {};
  } catch (e) {
    toast(e.message, { error: true });
    return null;
  }
}
