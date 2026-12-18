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

## In the client

Stepping in shows a preview card for 1 second (title, host, thumbnail); stepping out cancels. The host is always shown, and a portal to another server is labelled "Another server". When the card finishes, the client opens the target and records the way back on the current history entry, so Back returns to the portal instead of the space's default spawn.

Code: `client/runtime/gltf_ext/omi_link_extension.gd`, `client/runtime/portal.gd`, `client/hud/portal_card.gd`, `SpaceRuntime.open_portal()`. History state: `webspace::core::History::set_state()`.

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
