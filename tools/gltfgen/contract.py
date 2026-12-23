"""The limits, word lists and text patterns the voxel kit shares with the
server, the app and the JSON schemas.
Made from proto/contract.json by `python tools/build.py proto`. Do not edit."""

# Files and names.
MAX_NAME_LEN = 32  # characters of a name in logic, rules, panes and pieces, and of the name a visitor or an NPC shows
MAX_NODE_NAME_LEN = 128  # bytes of a scene node's name in logic.json and rules
MAX_PATH_BYTES = 256  # bytes of a file's path inside a space
MAX_MANIFEST_BYTES = 262144  # space.json
MAX_LOGIC_FILE_BYTES = 262144  # logic.json, rules.json and each data file
MAX_AVATAR_BYTES = 8388608  # an avatar file a visitor shares

# Chunk streaming (docs/voxel-spaces.md, docs/authoring.md).
MAX_CHUNKS = 4096  # chunks or districts of a space
DEFAULT_CHUNK_LOAD = 60.0  # metres from a chunk's box it loads at
CHUNK_FREE_FACTOR = 1.5  # a chunk is freed at its load distance times this, so it does not flicker at the edge
MAX_CHUNK_RADIUS = 10000.0  # most metres of a load or free distance
MAX_CHUNK_COVERS = 64  # coarser chunks one chunk stands in for

# Lights and sky.
MAX_LIGHTS_PER_MESH = 8  # point lights, and spot lights, the Mobile renderer draws on one mesh
MAX_SHADOWED_LIGHTS = 2  # spot lights of a space with shadows
MAX_SKY_BYTES = 33554432  # a sky picture
MAX_SKY_SIDE = 8192  # pixels of a sky picture's longer side

# Voxels.
MAX_VOX_SIDE = 256  # cubes a side of one .vox model
MAX_VOX_CELLS = 67108864  # cells of a whole .vox file (2^26)
MAX_VOX_COLOURS = 255  # colours of a layer; 0 is empty
MAX_NEON_ANIMS = 15  # different neon animations of a space
MAX_NEON_FLASH = 3.0  # times a second blink and flicker go: at or under 3 flashes (photosensitivity)
MAX_NEON_SPEED = 4.0  # times a second pulse and scroll go
DEFAULT_SPACE_TRIANGLES = 160000  # a source's triangle budget when it sets none: a full space on a 2020 phone
MAX_DISTRICT_TRIANGLES = 160000  # each district is held to a phone's budget alone
MAX_AUTO_BOXES = 2000  # collider boxes "collide": "auto" makes of a layer; more means the layer is decoration
DEFAULT_SEAT_HEIGHT = 0.45  # metres from the floor to the top of a seat

# Pictures on walls (docs/voxel-spaces.md).
MAX_PICTURES = 32  # pictures of a space
PICTURE_SIDE = 1024  # pixels the app shrinks a picture's longer side to
MAX_PICTURE_SIDE = 2048  # pixels of a picture's longer side
MAX_PICTURE_BYTES = 4194304  # a picture's file
MIN_PICTURE_SIZE = 0.25  # metres of a picture's longer side
MAX_PICTURE_SIZE = 12.0  # metres of a picture's longer side

# Traffic lanes.
MAX_LANE_POINTS = 64  # points of a lane's path
MAX_LANE_CARS = 256  # cars on a lane
MAX_LANE_MODELS = 4  # models of a lane
MIN_LANE_SPEED = 0.5  # metres a second
MAX_LANE_SPEED = 80.0  # metres a second

# Portal styles (docs/portals.md).
MAX_PORTAL_LABEL = 48  # characters
MAX_PORTAL_SCROLL = 4.0  # repeats of a surface texture a second
MAX_PORTAL_STYLE_TEXT = 4096  # bytes of a style written as JSON text (Blender's custom properties are text)
MAX_PORTAL_SOUND_BYTES = 524288  # an .ogg a style names

# logic.json (docs/logic.md).
MAX_LOGIC_ENTRIES = 64  # things, lights, zones and so on, of each kind
MAX_ENTRY_NODES = 32  # scene nodes of a thing or light
MAX_LIGHT_ENERGY = 100.0  # a light rules change
MAX_PROMPT_LEN = 40  # characters of the text on an interact prompt
DEFAULT_INTERACT_RANGE = 2.5  # metres
MAX_INTERACT_RANGE = 10.0  # metres

# NPCs (docs/npcs.md).
MAX_NPCS = 32  # NPCs of a space
DEFAULT_NPC_SPEED = 1.4  # metres a second: walking
MAX_NPC_SPEED = 6.0  # metres a second
MAX_NPC_NOTICE = 20.0  # metres a visitor is noticed from
MAX_NPC_SAY = 160  # bytes of a speech bubble
MAX_NAV_POINTS = 1024  # points of a walking graph
MAX_NAV_LINKS = 8192  # links of a walking graph

# Prop sets and HUD stats (docs/games.md).
MAX_SETS = 16  # prop sets of a space
MAX_SET_ITEMS = 256  # items of a set
MAX_SET_MODELS = 16  # models of a set
MAX_SET_LABEL = 40  # characters of an item's label
MAX_SET_TOUCH = 4.0  # metres from an item at which it is touched
MAX_HUD = 6  # stats a space declares
MAX_HUD_SHOWN = 3  # stats shown at once: the first whose `if` holds
MAX_HUD_LABEL = 24  # characters of a stat's label

# Build canvases (docs/logic.md).
MAX_CANVASES = 32  # canvases of a space
MAX_CANVAS_SIDE = 32  # blocks a side
MAX_CANVAS_CELLS = 32768  # blocks of one canvas
MAX_ALL_CANVAS_CELLS = 131072  # blocks of all of a space's canvases together
MAX_CANVAS_FACES = 6000  # visible faces of one canvas (two triangles each), so any build draws quickly on a phone
MAX_CANVAS_COLOURS = 63  # colours of a canvas's palette; 0 is empty
MAX_PALETTES = 16  # named palettes of a space
MIN_CANVAS_VOXEL = 0.0625  # metres a block
MAX_CANVAS_VOXEL = 1.0  # metres a block
DEFAULT_CANVAS_RANGE = 4.0  # metres from the canvas a builder may stand: an arm's reach plus a step back to see the whole thing
MAX_BUILD_EDITS = 64  # blocks changed in one Build message (a drag is one message)
BUILD_EDIT_BYTES = 3  # one change in a Build message: the cell index (2 bytes, little-endian) and the colour (0 erases)

# Panes (docs/panes.md).
MAX_PANE_BYTES = 65536  # a pane document
MAX_PANE_BLOCKS = 64  # blocks of a document, those inside rows and columns too
MAX_PANE_DEPTH = 4  # rows and columns inside each other
MAX_PANE_FIELD = 1024  # bytes of one text
MAX_PANE_TEXT = 4096  # bytes of all of a pane's text, before and after bindings are filled
MAX_PANE_TITLE = 80  # bytes of a title, a button, a badge, a divider or a table's column title
MAX_PANE_VALUE = 64  # bytes of the value a button sends
MAX_PANE_CHOICES = 4  # answers of a choices block, and its columns
MAX_PANE_COLUMNS = 8  # columns of a table
MAX_PANE_SLIDES = 16  # pictures of a slides block
MIN_PANE_SLIDE_SECONDS = 2  # between slides
MAX_PANE_SLIDE_SECONDS = 60  # between slides
MAX_PANE_COUNTDOWN = 3600  # seconds of a countdown
MAX_PANE_SPACER = 200  # dp of a spacer
MAX_PANE_EACH = 32  # items of its list an each block shows
MIN_PANE_METRES = 0.25  # a side of the pane in the world
MAX_PANE_METRES = 16.0  # a side of the pane in the world
MIN_PANE_PIXELS_PER_METRE = 32  # of the pane's texture
MAX_PANE_PIXELS_PER_METRE = 512  # of the pane's texture
DEFAULT_PANE_PIXELS_PER_METRE = 256  # of the pane's texture
MAX_PANE_TEXTURE = 1024  # pixels a side of the pane's texture
MIN_PANE_WIDTH = 0.05  # a block's share of the width it is in
MIN_PANE_ICON = 12  # dp
MAX_PANE_ICON = 128  # dp
DEFAULT_PANE_ICON = 24  # dp
MAX_PANE_STEPPER = 999  # a stepper counts from 0 to this
DEFAULT_PANE_STEPPER_MIN = 1  # a stepper's lowest number
DEFAULT_PANE_STEPPER_MAX = 9  # a stepper's highest number
MIN_PANE_RATING = 3  # stars
MAX_PANE_RATING = 5  # stars
DEFAULT_PANE_RATING = 5  # stars

# Rules (docs/logic.md).
MAX_RULES = 500  # rules of a space
MAX_RULE_ACTIONS = 32  # actions of a rule, nested ones too
MAX_PROCS = 64  # named action lists
MAX_PROC_ARGS = 8  # arguments of a proc
MAX_TIMERS = 64  # timers of a space
MAX_TEXT_BYTES = 1024  # bytes of a text in rules, and of a variable's
MAX_LIST_ITEMS = 256  # items of a list, keys of a map
MAX_DATA_FILES = 8  # data files
MAX_INCLUDES = 8  # included rules files
MAX_MACHINES = 16  # state machines
MAX_MACHINE_STATES = 32  # states of a machine
MAX_PANE_DATA = 32  # keys of the data a rule gives a pane
MAX_KEEP_SECONDS = 600.0  # a player who left is remembered
MAX_SAVED_KEEP_DAYS = 3650  # saved data of a player who stays away is kept

# Pieces (docs/pieces.md).
MAX_PIECES = 256  # pieces of a space
MAX_PIECE_NAME = 16  # characters; the name prefixes the names a piece makes
MAX_PIECE_STEPS = 6  # Then lines of one event or rule
MAX_PIECE_IFS = 3  # If lines of one event or rule

# Games (docs/game-rules.md).
MAX_GAME_TITLE = 40  # characters of a game's title
MAX_GAME_TEAMS = 4  # teams of a game
MAX_TEAM_NAME = 16  # characters of a team's name
MAX_GAME_RULES = 24  # When, If, Then rules of a game
MAX_GAME_COUNTERS = 8  # counters of a game
MAX_GAME_ZONES = 32  # zone pieces of a game
MAX_GAME_LIVES = 20  # lives each player starts a round with
MAX_GAME_PLAYERS = 16  # players a round may wait for
MAX_STAND_INS = 7  # stand-in players in a draft
MAX_GAME_TARGET = 10000  # the score a game is played to
MIN_ROUND_SECONDS = 15.0  # the shortest round
MAX_ROUND_SECONDS = 3600.0  # the longest round: every round ends when its time is up
MAX_ROUND_WAIT = 60  # seconds counted down before a round

# People.
MAX_CHAT_RUNES = 500  # characters of a chat message
MAX_REPORT_NOTE = 500  # characters of a report's note
DELETED_SPACE_DAYS = 7  # days a creator space's host can bring it back once deleted

# Remixing (docs/creating.md).
MAX_REMIX_MESSAGE = 200  # characters of a request to remix a space
REMIX_ASK_AGAIN_DAYS = 7  # days until someone told Not now may ask to remix the space again
MAX_CREDITS = 16  # spaces the credits of a remix name
MAX_CREDIT_TITLE = 64  # characters of a credited space's title
MAX_CREDIT_ADDRESS = 256  # bytes of a credited space's address

# Portal styles (docs/portals.md).
PORTAL_FRAMES = ["none", "arch", "ring", "door", "gate"]
PORTAL_SURFACES = ["none", "clear", "swirl", "shimmer", "stars", "fire", "preview"]
PORTAL_PARTICLES = ["none", "sparkles", "embers", "snow", "bubbles", "leaves"]
PORTAL_TRANSITIONS = ["fade", "iris", "warp", "white", "ink"]
PORTAL_ARRIVES = ["none", "ring", "sparkle"]
# built-in loops; an .ogg file works too
PORTAL_SOUNDS = ["none", "chimes", "hum", "wind", "water"]
# built-in sounds; an .ogg file works too
PORTAL_ENTER_SOUNDS = ["none", "whoosh", "bell", "pop"]
# file endings
PORTAL_TEXTURE_TYPES = [".png", ".jpg", ".jpeg", ".ktx2"]

# Sky and look (docs/sky.md).
SKY_PRESETS = ["day", "pastel", "sunset", "night", "overcast"]
# in the order the sky shader numbers them
SKY_HORIZONS = ["none", "hills", "city", "trees"]
# drawn over a city horizon, which older apps keep; numbered after the horizons
SKY_SKYLINES = ["megacity"]
EDGE_STYLES = ["crisp", "smooth"]
# in the order the neon shader numbers them, from 1
NEON_ANIMS = ["blink", "pulse", "scroll", "flicker"]

# Logic (docs/logic.md).
# in the order of the Emote message, from 1
NPC_GESTURES = ["wave", "sit", "clap", "cheer"]
# how the app shows a pane: "dialogue" is a talk with an NPC, whose portrait and name head the sheet
PANE_DISPLAYS = ["", "dialogue"]
# who builds before a rule changes it
CANVAS_BUILDERS = ["nobody", "everyone"]

# Panes (docs/panes.md).
# in the order of the app's PaneBlockKind
PANE_KINDS = [
    "heading", "text", "image", "slides", "row", "column", "button", "choices", "countdown", "progress",
    "table", "spacer", "divider", "badge", "icon", "each", "stepper", "rating",
]
# spacing, never pixels, so a pane looks right at every UI size
PANE_STEPS = ["none", "xs", "sm", "md", "lg", "xl", "xxl", "p32", "p40"]
PANE_ALIGNS = ["start", "center", "end", "fill"]
PANE_V_ALIGNS = ["top", "center", "bottom", "fill"]
PANE_STYLES = ["plain", "card", "accent", "warning"]
# a block that stays under the scroll in the app's pane sheet
PANE_PINS = ["bottom"]

# Pieces (docs/pieces.md).
PIECE_CATEGORIES = ["arrive", "signs", "light_sound", "people", "interactive", "games"]
PIECE_PARAM_TYPES = [
    "text", "name", "address", "number", "int", "bool", "colour", "choice", "point", "points", "spawn",
    "piece", "avatar", "sound", "steps", "lines", "questions", "who", "team", "counter", "picture",
]
# names a parameter may not take
PIECE_BUILTINS = [
    "name", "kind", "x", "y", "z", "yaw", "position", "i", "n", "owner", "player", "in_game", "teams",
    "team_colours", "home",
]

# Games (docs/game-rules.md).
# who wins a round: most points when the time is up, first to a score, last one standing, everyone together
GAME_WINS = ["most", "first", "last", "together"]
# a round starts by itself once enough people are here, or when a rule or button starts it
GAME_STARTS = ["auto", "button"]
# who a Then line is for; teams stands for team1 to team4 in a line's choices
GAME_WHO = ["player", "team", "everyone", "teams", "score", "nobody"]

# voxspace.json (docs/voxel-spaces.md).
# the sections of "logic" that map names to entries, as in logic.json
SOURCE_LOGIC_SECTIONS = ["things", "lights", "panes", "sounds", "portals"]
# what else "logic" may hold
SOURCE_LOGIC_VALUES = ["hud", "game", "min_app", "palettes"]
# an npcs[] entry's, besides its name and place
SOURCE_NPC_FIELDS = [
    "title", "avatar", "model", "speed", "prompt", "range", "notice", "look_at_players", "visible",
]
# a sets[] entry's, besides its name and models
SOURCE_SET_FIELDS = ["positions", "grid", "yaw", "initial", "labels", "prompts", "range", "touch", "spin"]
# a pictures[] entry's
SOURCE_PICTURE_FIELDS = ["name", "file", "position", "yaw", "size", "frame", "lit"]
# a credits[] entry's
SOURCE_CREDIT_FIELDS = ["title", "by", "address"]
# who may remix a creator space
REMIX_WHO = ["nobody", "allowed", "anyone"]
# a canvases[] entry's, besides its name and place
SOURCE_CANVAS_FIELDS = ["size", "voxel", "palette", "initial", "builders", "prompt", "range"]
# what a district's own source may hold: world, never logic
DISTRICT_KEYS = [
    "format", "version", "budget", "materials", "layers", "lights", "colliders", "props", "traffic",
]

# People.
REPORT_REASONS = ["spam", "harassment", "inappropriate", "cheating", "other"]

# Text (regular expressions).
NAME_PATTERN = r"[A-Za-z_][A-Za-z0-9_]{0,31}"  # a name in logic, rules, panes and pieces (MaxNameLen)
COLOUR_PATTERN = r"#[0-9A-Fa-f]{6}"  # a colour, #rrggbb
VERSION_PATTERN = r"[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}"  # an app version, for min_app
PICTURE_PATTERN = r"(builtin:[a-z0-9_]{1,24}|pictures/[A-Za-z0-9_-]{1,48}\.(png|jpg))"  # a picture on a wall: a built-in one or a file of the space
AVATAR_PATTERN = r"builtin:[a-z0-9_-]{1,32}"  # a built-in avatar
ICON_PATTERN = r"[a-z0-9-]{1,40}"  # an icon of the app
