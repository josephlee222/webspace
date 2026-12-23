class_name Contract
extends RefCounted
## The limits, word lists and text patterns the app shares with the server,
## the core, the tools and the JSON schemas.
## Made from proto/contract.json by `python tools/build.py proto`. Do not edit.

# Files and names.
## characters of a name in logic, rules, panes and pieces, and of the name a visitor or an NPC shows
const MAX_NAME_LEN := 32
## bytes of a scene node's name in logic.json and rules
const MAX_NODE_NAME_LEN := 128
## bytes of a file's path inside a space
const MAX_PATH_BYTES := 256
## space.json
const MAX_MANIFEST_BYTES := 262144
## logic.json, rules.json and each data file
const MAX_LOGIC_FILE_BYTES := 262144
## an avatar file a visitor shares
const MAX_AVATAR_BYTES := 8388608

# Chunk streaming (docs/voxel-spaces.md, docs/authoring.md).
## chunks or districts of a space
const MAX_CHUNKS := 4096
## metres from a chunk's box it loads at
const DEFAULT_CHUNK_LOAD := 60.0
## a chunk is freed at its load distance times this, so it does not flicker at the edge
const CHUNK_FREE_FACTOR := 1.5
## most metres of a load or free distance
const MAX_CHUNK_RADIUS := 10000.0
## coarser chunks one chunk stands in for
const MAX_CHUNK_COVERS := 64

# Lights and sky.
## point lights, and spot lights, the Mobile renderer draws on one mesh
const MAX_LIGHTS_PER_MESH := 8
## spot lights of a space with shadows
const MAX_SHADOWED_LIGHTS := 2
## a sky picture
const MAX_SKY_BYTES := 33554432
## pixels of a sky picture's longer side
const MAX_SKY_SIDE := 8192

# Voxels.
## cubes a side of one .vox model
const MAX_VOX_SIDE := 256
## cells of a whole .vox file (2^26)
const MAX_VOX_CELLS := 67108864
## colours of a layer; 0 is empty
const MAX_VOX_COLOURS := 255
## different neon animations of a space
const MAX_NEON_ANIMS := 15
## times a second blink and flicker go: at or under 3 flashes (photosensitivity)
const MAX_NEON_FLASH := 3.0
## times a second pulse and scroll go
const MAX_NEON_SPEED := 4.0
## a source's triangle budget when it sets none: a full space on a 2020 phone
const DEFAULT_SPACE_TRIANGLES := 160000
## each district is held to a phone's budget alone
const MAX_DISTRICT_TRIANGLES := 160000
## collider boxes "collide": "auto" makes of a layer; more means the layer is decoration
const MAX_AUTO_BOXES := 2000
## metres from the floor to the top of a seat
const DEFAULT_SEAT_HEIGHT := 0.45

# Pictures on walls (docs/voxel-spaces.md).
## pictures of a space
const MAX_PICTURES := 32
## pixels the app shrinks a picture's longer side to
const PICTURE_SIDE := 1024
## pixels of a picture's longer side
const MAX_PICTURE_SIDE := 2048
## a picture's file
const MAX_PICTURE_BYTES := 4194304
## metres of a picture's longer side
const MIN_PICTURE_SIZE := 0.25
## metres of a picture's longer side
const MAX_PICTURE_SIZE := 12.0

# Traffic lanes.
## points of a lane's path
const MAX_LANE_POINTS := 64
## cars on a lane
const MAX_LANE_CARS := 256
## models of a lane
const MAX_LANE_MODELS := 4
## metres a second
const MIN_LANE_SPEED := 0.5
## metres a second
const MAX_LANE_SPEED := 80.0

# Portal styles (docs/portals.md).
## characters
const MAX_PORTAL_LABEL := 48
## repeats of a surface texture a second
const MAX_PORTAL_SCROLL := 4.0
## bytes of a style written as JSON text (Blender's custom properties are text)
const MAX_PORTAL_STYLE_TEXT := 4096
## an .ogg a style names
const MAX_PORTAL_SOUND_BYTES := 524288

# logic.json (docs/logic.md).
## things, lights, zones and so on, of each kind
const MAX_LOGIC_ENTRIES := 64
## scene nodes of a thing or light
const MAX_ENTRY_NODES := 32
## a light rules change
const MAX_LIGHT_ENERGY := 100.0
## characters of the text on an interact prompt
const MAX_PROMPT_LEN := 40
## metres
const DEFAULT_INTERACT_RANGE := 2.5
## metres
const MAX_INTERACT_RANGE := 10.0

# NPCs (docs/npcs.md).
## NPCs of a space
const MAX_NPCS := 32
## metres a second: walking
const DEFAULT_NPC_SPEED := 1.4
## metres a second
const MAX_NPC_SPEED := 6.0
## metres a visitor is noticed from
const MAX_NPC_NOTICE := 20.0
## bytes of a speech bubble
const MAX_NPC_SAY := 160
## points of a walking graph
const MAX_NAV_POINTS := 1024
## links of a walking graph
const MAX_NAV_LINKS := 8192

# Prop sets and HUD stats (docs/games.md).
## prop sets of a space
const MAX_SETS := 16
## items of a set
const MAX_SET_ITEMS := 256
## models of a set
const MAX_SET_MODELS := 16
## characters of an item's label
const MAX_SET_LABEL := 40
## metres from an item at which it is touched
const MAX_SET_TOUCH := 4.0
## stats a space declares
const MAX_HUD := 6
## stats shown at once: the first whose `if` holds
const MAX_HUD_SHOWN := 3
## characters of a stat's label
const MAX_HUD_LABEL := 24

# Build canvases (docs/logic.md).
## canvases of a space
const MAX_CANVASES := 32
## blocks a side
const MAX_CANVAS_SIDE := 32
## blocks of one canvas
const MAX_CANVAS_CELLS := 32768
## blocks of all of a space's canvases together
const MAX_ALL_CANVAS_CELLS := 131072
## visible faces of one canvas (two triangles each), so any build draws quickly on a phone
const MAX_CANVAS_FACES := 6000
## colours of a canvas's palette; 0 is empty
const MAX_CANVAS_COLOURS := 63
## named palettes of a space
const MAX_PALETTES := 16
## metres a block
const MIN_CANVAS_VOXEL := 0.0625
## metres a block
const MAX_CANVAS_VOXEL := 1.0
## metres from the canvas a builder may stand: an arm's reach plus a step back to see the whole thing
const DEFAULT_CANVAS_RANGE := 4.0
## blocks changed in one Build message (a drag is one message)
const MAX_BUILD_EDITS := 64
## one change in a Build message: the cell index (2 bytes, little-endian) and the colour (0 erases)
const BUILD_EDIT_BYTES := 3

# Panes (docs/panes.md).
## a pane document
const MAX_PANE_BYTES := 65536
## blocks of a document, those inside rows and columns too
const MAX_PANE_BLOCKS := 64
## rows and columns inside each other
const MAX_PANE_DEPTH := 4
## bytes of one text
const MAX_PANE_FIELD := 1024
## bytes of all of a pane's text, before and after bindings are filled
const MAX_PANE_TEXT := 4096
## bytes of a title, a button, a badge, a divider or a table's column title
const MAX_PANE_TITLE := 80
## bytes of the value a button sends
const MAX_PANE_VALUE := 64
## answers of a choices block, and its columns
const MAX_PANE_CHOICES := 4
## columns of a table
const MAX_PANE_COLUMNS := 8
## pictures of a slides block
const MAX_PANE_SLIDES := 16
## between slides
const MIN_PANE_SLIDE_SECONDS := 2
## between slides
const MAX_PANE_SLIDE_SECONDS := 60
## seconds of a countdown
const MAX_PANE_COUNTDOWN := 3600
## dp of a spacer
const MAX_PANE_SPACER := 200
## items of its list an each block shows
const MAX_PANE_EACH := 32
## a side of the pane in the world
const MIN_PANE_METRES := 0.25
## a side of the pane in the world
const MAX_PANE_METRES := 16.0
## of the pane's texture
const MIN_PANE_PIXELS_PER_METRE := 32
## of the pane's texture
const MAX_PANE_PIXELS_PER_METRE := 512
## of the pane's texture
const DEFAULT_PANE_PIXELS_PER_METRE := 256
## pixels a side of the pane's texture
const MAX_PANE_TEXTURE := 1024
## a block's share of the width it is in
const MIN_PANE_WIDTH := 0.05
## dp
const MIN_PANE_ICON := 12
## dp
const MAX_PANE_ICON := 128
## dp
const DEFAULT_PANE_ICON := 24
## a stepper counts from 0 to this
const MAX_PANE_STEPPER := 999
## a stepper's lowest number
const DEFAULT_PANE_STEPPER_MIN := 1
## a stepper's highest number
const DEFAULT_PANE_STEPPER_MAX := 9
## stars
const MIN_PANE_RATING := 3
## stars
const MAX_PANE_RATING := 5
## stars
const DEFAULT_PANE_RATING := 5

# Rules (docs/logic.md).
## rules of a space
const MAX_RULES := 500
## actions of a rule, nested ones too
const MAX_RULE_ACTIONS := 32
## named action lists
const MAX_PROCS := 64
## arguments of a proc
const MAX_PROC_ARGS := 8
## timers of a space
const MAX_TIMERS := 64
## bytes of a text in rules, and of a variable's
const MAX_TEXT_BYTES := 1024
## items of a list, keys of a map
const MAX_LIST_ITEMS := 256
## data files
const MAX_DATA_FILES := 8
## included rules files
const MAX_INCLUDES := 8
## state machines
const MAX_MACHINES := 16
## states of a machine
const MAX_MACHINE_STATES := 32
## keys of the data a rule gives a pane
const MAX_PANE_DATA := 32
## a player who left is remembered
const MAX_KEEP_SECONDS := 600.0
## saved data of a player who stays away is kept
const MAX_SAVED_KEEP_DAYS := 3650

# Pieces (docs/pieces.md).
## pieces of a space
const MAX_PIECES := 256
## characters; the name prefixes the names a piece makes
const MAX_PIECE_NAME := 16
## Then lines of one event or rule
const MAX_PIECE_STEPS := 6
## If lines of one event or rule
const MAX_PIECE_IFS := 3

# Games (docs/game-rules.md).
## characters of a game's title
const MAX_GAME_TITLE := 40
## teams of a game
const MAX_GAME_TEAMS := 4
## characters of a team's name
const MAX_TEAM_NAME := 16
## When, If, Then rules of a game
const MAX_GAME_RULES := 24
## counters of a game
const MAX_GAME_COUNTERS := 8
## zone pieces of a game
const MAX_GAME_ZONES := 32
## lives each player starts a round with
const MAX_GAME_LIVES := 20
## players a round may wait for
const MAX_GAME_PLAYERS := 16
## stand-in players in a draft
const MAX_STAND_INS := 7
## the score a game is played to
const MAX_GAME_TARGET := 10000
## the shortest round
const MIN_ROUND_SECONDS := 15.0
## the longest round: every round ends when its time is up
const MAX_ROUND_SECONDS := 3600.0
## seconds counted down before a round
const MAX_ROUND_WAIT := 60

# People.
## characters of a chat message
const MAX_CHAT_RUNES := 500
## characters of a report's note
const MAX_REPORT_NOTE := 500
## days a creator space's host can bring it back once deleted
const DELETED_SPACE_DAYS := 7

# Remixing (docs/creating.md).
## characters of a request to remix a space
const MAX_REMIX_MESSAGE := 200
## days until someone told Not now may ask to remix the space again
const REMIX_ASK_AGAIN_DAYS := 7
## spaces the credits of a remix name
const MAX_CREDITS := 16
## characters of a credited space's title
const MAX_CREDIT_TITLE := 64
## bytes of a credited space's address
const MAX_CREDIT_ADDRESS := 256

# Text (regular expressions).
## a name in logic, rules, panes and pieces (MaxNameLen)
const NAME_PATTERN := "[A-Za-z_][A-Za-z0-9_]{0,31}"
## a colour, #rrggbb
const COLOUR_PATTERN := "#[0-9A-Fa-f]{6}"
## an app version, for min_app
const VERSION_PATTERN := "[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}"
## a picture on a wall: a built-in one or a file of the space
const PICTURE_PATTERN := "(builtin:[a-z0-9_]{1,24}|pictures/[A-Za-z0-9_-]{1,48}\\.(png|jpg))"
## a built-in avatar
const AVATAR_PATTERN := "builtin:[a-z0-9_-]{1,32}"
## an icon of the app
const ICON_PATTERN := "[a-z0-9-]{1,40}"

# Portal styles (docs/portals.md).
const PORTAL_FRAMES := ["none", "arch", "ring", "door", "gate"]
const PORTAL_SURFACES := ["none", "clear", "swirl", "shimmer", "stars", "fire", "preview"]
const PORTAL_PARTICLES := ["none", "sparkles", "embers", "snow", "bubbles", "leaves"]
const PORTAL_TRANSITIONS := ["fade", "iris", "warp", "white", "ink"]
const PORTAL_ARRIVES := ["none", "ring", "sparkle"]
## built-in loops; an .ogg file works too
const PORTAL_SOUNDS := ["none", "chimes", "hum", "wind", "water"]
## built-in sounds; an .ogg file works too
const PORTAL_ENTER_SOUNDS := ["none", "whoosh", "bell", "pop"]
## file endings
const PORTAL_TEXTURE_TYPES := [".png", ".jpg", ".jpeg", ".ktx2"]

# Sky and look (docs/sky.md).
const SKY_PRESETS := ["day", "pastel", "sunset", "night", "overcast"]
## in the order the sky shader numbers them
const SKY_HORIZONS := ["none", "hills", "city", "trees"]
## drawn over a city horizon, which older apps keep; numbered after the horizons
const SKY_SKYLINES := ["megacity"]
const EDGE_STYLES := ["crisp", "smooth"]
## in the order the neon shader numbers them, from 1
const NEON_ANIMS := ["blink", "pulse", "scroll", "flicker"]

# Logic (docs/logic.md).
## in the order of the Emote message, from 1
const NPC_GESTURES := ["wave", "sit", "clap", "cheer"]
## how the app shows a pane: "dialogue" is a talk with an NPC, whose portrait and name head the sheet
const PANE_DISPLAYS := ["", "dialogue"]
## who builds before a rule changes it
const CANVAS_BUILDERS := ["nobody", "everyone"]

# Panes (docs/panes.md).
## in the order of the app's PaneBlockKind
const PANE_KINDS := [
	"heading", "text", "image", "slides", "row", "column", "button", "choices", "countdown", "progress", "table",
	"spacer", "divider", "badge", "icon", "each", "stepper", "rating",
]
## spacing, never pixels, so a pane looks right at every UI size
const PANE_STEPS := ["none", "xs", "sm", "md", "lg", "xl", "xxl", "p32", "p40"]
const PANE_ALIGNS := ["start", "center", "end", "fill"]
const PANE_V_ALIGNS := ["top", "center", "bottom", "fill"]
const PANE_STYLES := ["plain", "card", "accent", "warning"]
## a block that stays under the scroll in the app's pane sheet
const PANE_PINS := ["bottom"]

# Pieces (docs/pieces.md).
const PIECE_CATEGORIES := ["arrive", "signs", "light_sound", "people", "interactive", "games"]
const PIECE_PARAM_TYPES := [
	"text", "name", "address", "number", "int", "bool", "colour", "choice", "point", "points", "spawn", "piece",
	"avatar", "sound", "steps", "lines", "questions", "who", "team", "counter", "picture",
]
## names a parameter may not take
const PIECE_BUILTINS := [
	"name", "kind", "x", "y", "z", "yaw", "position", "i", "n", "owner", "player", "in_game", "teams",
	"team_colours", "home",
]

# Games (docs/game-rules.md).
## who wins a round: most points when the time is up, first to a score, last one standing, everyone together
const GAME_WINS := ["most", "first", "last", "together"]
## a round starts by itself once enough people are here, or when a rule or button starts it
const GAME_STARTS := ["auto", "button"]
## who a Then line is for; teams stands for team1 to team4 in a line's choices
const GAME_WHO := ["player", "team", "everyone", "teams", "score", "nobody"]

# voxspace.json (docs/voxel-spaces.md).
## the sections of "logic" that map names to entries, as in logic.json
const SOURCE_LOGIC_SECTIONS := ["things", "lights", "panes", "sounds", "portals"]
## what else "logic" may hold
const SOURCE_LOGIC_VALUES := ["hud", "game", "min_app", "palettes"]
## an npcs[] entry's, besides its name and place
const SOURCE_NPC_FIELDS := [
	"title", "avatar", "model", "speed", "prompt", "range", "notice", "look_at_players", "visible",
]
## a sets[] entry's, besides its name and models
const SOURCE_SET_FIELDS := [
	"positions", "grid", "yaw", "initial", "labels", "prompts", "range", "touch", "spin",
]
## a pictures[] entry's
const SOURCE_PICTURE_FIELDS := ["name", "file", "position", "yaw", "size", "frame", "lit"]
## a credits[] entry's
const SOURCE_CREDIT_FIELDS := ["title", "by", "address"]
## who may remix a creator space
const REMIX_WHO := ["nobody", "allowed", "anyone"]
## a canvases[] entry's, besides its name and place
const SOURCE_CANVAS_FIELDS := ["size", "voxel", "palette", "initial", "builders", "prompt", "range"]
## what a district's own source may hold: world, never logic
const DISTRICT_KEYS := [
	"format", "version", "budget", "materials", "layers", "lights", "colliders", "props", "traffic",
]

# People.
const REPORT_REASONS := ["spam", "harassment", "inappropriate", "cheating", "other"]
