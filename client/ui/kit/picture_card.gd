class_name PictureCard
extends Card
## A place as a card with its picture on top (0.4.0 M26.26, K9): the
## picture in the place's colour with its initial until it arrives (a
## pulse while it loads), the title, then a line that may be cut with "…"
## and a meta that keeps its place ("2 h ago", "22 here" in the good
## tone). Pressing it flies the picture into the loading card (hero). The
## start page's recents and the server's spaces (start page row and the
## Spaces page) use it.
##
##     var card := PictureCard.make(e.title, e.subtitle, e.when, e.tint)
##     card.picture.loading = true
##     model.load_thumbnail(path, card.picture.loaded)
##     card.pressed.connect(model.open.bind(address))

## The picture's height in dp, on larger screens and on phones.
const PICTURE_DP := 88.0
const PICTURE_COMPACT_DP := 72.0

var picture: Thumbnail
var title_label: Label
var line_label: Label
var meta_label: Label
## The picture's height in dp (kept at any UI size).
var picture_dp := PICTURE_DP:
	set(v):
		picture_dp = v
		_fit()
## The meta's tone (UiTokens.TONES): good for "22 here".
var meta_tone := &"neutral":
	set(v):
		meta_tone = v
		Text.style(meta_label, &"caption", v)
## Flies the picture into what opens when pressed (Motion.hero_from).
var hero := true


## `title`, `line` and `meta` are data (a place's name and address); `tint`
## is the place's colour.
static func make(title: String, line := "", meta := "", tint := Color(0, 0, 0, 0)) -> PictureCard:
	var c := PictureCard.new()
	c.title_label.text = title
	c.line_label.text = line
	c.line_label.visible = line != ""
	c.meta_label.text = meta
	c.meta_label.visible = meta != ""
	c.picture.tint = tint
	c.picture.initial = title  # a cover until (or unless) a picture arrives
	return c


func _init() -> void:
	super()
	name = "PictureCard"
	B.data(self)  # a place's title, address and counts: data
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picture = B.named(Thumbnail.make(), "Picture") as Thumbnail
	picture.top_only = true
	title_label = B.named(Text.line(""), "Title") as Label
	line_label = B.named(B.expand(Text.line("", &"caption")), "Line") as Label
	meta_label = B.named(Text.make("", &"caption"), "Meta") as Label  # keeps its place: the line gives way
	var text := B.pad(&"md", B.vbox(&"xxs", [title_label, B.hbox(&"", [line_label, meta_label])]))
	var box := B.vbox(&"none", [picture, text])
	for c: Control in [text, box]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	pressed.connect(_fly)  # first, so it starts before the owner opens the place
	_fit()


func _ready() -> void:
	Ui.scale_changed.connect(func(_s: float) -> void: _fit())


func _fly() -> void:
	if hero:
		Motion.hero_from(picture)  # the picture grows into the loading card


func _fit() -> void:
	picture.custom_minimum_size.y = Ui.dp(picture_dp)
