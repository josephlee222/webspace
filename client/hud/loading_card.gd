class_name LoadingCard
extends CenterContainer
## The card shown while a space opens (U2): its picture (the space's tint
## until the thumbnail arrives), title and host, and a progress bar that
## sweeps while the size is unknown. Fills its parent and lets taps through
## around the card; render() fills it from a SpaceModel.

## Card width in dp (the picture is 16:9 above the text).
const WIDTH_DP := 320.0

var panel: Card
var picture: Thumbnail
var title_label: Label
var host_label: Label
var bar: LinearProgress


func _init() -> void:
	name = "LoadingCenter"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture = B.named(Thumbnail.new(), "Picture")
	picture.top_only = true
	title_label = B.named(Text.line("", &"TitleLabel"), "Title")
	host_label = B.named(Text.line("", &"CaptionLabel"), "Host")
	bar = B.named(LinearProgress.new(), "Progress")
	bar.indeterminate = true
	var pad := B.pad(&"Pad16", B.vbox(&"", [title_label, host_label, bar]))
	var box := B.vbox(&"Flush", [picture, pad])
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel = B.named(B.add(Card.new(), [box]), "Loading")
	panel.clickable = false
	panel.visible = false
	add_child(panel)
	_size_picture()


func _ready() -> void:
	Bind.on(self, Ui.scale_changed, func(_s: float) -> void: _size_picture())


## Shows what `space` knows so far (visibility is the shell's: it animates).
func render(space: SpaceModel) -> void:
	title_label.text = space.loading_title()
	host_label.text = space.loading_host()
	picture.tint = space.tint
	picture.texture = space.picture
	picture.loading = false
	bar.indeterminate = space.progress < 0.0
	if space.progress >= 0.0:
		bar.value = space.progress


func _size_picture() -> void:
	picture.custom_minimum_size = Vector2(Ui.dp(WIDTH_DP), Ui.dp(WIDTH_DP * 9.0 / 16.0))
