// Made from proto/contract.json by `python tools/build.py proto`. Do not edit.
#pragma once

#include <cstddef>
#include <cstdint>

namespace webspace::contract {

// Files and names.
inline constexpr size_t kMaxNameLen = 32;  // characters of a name in logic, rules, panes and pieces, and of the name a visitor or an NPC shows
inline constexpr int kMaxNodeNameLen = 128;  // bytes of a scene node's name in logic.json and rules
inline constexpr size_t kMaxPathBytes = 256;  // bytes of a file's path inside a space
inline constexpr size_t kMaxManifestBytes = 262144;  // space.json
inline constexpr int kMaxLogicFileBytes = 262144;  // logic.json, rules.json and each data file
inline constexpr uint64_t kMaxAvatarBytes = 8388608;  // an avatar file a visitor shares

// Chunk streaming (docs/voxel-spaces.md, docs/authoring.md).
inline constexpr size_t kMaxChunks = 4096;  // chunks or districts of a space
inline constexpr double kDefaultChunkLoad = 60.0;  // metres from a chunk's box it loads at
inline constexpr double kChunkFreeFactor = 1.5;  // a chunk is freed at its load distance times this, so it does not flicker at the edge
inline constexpr double kMaxChunkRadius = 10000.0;  // most metres of a load or free distance
inline constexpr size_t kMaxChunkCovers = 64;  // coarser chunks one chunk stands in for

// Lights and sky.
inline constexpr int kMaxLightsPerMesh = 8;  // point lights, and spot lights, the Mobile renderer draws on one mesh
inline constexpr int kMaxShadowedLights = 2;  // spot lights of a space with shadows
inline constexpr int kMaxSkyBytes = 33554432;  // a sky picture
inline constexpr int kMaxSkySide = 8192;  // pixels of a sky picture's longer side

// Voxels.
inline constexpr int kMaxVoxSide = 256;  // cubes a side of one .vox model
inline constexpr int64_t kMaxVoxCells = 67108864;  // cells of a whole .vox file (2^26)
inline constexpr int kMaxVoxColours = 255;  // colours of a layer; 0 is empty
inline constexpr int kMaxNeonAnims = 15;  // different neon animations of a space
inline constexpr double kMaxNeonFlash = 3.0;  // times a second blink and flicker go: at or under 3 flashes (photosensitivity)
inline constexpr double kMaxNeonSpeed = 4.0;  // times a second pulse and scroll go
inline constexpr int kDefaultSpaceTriangles = 160000;  // a source's triangle budget when it sets none: a full space on a 2020 phone
inline constexpr int kMaxDistrictTriangles = 160000;  // each district is held to a phone's budget alone
inline constexpr int kMaxAutoBoxes = 2000;  // collider boxes "collide": "auto" makes of a layer; more means the layer is decoration
inline constexpr double kDefaultSeatHeight = 0.45;  // metres from the floor to the top of a seat

// Pictures on walls (docs/voxel-spaces.md).
inline constexpr int kMaxPictures = 32;  // pictures of a space
inline constexpr int kPictureSide = 1024;  // pixels the app shrinks a picture's longer side to
inline constexpr int kMaxPictureSide = 2048;  // pixels of a picture's longer side
inline constexpr int kMaxPictureBytes = 4194304;  // a picture's file
inline constexpr double kMinPictureSize = 0.25;  // metres of a picture's longer side
inline constexpr double kMaxPictureSize = 12.0;  // metres of a picture's longer side

// Traffic lanes.
inline constexpr int kMaxLanePoints = 64;  // points of a lane's path
inline constexpr int kMaxLaneCars = 256;  // cars on a lane
inline constexpr int kMaxLaneModels = 4;  // models of a lane
inline constexpr double kMinLaneSpeed = 0.5;  // metres a second
inline constexpr double kMaxLaneSpeed = 80.0;  // metres a second

// Portal styles (docs/portals.md).
inline constexpr int kMaxPortalLabel = 48;  // characters
inline constexpr double kMaxPortalScroll = 4.0;  // repeats of a surface texture a second
inline constexpr int kMaxPortalStyleText = 4096;  // bytes of a style written as JSON text (Blender's custom properties are text)
inline constexpr int kMaxPortalSoundBytes = 524288;  // an .ogg a style names

// logic.json (docs/logic.md).
inline constexpr int kMaxLogicEntries = 64;  // things, lights, zones and so on, of each kind
inline constexpr int kMaxEntryNodes = 32;  // scene nodes of a thing or light
inline constexpr double kMaxLightEnergy = 100.0;  // a light rules change
inline constexpr int kMaxPromptLen = 40;  // characters of the text on an interact prompt
inline constexpr double kDefaultInteractRange = 2.5;  // metres
inline constexpr double kMaxInteractRange = 10.0;  // metres

// NPCs (docs/npcs.md).
inline constexpr int kMaxNpcs = 32;  // NPCs of a space
inline constexpr double kDefaultNpcSpeed = 1.4;  // metres a second: walking
inline constexpr double kMaxNpcSpeed = 6.0;  // metres a second
inline constexpr double kMaxNpcNotice = 20.0;  // metres a visitor is noticed from
inline constexpr int kMaxNpcSay = 160;  // bytes of a speech bubble
inline constexpr int kMaxNavPoints = 1024;  // points of a walking graph
inline constexpr int kMaxNavLinks = 8192;  // links of a walking graph

// Prop sets and HUD stats (docs/games.md).
inline constexpr int kMaxSets = 16;  // prop sets of a space
inline constexpr int kMaxSetItems = 256;  // items of a set
inline constexpr int kMaxSetModels = 16;  // models of a set
inline constexpr int kMaxSetLabel = 40;  // characters of an item's label
inline constexpr double kMaxSetTouch = 4.0;  // metres from an item at which it is touched
inline constexpr int kMaxHud = 6;  // stats a space declares
inline constexpr int kMaxHudShown = 3;  // stats shown at once: the first whose `if` holds
inline constexpr int kMaxHudLabel = 24;  // characters of a stat's label

// Build canvases (docs/logic.md).
inline constexpr int kMaxCanvases = 32;  // canvases of a space
inline constexpr int kMaxCanvasSide = 32;  // blocks a side
inline constexpr int kMaxCanvasCells = 32768;  // blocks of one canvas
inline constexpr int kMaxAllCanvasCells = 131072;  // blocks of all of a space's canvases together
inline constexpr int kMaxCanvasFaces = 6000;  // visible faces of one canvas (two triangles each), so any build draws quickly on a phone
inline constexpr int kMaxCanvasColours = 63;  // colours of a canvas's palette; 0 is empty
inline constexpr int kMaxPalettes = 16;  // named palettes of a space
inline constexpr double kMinCanvasVoxel = 0.0625;  // metres a block
inline constexpr double kMaxCanvasVoxel = 1.0;  // metres a block
inline constexpr double kDefaultCanvasRange = 4.0;  // metres from the canvas a builder may stand: an arm's reach plus a step back to see the whole thing
inline constexpr int kMaxBuildEdits = 64;  // blocks changed in one Build message (a drag is one message)
inline constexpr int kBuildEditBytes = 3;  // one change in a Build message: the cell index (2 bytes, little-endian) and the colour (0 erases)

// Panes (docs/panes.md).
inline constexpr size_t kMaxPaneBytes = 65536;  // a pane document
inline constexpr size_t kMaxPaneBlocks = 64;  // blocks of a document, those inside rows and columns too
inline constexpr int kMaxPaneDepth = 4;  // rows and columns inside each other
inline constexpr size_t kMaxPaneField = 1024;  // bytes of one text
inline constexpr size_t kMaxPaneText = 4096;  // bytes of all of a pane's text, before and after bindings are filled
inline constexpr size_t kMaxPaneTitle = 80;  // bytes of a title, a button, a badge, a divider or a table's column title
inline constexpr size_t kMaxPaneValue = 64;  // bytes of the value a button sends
inline constexpr size_t kMaxPaneChoices = 4;  // answers of a choices block, and its columns
inline constexpr size_t kMaxPaneColumns = 8;  // columns of a table
inline constexpr size_t kMaxPaneSlides = 16;  // pictures of a slides block
inline constexpr double kMinPaneSlideSeconds = 2;  // between slides
inline constexpr double kMaxPaneSlideSeconds = 60;  // between slides
inline constexpr double kMaxPaneCountdown = 3600;  // seconds of a countdown
inline constexpr double kMaxPaneSpacer = 200;  // dp of a spacer
inline constexpr size_t kMaxPaneEach = 32;  // items of its list an each block shows
inline constexpr double kMinPaneMetres = 0.25;  // a side of the pane in the world
inline constexpr double kMaxPaneMetres = 16.0;  // a side of the pane in the world
inline constexpr int kMinPanePixelsPerMetre = 32;  // of the pane's texture
inline constexpr int kMaxPanePixelsPerMetre = 512;  // of the pane's texture
inline constexpr int kDefaultPanePixelsPerMetre = 256;  // of the pane's texture
inline constexpr int kMaxPaneTexture = 1024;  // pixels a side of the pane's texture
inline constexpr double kMinPaneWidth = 0.05;  // a block's share of the width it is in
inline constexpr double kMinPaneIcon = 12;  // dp
inline constexpr double kMaxPaneIcon = 128;  // dp
inline constexpr double kDefaultPaneIcon = 24;  // dp
inline constexpr double kMaxPaneStepper = 999;  // a stepper counts from 0 to this
inline constexpr double kDefaultPaneStepperMin = 1;  // a stepper's lowest number
inline constexpr double kDefaultPaneStepperMax = 9;  // a stepper's highest number
inline constexpr double kMinPaneRating = 3;  // stars
inline constexpr double kMaxPaneRating = 5;  // stars
inline constexpr double kDefaultPaneRating = 5;  // stars

// Rules (docs/logic.md).
inline constexpr int kMaxRules = 500;  // rules of a space
inline constexpr int kMaxRuleActions = 32;  // actions of a rule, nested ones too
inline constexpr int kMaxProcs = 64;  // named action lists
inline constexpr int kMaxProcArgs = 8;  // arguments of a proc
inline constexpr int kMaxTimers = 64;  // timers of a space
inline constexpr int kMaxTextBytes = 1024;  // bytes of a text in rules, and of a variable's
inline constexpr int kMaxListItems = 256;  // items of a list, keys of a map
inline constexpr int kMaxDataFiles = 8;  // data files
inline constexpr int kMaxIncludes = 8;  // included rules files
inline constexpr int kMaxMachines = 16;  // state machines
inline constexpr int kMaxMachineStates = 32;  // states of a machine
inline constexpr int kMaxPaneData = 32;  // keys of the data a rule gives a pane
inline constexpr double kMaxKeepSeconds = 600.0;  // a player who left is remembered
inline constexpr int kMaxSavedKeepDays = 3650;  // saved data of a player who stays away is kept

// Pieces (docs/pieces.md).
inline constexpr int kMaxPieces = 256;  // pieces of a space
inline constexpr int kMaxPieceName = 16;  // characters; the name prefixes the names a piece makes
inline constexpr int kMaxPieceSteps = 6;  // Then lines of one event or rule
inline constexpr int kMaxPieceIfs = 3;  // If lines of one event or rule

// Games (docs/game-rules.md).
inline constexpr int kMaxGameTitle = 40;  // characters of a game's title
inline constexpr int kMaxGameTeams = 4;  // teams of a game
inline constexpr int kMaxTeamName = 16;  // characters of a team's name
inline constexpr int kMaxGameRules = 24;  // When, If, Then rules of a game
inline constexpr int kMaxGameCounters = 8;  // counters of a game
inline constexpr int kMaxGameZones = 32;  // zone pieces of a game
inline constexpr int kMaxGameLives = 20;  // lives each player starts a round with
inline constexpr int kMaxGamePlayers = 16;  // players a round may wait for
inline constexpr int kMaxStandIns = 7;  // stand-in players in a draft
inline constexpr int kMaxGameTarget = 10000;  // the score a game is played to
inline constexpr double kMinRoundSeconds = 15.0;  // the shortest round
inline constexpr double kMaxRoundSeconds = 3600.0;  // the longest round: every round ends when its time is up
inline constexpr int kMaxRoundWait = 60;  // seconds counted down before a round

// People.
inline constexpr int kMaxChatRunes = 500;  // characters of a chat message
inline constexpr int kMaxReportNote = 500;  // characters of a report's note
inline constexpr int kDeletedSpaceDays = 7;  // days a creator space's host can bring it back once deleted

// Remixing (docs/creating.md).
inline constexpr int kMaxRemixMessage = 200;  // characters of a request to remix a space
inline constexpr int kRemixAskAgainDays = 7;  // days until someone told Not now may ask to remix the space again
inline constexpr size_t kMaxCredits = 16;  // spaces the credits of a remix name
inline constexpr size_t kMaxCreditTitle = 64;  // characters of a credited space's title
inline constexpr size_t kMaxCreditAddress = 256;  // bytes of a credited space's address

// Text (regular expressions).
inline constexpr const char* kNamePattern = "[A-Za-z_][A-Za-z0-9_]{0,31}";  // a name in logic, rules, panes and pieces (MaxNameLen)
inline constexpr const char* kColourPattern = "#[0-9A-Fa-f]{6}";  // a colour, #rrggbb
inline constexpr const char* kVersionPattern = "[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}";  // an app version, for min_app
inline constexpr const char* kPicturePattern = "(builtin:[a-z0-9_]{1,24}|pictures/[A-Za-z0-9_-]{1,48}\\.(png|jpg))";  // a picture on a wall: a built-in one or a file of the space
inline constexpr const char* kAvatarPattern = "builtin:[a-z0-9_-]{1,32}";  // a built-in avatar
inline constexpr const char* kIconPattern = "[a-z0-9-]{1,40}";  // an icon of the app

// Portal styles (docs/portals.md).
inline constexpr const char* kPortalFrames[] = {"none", "arch", "ring", "door", "gate"};
inline constexpr const char* kPortalSurfaces[] = {
    "none", "clear", "swirl", "shimmer", "stars", "fire", "preview",
};
inline constexpr const char* kPortalParticles[] = {"none", "sparkles", "embers", "snow", "bubbles", "leaves"};
inline constexpr const char* kPortalTransitions[] = {"fade", "iris", "warp", "white", "ink"};
inline constexpr const char* kPortalArrives[] = {"none", "ring", "sparkle"};
// built-in loops; an .ogg file works too
inline constexpr const char* kPortalSounds[] = {"none", "chimes", "hum", "wind", "water"};
// built-in sounds; an .ogg file works too
inline constexpr const char* kPortalEnterSounds[] = {"none", "whoosh", "bell", "pop"};
// file endings
inline constexpr const char* kPortalTextureTypes[] = {".png", ".jpg", ".jpeg", ".ktx2"};

// Sky and look (docs/sky.md).
inline constexpr const char* kSkyPresets[] = {"day", "pastel", "sunset", "night", "overcast"};
// in the order the sky shader numbers them
inline constexpr const char* kSkyHorizons[] = {"none", "hills", "city", "trees"};
// drawn over a city horizon, which older apps keep; numbered after the horizons
inline constexpr const char* kSkySkylines[] = {"megacity"};
inline constexpr const char* kEdgeStyles[] = {"crisp", "smooth"};
// in the order the neon shader numbers them, from 1
inline constexpr const char* kNeonAnims[] = {"blink", "pulse", "scroll", "flicker"};

// Logic (docs/logic.md).
// in the order of the Emote message, from 1
inline constexpr const char* kNpcGestures[] = {"wave", "sit", "clap", "cheer"};
// how the app shows a pane: "dialogue" is a talk with an NPC, whose portrait and name head the sheet
inline constexpr const char* kPaneDisplays[] = {"", "dialogue"};
// who builds before a rule changes it
inline constexpr const char* kCanvasBuilders[] = {"nobody", "everyone"};

// Panes (docs/panes.md).
// in the order of the app's PaneBlockKind
inline constexpr const char* kPaneKinds[] = {
    "heading", "text", "image", "slides", "row", "column", "button", "choices", "countdown", "progress",
    "table", "spacer", "divider", "badge", "icon", "each", "stepper", "rating",
};
// spacing, never pixels, so a pane looks right at every UI size
inline constexpr const char* kPaneSteps[] = {"none", "xs", "sm", "md", "lg", "xl", "xxl", "p32", "p40"};
inline constexpr const char* kPaneAligns[] = {"start", "center", "end", "fill"};
inline constexpr const char* kPaneVAligns[] = {"top", "center", "bottom", "fill"};
inline constexpr const char* kPaneStyles[] = {"plain", "card", "accent", "warning"};
// a block that stays under the scroll in the app's pane sheet
inline constexpr const char* kPanePins[] = {"bottom"};

// Pieces (docs/pieces.md).
inline constexpr const char* kPieceCategories[] = {
    "arrive", "signs", "light_sound", "people", "interactive", "games",
};
inline constexpr const char* kPieceParamTypes[] = {
    "text", "name", "address", "number", "int", "bool", "colour", "choice", "point", "points", "spawn",
    "piece", "avatar", "sound", "steps", "lines", "questions", "who", "team", "counter", "picture",
};
// names a parameter may not take
inline constexpr const char* kPieceBuiltins[] = {
    "name", "kind", "x", "y", "z", "yaw", "position", "i", "n", "owner", "player", "in_game", "teams",
    "team_colours", "home",
};

// Games (docs/game-rules.md).
// who wins a round: most points when the time is up, first to a score, last one standing, everyone together
inline constexpr const char* kGameWins[] = {"most", "first", "last", "together"};
// a round starts by itself once enough people are here, or when a rule or button starts it
inline constexpr const char* kGameStarts[] = {"auto", "button"};
// who a Then line is for; teams stands for team1 to team4 in a line's choices
inline constexpr const char* kGameWho[] = {"player", "team", "everyone", "teams", "score", "nobody"};

// voxspace.json (docs/voxel-spaces.md).
// the sections of "logic" that map names to entries, as in logic.json
inline constexpr const char* kSourceLogicSections[] = {"things", "lights", "panes", "sounds", "portals"};
// what else "logic" may hold
inline constexpr const char* kSourceLogicValues[] = {"hud", "game", "min_app", "palettes"};
// an npcs[] entry's, besides its name and place
inline constexpr const char* kSourceNpcFields[] = {
    "title", "avatar", "model", "speed", "prompt", "range", "notice", "look_at_players", "visible",
};
// a sets[] entry's, besides its name and models
inline constexpr const char* kSourceSetFields[] = {
    "positions", "grid", "yaw", "initial", "labels", "prompts", "range", "touch", "spin",
};
// a pictures[] entry's
inline constexpr const char* kSourcePictureFields[] = {
    "name", "file", "position", "yaw", "size", "frame", "lit",
};
// a credits[] entry's
inline constexpr const char* kSourceCreditFields[] = {"title", "by", "address"};
// who may remix a creator space
inline constexpr const char* kRemixWho[] = {"nobody", "allowed", "anyone"};
// a canvases[] entry's, besides its name and place
inline constexpr const char* kSourceCanvasFields[] = {
    "size", "voxel", "palette", "initial", "builders", "prompt", "range",
};
// what a district's own source may hold: world, never logic
inline constexpr const char* kDistrictKeys[] = {
    "format", "version", "budget", "materials", "layers", "lights", "colliders", "props", "traffic",
};

// People.
inline constexpr const char* kReportReasons[] = {"spam", "harassment", "inappropriate", "cheating", "other"};

}  // namespace webspace::contract
