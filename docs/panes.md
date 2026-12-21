# Panes: 2D content in a space

A pane is a flat surface in a space that shows a small document: a heading, Markdown text, pictures, buttons, multiple-choice answers, a countdown, a progress bar, a table. Its text can hold values from the space's [logic](logic.md), so a pane is how a quiz shows its question, a notice board shows the fountain's state, or a scoreboard shows the top five. Pressing a pane's button sends `pane.button` to the room, where the rules decide what happens.

**For:** space makers who show text, pictures, answers or scores in a space.

Panes are drawn by the app's own UI kit, not a web page: a document can't run code, load fonts or reach other servers, and every pane looks at home in the app on every device.

## The three parts

| Part | Where | What |
| --- | --- | --- |
| A pane node | The scene (`WS_pane`, or `panes[]` in a voxel space) | Where it shows: centred on the node, facing its +Z, `size` in metres. A pane with no node is a sheet only (a personal answer sheet, say) |
| The pane in `logic.json` | `"panes": {"board": {"document": "panes/board.json", "focus": 3, "visible": true}}` | Its document, how close a visitor walks before it opens as a sheet (`focus`, metres; 0 = only on a tap), and whether it shows before the rules say (`visible`, default false). `"style": "dialogue"` with `"npc"` makes it a conversation with an NPC ([npcs.md](npcs.md#dialogue-panes)) |
| The document | A file of the space, `"webspace-pane/1"` | What it shows (below) |

A voxel space lists panes in `voxspace.json` (format version 4 or later):

```json
"panes": [ { "name": "board", "position": [-7, 1.75, 23.2], "size": [2, 1], "yaw": 0, "pitch": 0 } ]
```

In Blender, give an Empty the custom properties `ws:pane` (the name) and `ws:pane_size` (`[2, 1]`); the pane faces the Empty's +Z (Blender's -Y with the usual +Y up export).

The plaza's notice board is an example: `samples/plaza/generate.py` writes `panes/board.json` and the rules that switch the fountain from it. The quiz ([samples/quiz](../samples/quiz/README.md)) is a bigger one: three documents take turns on one screen, a scoreboard is placed twice, and each player's answer sheet is a personal pane with no node.

## Documents

```json
{
  "format": "webspace-pane/1",
  "size": [4, 2.25],
  "title": "Question {{vars.round}} of 5",
  "blocks": [
    { "heading": "{{data.question}}" },
    { "row": [ { "text": "Pick one before the time runs out." }, { "countdown": "question", "seconds": 20 } ] },
    { "choices": "data.options", "name": "answer", "columns": 2, "selected": "me.answer", "correct": "data.correct" },
    { "button": "Skip", "name": "skip", "value": "{{vars.round}}" }
  ]
}
```

| Field | Meaning |
| --- | --- |
| `format` | Always `"webspace-pane/1"` |
| `size` | `[width, height]` in metres, 0.25 to 16 (default `[2, 1.125]`): the size the document is made for. It is laid out at 160 dp a metre of its width, so a 2 m document is 320 dp wide, about a phone held upright. On a pane node of another size it is scaled to the node's width, keeping the node's shape: a 3.2 m document on a 7.2 m screen shows everything 2.25 times as big, to read from far away. Give both the same shape |
| `pixels_per_metre` | Texture detail, 32 to 512 (default 256); the texture is at most 1024 px a side |
| `title` | The sheet's title (a template). A wall pane usually opens with the same words as a `heading` (alone, or in a row beside an `icon`); the sheet leaves that first block out, and a plain `divider` right under it, so the title shows once |
| `gap` | Space between the top-level blocks, a spacing step (default `lg`; see Layout) |
| `blocks` | What it shows, top to bottom |

Each block is an object with one kind key:

| Block | Fields | Shows |
| --- | --- | --- |
| `heading` | the text (a template) | A large line |
| `text` | the text (a template) | Markdown: `**bold**`, `*italic*`, `` `code` ``, lines starting `- ` or `1. `, `# ` for a bold line, line breaks. `\` before a marker shows it as written. Nothing else: no links, pictures or HTML |
| `image` | a file of the space, or one `{{binding}}` naming one | A PNG, JPEG or WebP picture, at most 2 MB and 2048 px a side, from the space's own server |
| `slides` | a list of up to 16 images, `seconds` (2 to 60, default 5) | The images in turn; everyone in the room sees the same one |
| `row`, `column` | a list of blocks, `gap`; a row also `valign` | Blocks side by side, or stacked (at most 4 deep). In a row, countdowns, spacers, badges, icons and steppers keep their own width and the other blocks share the rest (by their `width` where given). A row too wide for its pane (four buttons on a phone's side sheet) wraps onto more lines |
| `button` | the label (a template), `name`, `value` (a template, at most 64 bytes) | A button; the room gets `pane.button` with `button` = `name` and `value` |
| `choices` | a list binding, `name`, `columns` (1 to 4, default 2), `selected`, `correct` | Up to four answers (A to D, each with its own colour and shape). An item is text, or `{"text": ..., "value": ...}`; pressing sends `pane.button` with the item's value. `selected` (a binding, usually `me.answer`) marks the visitor's pick; once `correct` has a value the right answer gets a tick, a wrong pick a cross, the rest dim, and no more picks go out |
| `countdown` | a timer's name, `seconds` (its full length) | A ring with the time left on the room's clock; hidden while the timer is not running |
| `progress` | a number binding, `of` (a binding) | A bar: the number from 0 to 1, or out of `of` |
| `table` | a list binding, `columns` (1 to 8 keys), `titles` | Rows (at most 20) of objects or lists, the `columns` in order, under `titles` (one heading of plain text for each column; without them the keys show, capitalised, and `wsd validate` notes it) |
| `spacer` | dp, 0 to 200 | Empty space |
| `divider` | text (a template), or `""` | A line across; with text, the text sits in the middle of the line |
| `badge` | the label (a template) | A small pill; `style` picks its colour (`plain` grey, `accent` the space's colour, `warning` amber; default accent) |
| `icon` | an icon name, `size` (12 to 128 dp, default 24) | One of the app's icons, in the accent colour (below). A name the app doesn't have shows nothing |
| `each` | a list binding, `as` (default `item`), `blocks` | The blocks once for each item of the list (or of an object's values), stacked; at most 32 items show ([Lists and conditions](#lists-and-conditions)) |
| `stepper` | a name, `min`, `max` (whole numbers 0 to 999, default 1 and 9), `default` (default `min`) | A number the visitor sets with − and + (v0.3.1), such as how many seeds to buy. It stays in the app: a button sends it as `"value": "{{input.<name>}}"`. It starts again at `default` each time the pane shows ([Steppers](#steppers)) |
| `rating` | a name, `of` (3 to 5 stars, default 5), `selected`, `enabled` | A row of stars (0.4.0), such as a vote on a build. Tapping a star sends `pane.button` with `button` = the name and `value` = the stars (1 to `of`); `selected` (a binding, usually `me.my_vote`) fills the visitor's pick. With a mouse the stars light up under the pointer first; on a gamepad Left and Right move along them ([Ratings](#ratings)) |

### Layout

Every block may also have these fields (v0.3). Sizes are spacing steps, never pixels, so a pane looks the same at every UI size and on the wall or in a sheet:

| Field | Values | Does |
| --- | --- | --- |
| `pad` | a step, or a list of 1 to 4 steps in CSS order (`["sm", "lg"]` = top and bottom `sm`, sides `lg`) | Space inside the block, around its content |
| `align` | `start`, `center`, `end`, `fill` | Where the block sits across its parent. On `heading` and `text` it lines up the text instead, and the block still fills the width |
| `width` | 0.05 to 1 | In a row: the block's share of the row. Elsewhere: its share of the pane's width, placed by `align` |
| `style` | `plain`, `card`, `accent`, `warning` | A surface behind the block in the app's colours (with `pad`, default `lg`, inside it). On a badge it is the badge's colour. On a button it is its look (v0.3.1): `accent` filled for the main action, `plain` (or `card`) outlined for the others (Back, Not now, Bye), `warning` outlined red for a risky one. Without a `style`, the first button in a row is `accent` and the buttons after it `plain`; a button alone on its line is `accent` |
| `gap` | a step | Rows and columns only: space between their children (default `lg`) |
| `valign` | `top`, `center`, `bottom`, `fill` | Rows only: where the children sit up and down (default `fill`) |
| `if` | a condition | The block shows only while the condition holds ([Lists and conditions](#lists-and-conditions)) |
| `pin` | `bottom` | The document's own blocks only (not ones inside a row, column or each; v0.3.1): in the app's pane sheet the block stays under the scrolling part, so its buttons (Back, Bye) are always in reach however long the document is. On the pane in the world it stays where it is. Apps before 0.3.1 ignore it |

The steps are `none` 0, `xs` 4, `sm` 8, `md` 12, `lg` 16, `xl` 20, `xxl` 24, `p32` 32 and `p40` 40 dp. A wrong value is reported by `wsd validate` and ignored by the app (the block keeps its default).

```json
{ "row": [ { "icon": "trophy", "size": 40 }, { "heading": "Final scores" } ], "valign": "center", "gap": "md" },
{ "text": "**{{data.winner}}**", "style": "accent" },
{ "row": [ { "badge": "Round {{vars.round}}", "style": "plain" }, { "button": "Next", "name": "next", "align": "end" } ] },
{ "row": [ { "button": "Back", "name": "back", "style": "plain" }, { "button": "Bye", "name": "bye", "style": "plain" } ], "pin": "bottom" }
```

Icons a pane can use: the app's set in `client/ui/icons` (Lucide names), among them `star`, `trophy`, `timer`, `flag`, `coins`, `leaf`, `sprout`, `droplets`, `users`, `user`, `hand`, `sparkles`, `party-popper`, `check`, `circle-check`, `circle-x`, `info`, `triangle-alert`, `lock`, `house`, `hammer` and (0.4.0) `train-front`, `ticket`, `soup`, `gem`, `zap`, `newspaper` and `calendar`. A space can't bring its own.

At most 64 blocks, 1 024 bytes a text field and 4 096 bytes of text in all; the app also cuts the filled-in text at 4 096 bytes. A block the app does not know is skipped (a newer document still shows what an older app can draw), and `wsd validate` lists every problem.

### Bindings

Templates hold `{{path}}` and list, number and image fields name a path directly. A path is one of:

| Path | Value |
| --- | --- |
| `data.x` | The pane's data, set by `show_pane` and `set_pane` in the rules |
| `vars.x` | A room variable (not the `private` ones) |
| `state.x` | A state machine's current state |
| `me.x` | This visitor's own player variable |
| `item`, `item.x` | Inside an `each` block: the item, or one of its fields (or the name given by `as`) |
| `input.x` | The number of the stepper named `x` in this document (v0.3.1) |

A binding is a path, never an expression: the room's rules do the sums and put the result in `data`. A value with no value yet shows as "–"; whole numbers show without ".0"; values filled into Markdown show as written (a name with `*` in it stays a name).

### Steppers

A stepper is the only block whose value the visitor changes without asking the room. Its number reaches the room in a button's value, so a shop row is a stepper and a Buy button side by side:

```json
{ "row": [ { "text": "**Carrot**  \n5 coins each" },
           { "stepper": "carrot", "min": 1, "max": 9 },
           { "button": "Buy", "name": "buy_carrot", "value": "{{input.carrot}}" } ], "valign": "center" }
```

The rule reads the amount with `number(event.value, 1)` and checks it as it checks anything a visitor sends (here: at least 1, at most 9, no more than the coins cover). Apps before 0.3.1 leave the stepper out and send no number, which `number(event.value, 1)` turns into 1, so the button still buys one. `wsd validate` refuses an `{{input.x}}` with no stepper named `x` and notes a stepper no button reads.

### Ratings

A rating is a row of stars the visitor taps once, for votes such as the build yard's "Rate this build":

```json
{ "rating": "vote", "of": 5, "selected": "me.my_vote", "enabled": "vars.voting" }
```

The rule reads the stars with `number(event.value, 0)`, checks they are 1 to 5, and stores them, usually in the player variable that `selected` names so the stars stay filled. While `enabled` is false the stars show the pick but take no taps. Apps before 0.4.0 skip the block (the rest of the pane still shows), so a vote pane should say in its text that voting needs the new app. `wsd validate` refuses an `of` outside 3 to 5 and a `selected` that is not a binding.

### Lists and conditions

Game panes (v0.3) list things and change with them: a player's plots, a shop's stock, the seeds in a basket.

- **`each`** repeats its `blocks` for every item of a list binding. Inside, the item's name binds too: `{{item}}` is the item itself and `{{item.crop}}` one of its fields; `as` picks another name (`"as": "seed"`), so an `each` inside an `each` can reach both items. At most 32 items show, and the blocks inside count once towards the 64.
- **`if`** on any block shows it only while a condition holds; **`enabled`** on a `button` or `choices` greys it out until one does.
- A condition is a binding, or `!` and a binding: it holds when the value is `true`, a number other than 0, non-empty text, or a non-empty list or object. `"if": "!me.plots"` shows a block only while the visitor has no plots.

```json
{ "text": "No plots yet: buy one from Mabel", "if": "!me.plots" },
{ "each": "me.plots", "as": "plot", "blocks": [
  { "row": [
    { "text": "**{{plot.crop}}**, ready in {{plot.left}}" },
    { "button": "Harvest", "name": "harvest", "value": "{{plot.index}}", "enabled": "plot.ready" }
  ], "valign": "center" }
] }
```

As everywhere in panes, a condition is a path, not a sum: the rules work out `ready` or `left` and put them in the list.

## Showing, hiding and personal panes

Panes start hidden unless `logic.json` says `"visible": true`. The rules' `show_pane`, `hide_pane` and `set_pane` change a pane for everyone; with `"to": "player.id"` they change that one visitor's **personal** copy, which only they see, in a sheet that opens by itself. When the visitor closes that sheet (its X, a swipe, Back, or walking away) the room gets `pane.button` with `button` = `close` (v0.3.1): a rule that hides the pane on it means the pane needs no Close button of its own. Without such a rule the pane waits behind a button above the thumb buttons (named after the NPC for a conversation, else the pane's title) until the rules hide it. That button shows only while the visitor is near where the pane belongs: its NPC's talk range, its `focus` distance from its nodes, or, for a pane with neither, 4 m from where they stood when it opened (0.4.0). Walking or teleporting away sends `close` too, once, as closing the sheet does. A pane button press counts only while the pane shows to the one who pressed.

A personal copy is the place for what only one visitor may see, such as their own pick in a quiz: its data goes to them alone. A pane that is only ever personal needs no node; the app fetches its document when it first shows.

## In the app

- On the wall the document is drawn into a texture that changes only when the pane does. Countdowns and slides move four times a second, and only the 4 nearest panes on screen within 30 m update; the rest keep their last picture and catch up when they are near again.
- **Tap to read** (0.4.0): every pane drawn in the world offers "Read <its title>" as the interact prompt within 4 m (or its `focus`, if farther), like a button would; the nearest of that and the space's interactables wins. Pressing (E, the Interact pill, or a click with the mouse captured) opens the same document as a sheet, buttons included, and walking away closes it again. The pane in the world doesn't change, so spaces need nothing new.
- Tapping or clicking a pane (or walking within its `focus`) opens it in a side sheet, where its buttons and answers work with taps, clicks, Tab and Enter, and keys 1 to 4 pick an answer. With the mouse captured, a click on the pane in the middle of the view opens it.
- Without a room (offline, an old server) panes show as `logic.json` starts them, and a press says why nothing happens.
- A space has at most 32 panes, and their textures (size times `pixels_per_metre`) add up to at most 8 M pixels: `wsd validate` refuses more. The gallery's 17 artwork labels (`samples/gallery`) are static panes like this: a document with no data, `visible` from the start, no rules.
- Documents (at most 64 KB) and pictures come only from the space's own server, through the asset cache, and are read and decoded off the main thread.

## See also

- [logic.md](logic.md): the rules that fill panes and answer their buttons
- [performance.md](performance.md#panes-clientruntimepanes): what panes cost on a phone
- [schemas/pane.schema.json](schemas/pane.schema.json): the document schema for editor checking
