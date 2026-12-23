// Code generated from proto/contract.json by build.py proto. DO NOT EDIT.

// Package contract holds the limits, word lists and text patterns the server
// shares with the app, the tools and the JSON schemas.
package contract

// Files and names.
const (
	MaxNameLen        = 32      // characters of a name in logic, rules, panes and pieces, and of the name a visitor or an NPC shows
	MaxNodeNameLen    = 128     // bytes of a scene node's name in logic.json and rules
	MaxPathBytes      = 256     // bytes of a file's path inside a space
	MaxManifestBytes  = 262144  // space.json
	MaxLogicFileBytes = 262144  // logic.json, rules.json and each data file
	MaxAvatarBytes    = 8388608 // an avatar file a visitor shares
)

// Chunk streaming (docs/voxel-spaces.md, docs/authoring.md).
const (
	MaxChunks        = 4096    // chunks or districts of a space
	DefaultChunkLoad = 60.0    // metres from a chunk's box it loads at
	ChunkFreeFactor  = 1.5     // a chunk is freed at its load distance times this, so it does not flicker at the edge
	MaxChunkRadius   = 10000.0 // most metres of a load or free distance
	MaxChunkCovers   = 64      // coarser chunks one chunk stands in for
)

// Lights and sky.
const (
	MaxLightsPerMesh  = 8        // point lights, and spot lights, the Mobile renderer draws on one mesh
	MaxShadowedLights = 2        // spot lights of a space with shadows
	MaxSkyBytes       = 33554432 // a sky picture
	MaxSkySide        = 8192     // pixels of a sky picture's longer side
)

// Voxels.
const (
	MaxVoxSide            = 256      // cubes a side of one .vox model
	MaxVoxCells           = 67108864 // cells of a whole .vox file (2^26)
	MaxVoxColours         = 255      // colours of a layer; 0 is empty
	MaxNeonAnims          = 15       // different neon animations of a space
	MaxNeonFlash          = 3.0      // times a second blink and flicker go: at or under 3 flashes (photosensitivity)
	MaxNeonSpeed          = 4.0      // times a second pulse and scroll go
	DefaultSpaceTriangles = 160000   // a source's triangle budget when it sets none: a full space on a 2020 phone
	MaxDistrictTriangles  = 160000   // each district is held to a phone's budget alone
	MaxAutoBoxes          = 2000     // collider boxes "collide": "auto" makes of a layer; more means the layer is decoration
	DefaultSeatHeight     = 0.45     // metres from the floor to the top of a seat
)

// Pictures on walls (docs/voxel-spaces.md).
const (
	MaxPictures     = 32      // pictures of a space
	PictureSide     = 1024    // pixels the app shrinks a picture's longer side to
	MaxPictureSide  = 2048    // pixels of a picture's longer side
	MaxPictureBytes = 4194304 // a picture's file
	MinPictureSize  = 0.25    // metres of a picture's longer side
	MaxPictureSize  = 12.0    // metres of a picture's longer side
)

// Traffic lanes.
const (
	MaxLanePoints = 64   // points of a lane's path
	MaxLaneCars   = 256  // cars on a lane
	MaxLaneModels = 4    // models of a lane
	MinLaneSpeed  = 0.5  // metres a second
	MaxLaneSpeed  = 80.0 // metres a second
)

// Portal styles (docs/portals.md).
const (
	MaxPortalLabel      = 48     // characters
	MaxPortalScroll     = 4.0    // repeats of a surface texture a second
	MaxPortalStyleText  = 4096   // bytes of a style written as JSON text (Blender's custom properties are text)
	MaxPortalSoundBytes = 524288 // an .ogg a style names
)

// logic.json (docs/logic.md).
const (
	MaxLogicEntries      = 64    // things, lights, zones and so on, of each kind
	MaxEntryNodes        = 32    // scene nodes of a thing or light
	MaxLightEnergy       = 100.0 // a light rules change
	MaxPromptLen         = 40    // characters of the text on an interact prompt
	DefaultInteractRange = 2.5   // metres
	MaxInteractRange     = 10.0  // metres
)

// NPCs (docs/npcs.md).
const (
	MaxNpcs         = 32   // NPCs of a space
	DefaultNpcSpeed = 1.4  // metres a second: walking
	MaxNpcSpeed     = 6.0  // metres a second
	MaxNpcNotice    = 20.0 // metres a visitor is noticed from
	MaxNpcSay       = 160  // bytes of a speech bubble
	MaxNavPoints    = 1024 // points of a walking graph
	MaxNavLinks     = 8192 // links of a walking graph
)

// Prop sets and HUD stats (docs/games.md).
const (
	MaxSets      = 16  // prop sets of a space
	MaxSetItems  = 256 // items of a set
	MaxSetModels = 16  // models of a set
	MaxSetLabel  = 40  // characters of an item's label
	MaxSetTouch  = 4.0 // metres from an item at which it is touched
	MaxHud       = 6   // stats a space declares
	MaxHudShown  = 3   // stats shown at once: the first whose `if` holds
	MaxHudLabel  = 24  // characters of a stat's label
)

// Build canvases (docs/logic.md).
const (
	MaxCanvases        = 32     // canvases of a space
	MaxCanvasSide      = 32     // blocks a side
	MaxCanvasCells     = 32768  // blocks of one canvas
	MaxAllCanvasCells  = 131072 // blocks of all of a space's canvases together
	MaxCanvasFaces     = 6000   // visible faces of one canvas (two triangles each), so any build draws quickly on a phone
	MaxCanvasColours   = 63     // colours of a canvas's palette; 0 is empty
	MaxPalettes        = 16     // named palettes of a space
	MinCanvasVoxel     = 0.0625 // metres a block
	MaxCanvasVoxel     = 1.0    // metres a block
	DefaultCanvasRange = 4.0    // metres from the canvas a builder may stand: an arm's reach plus a step back to see the whole thing
	MaxBuildEdits      = 64     // blocks changed in one Build message (a drag is one message)
	BuildEditBytes     = 3      // one change in a Build message: the cell index (2 bytes, little-endian) and the colour (0 erases)
)

// Panes (docs/panes.md).
const (
	MaxPaneBytes              = 65536 // a pane document
	MaxPaneBlocks             = 64    // blocks of a document, those inside rows and columns too
	MaxPaneDepth              = 4     // rows and columns inside each other
	MaxPaneField              = 1024  // bytes of one text
	MaxPaneText               = 4096  // bytes of all of a pane's text, before and after bindings are filled
	MaxPaneTitle              = 80    // bytes of a title, a button, a badge, a divider or a table's column title
	MaxPaneValue              = 64    // bytes of the value a button sends
	MaxPaneChoices            = 4     // answers of a choices block, and its columns
	MaxPaneColumns            = 8     // columns of a table
	MaxPaneSlides             = 16    // pictures of a slides block
	MinPaneSlideSeconds       = 2     // between slides
	MaxPaneSlideSeconds       = 60    // between slides
	MaxPaneCountdown          = 3600  // seconds of a countdown
	MaxPaneSpacer             = 200   // dp of a spacer
	MaxPaneEach               = 32    // items of its list an each block shows
	MinPaneMetres             = 0.25  // a side of the pane in the world
	MaxPaneMetres             = 16.0  // a side of the pane in the world
	MinPanePixelsPerMetre     = 32    // of the pane's texture
	MaxPanePixelsPerMetre     = 512   // of the pane's texture
	DefaultPanePixelsPerMetre = 256   // of the pane's texture
	MaxPaneTexture            = 1024  // pixels a side of the pane's texture
	MinPaneWidth              = 0.05  // a block's share of the width it is in
	MinPaneIcon               = 12    // dp
	MaxPaneIcon               = 128   // dp
	DefaultPaneIcon           = 24    // dp
	MaxPaneStepper            = 999   // a stepper counts from 0 to this
	DefaultPaneStepperMin     = 1     // a stepper's lowest number
	DefaultPaneStepperMax     = 9     // a stepper's highest number
	MinPaneRating             = 3     // stars
	MaxPaneRating             = 5     // stars
	DefaultPaneRating         = 5     // stars
)

// Rules (docs/logic.md).
const (
	MaxRules         = 500   // rules of a space
	MaxRuleActions   = 32    // actions of a rule, nested ones too
	MaxProcs         = 64    // named action lists
	MaxProcArgs      = 8     // arguments of a proc
	MaxTimers        = 64    // timers of a space
	MaxTextBytes     = 1024  // bytes of a text in rules, and of a variable's
	MaxListItems     = 256   // items of a list, keys of a map
	MaxDataFiles     = 8     // data files
	MaxIncludes      = 8     // included rules files
	MaxMachines      = 16    // state machines
	MaxMachineStates = 32    // states of a machine
	MaxPaneData      = 32    // keys of the data a rule gives a pane
	MaxKeepSeconds   = 600.0 // a player who left is remembered
	MaxSavedKeepDays = 3650  // saved data of a player who stays away is kept
)

// Pieces (docs/pieces.md).
const (
	MaxPieces     = 256 // pieces of a space
	MaxPieceName  = 16  // characters; the name prefixes the names a piece makes
	MaxPieceSteps = 6   // Then lines of one event or rule
	MaxPieceIfs   = 3   // If lines of one event or rule
)

// Games (docs/game-rules.md).
const (
	MaxGameTitle    = 40     // characters of a game's title
	MaxGameTeams    = 4      // teams of a game
	MaxTeamName     = 16     // characters of a team's name
	MaxGameRules    = 24     // When, If, Then rules of a game
	MaxGameCounters = 8      // counters of a game
	MaxGameZones    = 32     // zone pieces of a game
	MaxGameLives    = 20     // lives each player starts a round with
	MaxGamePlayers  = 16     // players a round may wait for
	MaxStandIns     = 7      // stand-in players in a draft
	MaxGameTarget   = 10000  // the score a game is played to
	MinRoundSeconds = 15.0   // the shortest round
	MaxRoundSeconds = 3600.0 // the longest round: every round ends when its time is up
	MaxRoundWait    = 60     // seconds counted down before a round
)

// People.
const (
	MaxChatRunes     = 500 // characters of a chat message
	MaxReportNote    = 500 // characters of a report's note
	DeletedSpaceDays = 7   // days a creator space's host can bring it back once deleted
)

// Remixing (docs/creating.md).
const (
	MaxRemixMessage   = 200 // characters of a request to remix a space
	RemixAskAgainDays = 7   // days until someone told Not now may ask to remix the space again
	MaxCredits        = 16  // spaces the credits of a remix name
	MaxCreditTitle    = 64  // characters of a credited space's title
	MaxCreditAddress  = 256 // bytes of a credited space's address
)

// Text (regular expressions).
const (
	NamePattern    = `[A-Za-z_][A-Za-z0-9_]{0,31}`                                       // a name in logic, rules, panes and pieces (MaxNameLen)
	ColourPattern  = `#[0-9A-Fa-f]{6}`                                                   // a colour, #rrggbb
	VersionPattern = `[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}`                                // an app version, for min_app
	PicturePattern = `(builtin:[a-z0-9_]{1,24}|pictures/[A-Za-z0-9_-]{1,48}\.(png|jpg))` // a picture on a wall: a built-in one or a file of the space
	AvatarPattern  = `builtin:[a-z0-9_-]{1,32}`                                          // a built-in avatar
	IconPattern    = `[a-z0-9-]{1,40}`                                                   // an icon of the app
)

// Portal styles (docs/portals.md).
var (
	PortalFrames      = []string{"none", "arch", "ring", "door", "gate"}
	PortalSurfaces    = []string{"none", "clear", "swirl", "shimmer", "stars", "fire", "preview"}
	PortalParticles   = []string{"none", "sparkles", "embers", "snow", "bubbles", "leaves"}
	PortalTransitions = []string{"fade", "iris", "warp", "white", "ink"}
	PortalArrives     = []string{"none", "ring", "sparkle"}
	// PortalSounds: built-in loops; an .ogg file works too
	PortalSounds = []string{"none", "chimes", "hum", "wind", "water"}
	// PortalEnterSounds: built-in sounds; an .ogg file works too
	PortalEnterSounds = []string{"none", "whoosh", "bell", "pop"}
	// PortalTextureTypes: file endings
	PortalTextureTypes = []string{".png", ".jpg", ".jpeg", ".ktx2"}
)

// Sky and look (docs/sky.md).
var (
	SkyPresets = []string{"day", "pastel", "sunset", "night", "overcast"}
	// SkyHorizons: in the order the sky shader numbers them
	SkyHorizons = []string{"none", "hills", "city", "trees"}
	// SkySkylines: drawn over a city horizon, which older apps keep; numbered after the horizons
	SkySkylines = []string{"megacity"}
	EdgeStyles  = []string{"crisp", "smooth"}
	// NeonAnims: in the order the neon shader numbers them, from 1
	NeonAnims = []string{"blink", "pulse", "scroll", "flicker"}
)

// Logic (docs/logic.md).
var (
	// NpcGestures: in the order of the Emote message, from 1
	NpcGestures = []string{"wave", "sit", "clap", "cheer"}
	// PaneDisplays: how the app shows a pane: "dialogue" is a talk with an NPC, whose portrait and name head the sheet
	PaneDisplays = []string{"", "dialogue"}
	// CanvasBuilders: who builds before a rule changes it
	CanvasBuilders = []string{"nobody", "everyone"}
)

// Panes (docs/panes.md).
var (
	// PaneKinds: in the order of the app's PaneBlockKind
	PaneKinds = []string{
		"heading", "text", "image", "slides", "row", "column", "button", "choices", "countdown", "progress",
		"table", "spacer", "divider", "badge", "icon", "each", "stepper", "rating",
	}
	// PaneSteps: spacing, never pixels, so a pane looks right at every UI size
	PaneSteps   = []string{"none", "xs", "sm", "md", "lg", "xl", "xxl", "p32", "p40"}
	PaneAligns  = []string{"start", "center", "end", "fill"}
	PaneVAligns = []string{"top", "center", "bottom", "fill"}
	PaneStyles  = []string{"plain", "card", "accent", "warning"}
	// PanePins: a block that stays under the scroll in the app's pane sheet
	PanePins = []string{"bottom"}
)

// Pieces (docs/pieces.md).
var (
	PieceCategories = []string{"arrive", "signs", "light_sound", "people", "interactive", "games"}
	PieceParamTypes = []string{
		"text", "name", "address", "number", "int", "bool", "colour", "choice", "point", "points", "spawn", "piece",
		"avatar", "sound", "steps", "lines", "questions", "who", "team", "counter", "picture",
	}
	// PieceBuiltins: names a parameter may not take
	PieceBuiltins = []string{
		"name", "kind", "x", "y", "z", "yaw", "position", "i", "n", "owner", "player", "in_game", "teams",
		"team_colours", "home",
	}
)

// Games (docs/game-rules.md).
var (
	// GameWins: who wins a round: most points when the time is up, first to a score, last one standing, everyone together
	GameWins = []string{"most", "first", "last", "together"}
	// GameStarts: a round starts by itself once enough people are here, or when a rule or button starts it
	GameStarts = []string{"auto", "button"}
	// GameWho: who a Then line is for; teams stands for team1 to team4 in a line's choices
	GameWho = []string{"player", "team", "everyone", "teams", "score", "nobody"}
)

// voxspace.json (docs/voxel-spaces.md).
var (
	// SourceLogicSections: the sections of "logic" that map names to entries, as in logic.json
	SourceLogicSections = []string{"things", "lights", "panes", "sounds", "portals"}
	// SourceLogicValues: what else "logic" may hold
	SourceLogicValues = []string{"hud", "game", "min_app", "palettes"}
	// SourceNpcFields: an npcs[] entry's, besides its name and place
	SourceNpcFields = []string{
		"title", "avatar", "model", "speed", "prompt", "range", "notice", "look_at_players", "visible",
	}
	// SourceSetFields: a sets[] entry's, besides its name and models
	SourceSetFields = []string{
		"positions", "grid", "yaw", "initial", "labels", "prompts", "range", "touch", "spin",
	}
	// SourcePictureFields: a pictures[] entry's
	SourcePictureFields = []string{"name", "file", "position", "yaw", "size", "frame", "lit"}
	// SourceCreditFields: a credits[] entry's
	SourceCreditFields = []string{"title", "by", "address"}
	// RemixWho: who may remix a creator space
	RemixWho = []string{"nobody", "allowed", "anyone"}
	// SourceCanvasFields: a canvases[] entry's, besides its name and place
	SourceCanvasFields = []string{"size", "voxel", "palette", "initial", "builders", "prompt", "range"}
	// DistrictKeys: what a district's own source may hold: world, never logic
	DistrictKeys = []string{
		"format", "version", "budget", "materials", "layers", "lights", "colliders", "props", "traffic",
	}
)

// People.
var (
	ReportReasons = []string{"spam", "harassment", "inappropriate", "cheating", "other"}
)
