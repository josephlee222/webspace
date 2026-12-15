# input

| File | Job |
| --- | --- |
| `input_actions.gd` | Action names and default bindings (keyboard, mouse, gamepad). Registered at startup; existing actions (user remaps) are kept |
| `move_input.gd` | `MoveInput` node: merges every source into one command per frame (move vector, run, look, zoom, buffered jump). The avatar reads only this |
| `touch_controls.gd` | `TouchControls`: floating left stick, right-half look drag, two-finger pinch zoom, jump button. Multi-touch by finger index |

Default controls (spec):

| Action | Desktop | Touch | Gamepad |
| --- | --- | --- | --- |
| Move | WASD / arrows | left stick (left half of the screen) | left stick |
| Look | right-drag, or captured mouse | drag on the right half | right stick |
| Run | hold Shift | stick past 80% | stick past 80%, or click the left stick to toggle |
| Jump | Space | jump button | A / Cross |
| Zoom | mouse wheel | pinch | shoulder buttons |

Tap-to-walk (double-click or double-tap the ground) comes with the avatar's navigation work, after M1.5.
