# Portals (OMI_link)

A glTF node with the [`OMI_link`](https://github.com/omigroup/gltf-extensions/tree/main/extensions/2.0/OMI_link) extension becomes a walk-through portal.

**For:** space makers linking spaces, and contributors working on deep links.

```json
{
  "name": "ToGallery",
  "translation": [0, 0, -6],
  "extensions": { "OMI_link": { "uri": "../gallery" } },
  "extras": { "ws:title": "Gallery", "ws:portal_size": [1.6, 2.4, 0.6] }
}
```

- `uri` is resolved against the manifest URL (for example `/plaza/space.json`), so `../gallery` is a sibling space. Absolute `https://` and `webspace://` links work too. A link that does not parse is disabled, not followed.
- `#name` (or `space.json#name`) moves the avatar to the spawn point `name` in the same space, without a card and without a history entry.
- The trigger is a box of `ws:portal_size` metres (default 1.6 x 2.4 x 0.6, each side clamped to 0.2–50) with its bottom on the node's origin. The node's +Z is the front: people coming back through the portal appear 1 m in front of it, facing away.
- If the node has no mesh, the client draws a translucent pane so the portal can be seen.
- `ws:title` is shown on the preview card until the target's manifest answers.
- `ws:portal_style` gives it a look (see [Styles](#styles)).

## Styles

![The four frames: an arch with a swirl and sparkles, a glowing ring with stars, a stone door showing a preview, a leafy gate with a shimmer](pictures/portal-styles.png)

A portal can have a style: a frame the app builds around the opening, what fills it, particles, a floating label and an effect where you arrive. Put it in the node's extras as an object, or as JSON text (a Blender custom property, [authoring.md](authoring.md)), in a generator's `link(..., style={...})` or in `voxspace.json` `portals[].style`:

```json
"extras": {
  "ws:title": "Gallery",
  "ws:portal_size": [2.0, 3.0, 0.6],
  "ws:portal_style": { "frame": "arch", "surface": "swirl", "particles": "sparkles", "color": "#b48cff", "label": "Gallery", "arrive": "sparkle" }
}
```

| Key | Values | What it does |
| --- | --- | --- |
| `frame` | `none`, `arch`, `ring`, `door`, `gate` | A small voxel frame around the opening, tinted by `color` (weathered stone without one). A ring glows and stands on its rim. Leave it out (or `none`) when the scene models its own frame |
| `surface` | `none`, `clear`, `swirl`, `shimmer`, `stars`, `fire`, `preview` | What fills the opening, shaped to the frame. `preview` shows the target's picture: the place's own thumbnail if you have been there, else the one the portal card fetches. `none` draws nothing; leaving it out keeps the plain pane |
| `texture`, `scroll` | a `.png`, `.jpg` or `.ktx2` file next to the scene; `[x, y]` repeats a second (at most 4) | A picture instead of a preset, drifting by `scroll` |
| `particles` | `none`, `sparkles`, `embers`, `snow`, `bubbles`, `leaves` | Around the portal: 64 on Medium, 256 on High, none on Low |
| `label` | text, at most 48 characters | A floating name over the frame that fades out beyond 18 m. Skip it when the scene has a sign |
| `arrive` | `none`, `ring`, `sparkle` | Plays at the spawn point you come out at, in this space or the next |
| `color` | `#rrggbb` | Frame tint, ring glow, surface, particles and arrive effect |
| `sound` | `none`, `chimes`, `hum`, `wind`, `water`, or an `.ogg` file next to the scene (at most 512 KB) | A loop that plays from the portal. Only the three nearest open portals within 16 m play, so a hall of portals stays a murmur |
| `enter_sound` | `none`, `whoosh`, `bell`, `pop`, or an `.ogg` file | Plays once as someone goes through |
| `transition` | `fade`, `iris`, `warp`, `white`, `ink` | How the screen closes while the next space loads and opens on it, in `color` (the default is a fade) |

The full list is [schemas/portal-style.schema.json](schemas/portal-style.schema.json). Every key is optional. An app that does not know a value draws the plain pane, so older apps still walk through a styled portal; `wsd validate` reports bad values and files that are missing or too big. Reduce motion holds surfaces still, stops particles and makes every transition a fade. Sounds play on the Space bus (Settings > Sound > Space sounds).

The built-in sounds are made by the app when a space first asks for one (`PortalSynth`: tones and filtered noise, a few seconds each), so they cost no download and every app hears the same thing. The portal card takes the style's colour for its picture tint and countdown bar.

![Transitions at a third, two thirds and nearly closed: fade, iris, warp, white and ink](pictures/portal-transitions.png)

### Closed portals

Space logic can close a portal: list it in `logic.json` `portals` (by name, with its scene `node` if the name differs, and `"active": false` to start closed) and use the `portal_state` action from rules ([logic.md](logic.md)). A closed portal darkens its frame, hides its surface and particles, and takes nobody through: walking in says "This way is closed for now". Apps older than protocol 4 do not hear about closed portals and walk through as before, so close a portal for looks or pacing, never to guard anything.

![The plaza's gate to the gallery: a stone gate with a purple swirl and sparkles](pictures/portal-plaza-gate.png)

In the samples, the plaza's gate to the gallery swirls, the gallery's way back shows the plaza's picture, and the quiz door shimmers.

Code: `client/runtime/portals/` (`PortalStyle` reads it, `PortalFrames` builds the frames, `PortalLook` draws one portal, `SpacePortals` dresses the open space, opens and closes portals and plays arrive effects, `PortalSounds` and `PortalSynth` play the sounds), `client/ui/kit/transition_curtain.gd` (the transitions), `server/internal/portalstyle` (checks), `tools/gltfgen/portalstyle.py` (generators).

## In the client

Stepping in shows a preview card for 1 second (title, host, thumbnail); stepping back out the front cancels, and walking or running out through the back goes at once (since 0.3.1), so nobody runs on past a portal. The host is always shown, and a portal to another server is labelled "Another server". When the card finishes, the client opens the target and records the way back on the current history entry, so Back returns to the portal instead of the space's default spawn.

### Arriving and leaving

- **The camera never sits inside a portal.** Each portal has a thin slab on its plane that only the camera's spring arm hits (`PhysicsLayers.CAMERA_BLOCK`), so someone arriving a few metres in front of a portal sees the space, not the portal's surface from behind.
- **Spawns stand at least 4 m in front of the portals they face away from.** `wsd validate` warns about closer ones, since the default camera sits 3.5 m back.
- **Edges.** Generated and voxel spaces get invisible walls round their colliders (`edges` in [voxel-spaces.md](voxel-spaces.md#voxspacejson-format-version-10)), so a portal at the world's edge has a wall behind it. The walls stop avatars only (`PhysicsLayers.AVATAR_BLOCK`, from the body extra `"ws:blocks": "avatars"`).

Code: `client/runtime/gltf_ext/omi_link_extension.gd`, `client/runtime/portal.gd`, `client/hud/portal_card.gd`, `SpaceRuntime.open_portal()` (emits `portal_used` first, for the style's arrive effect). History state: `webspace::core::History::set_state()`.

## Portals between servers

A portal's link is resolved like any web link, so `../gallery` stays on the same server. To put the target on another server without changing the scene, add a `[[redirect]]` to `wsd.toml` (see `server/wsd.example.toml`). The client follows the 307, the address bar shows where it landed, and the portal card names the other server as soon as the preview resolves. `samples/gate/` has a two-server setup.

## webspace:// links into the app

| OS | How the link is registered | How the app reads it |
| --- | --- | --- |
| Windows | The app writes `HKCU\Software\Classes\webspace` on start (per user, no admin rights; only when the exe path changed) | Command-line argument |
| Android | Intent filter added by `client/addons/webspace_export` (needs the Gradle build the Android preset uses) | Activity intent data, read through `AndroidRuntime` at start and on resume |
| iOS | `CFBundleURLTypes` in the preset's additional plist content | `DeepLinkInbox`, filled by `bindings/src/platform/deep_links_ios.mm` from the UIScene/UIApplication callbacks |

`client/platform/deep_links.gd` (`DeepLinks`) hides the differences: the start-up link is `launch_link`, later ones arrive as `opened(url)`. On desktop (Windows, macOS, Linux) only one app runs at a time: a second launch hands its link to the running app (`client/platform/single_instance.gd`, `SingleInstance`, over a loopback port guarded by a token in the user's own app folder) and quits; the running app comes to the front and opens the link in a new tab (or in the current one on the start page). Exported builds always do this; an editor run does it only with `--single-instance` among its arguments.

## See also

- [authoring.md](authoring.md): adding `ws:link` portals in Blender
- [voxel-spaces.md](voxel-spaces.md): portals in `voxspace.json`
- [protocol.md](protocol.md#addresses): what an address can be
