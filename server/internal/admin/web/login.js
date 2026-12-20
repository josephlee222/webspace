// wsd admin sign-in: POSTs the token, which the server swaps for a session
// cookie (HttpOnly), then opens the page.
"use strict";

const $ = (id) => document.getElementById(id);

fetch("api/session", { credentials: "same-origin" }).then((r) => r.json()).then((s) => {
  if (s.signed_in) location.replace("./");
  else if (!s.token_set) { $("login-form").hidden = true; $("login-no-token").hidden = false; }
}).catch(() => {});

$("login-form").addEventListener("submit", async (ev) => {
  ev.preventDefault();
  const err = $("login-error");
  err.hidden = true;
  const button = ev.target.querySelector("button");
  button.disabled = true;
  try {
    const r = await fetch("api/login", {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json", "X-WSD-Admin": "1" },
      body: JSON.stringify({ token: $("login-token").value }),
    });
    if (r.ok) { location.replace("./"); return; }
    err.textContent = r.status === 429 ? "Too many wrong tokens. Try again in a minute." : "That token is not right.";
  } catch (e) {
    err.textContent = "Can't reach the server: " + e.message;
  } finally {
    button.disabled = false;
  }
  err.hidden = false;
  $("login-token").select();
});
