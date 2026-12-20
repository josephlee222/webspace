class_name SpaceCard
extends RefCounted
## One of a server's spaces as a card (v0.4.0 R.29, mockup board 8): its
## picture on top (the space's colour and initial until it arrives), the
## title, and how many are there now ("22 here" in the good tone,
## "nobody yet" muted). The start page's row and the Spaces page share it.

## The picture's height, dp: larger screens, phones.
const PICTURE_DP := 88.0
const PICTURE_COMPACT_DP := 72.0


## A card for `row` (SpacesModel.rows()); pressing it opens the space.
static func make(model: SpacesModel, row: Dictionary, compact: bool) -> Card:
	var card := B.data(Card.new()) as Card  # a space's title and address: data
	card.tooltip_text = row.address
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var picture := B.named(Thumbnail.make(row.tint), "Picture") as Thumbnail
	picture.top_only = true
	picture.initial = row.title
	picture.custom_minimum_size.y = Ui.dp(PICTURE_COMPACT_DP if compact else PICTURE_DP)
	picture.loading = String(row.thumbnail) != ""
	model.load_picture(row, picture.loaded)  # a method: dropped once the card is freed
	var title := B.named(Text.line(row.title), "Title") as Label
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var someone: bool = int(row.people) > 0 or row.here
	var count := B.named(Text.line(SpacesModel.people_text(row), &"GoodCaptionLabel" if someone else &"CaptionLabel"),
		"People") as Label
	count.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED  # already in the reader's words
	var text := B.pad(&"Pad12", B.vbox(&"Tight", [title, count]))
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := B.vbox(&"Flush", [picture, text])
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(box)
	var target: String = row.address
	card.pressed.connect(func() -> void:
		Motion.hero_from(picture)  # the picture grows into the loading card
		model.open(target))
	return card
