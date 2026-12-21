class_name StartCards
extends RefCounted
## The start page's cards (plan M6.10, out of StartScreen in 0.4.0 M23-B):
## a bookmark chip and a recent space card. `open_menu(card, target)`
## opens the card's menu on a long press.

## Bookmark dot, dp.
const DOT_DP := 32.0
const DOT_ICON_DP := 15.0


static func bookmark(b: Dictionary, model: StartModel, open_menu: Callable) -> Card:
	var chip := B.data(Card.new()) as Card  # bookmark title and address: data
	chip.theme_type_variation = &"ChipCard"
	chip.tooltip_text = b.address
	# A round dot in the space's colour with a star (one rounded draw).
	var dot := B.named(Thumbnail.make(b.tint, DOT_DP * 0.5), "Dot") as Thumbnail
	dot.fallback_icon = &"star"
	dot.fallback_icon_dp = DOT_ICON_DP
	dot.custom_minimum_size = Vector2(Ui.dp(DOT_DP), Ui.dp(DOT_DP))
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var l := Text.body(b.title)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var row := B.hbox(&"", [dot, l])
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chip.add_child(row)
	var target: String = b.address
	chip.pressed.connect(model.open.bind(target))
	chip.long_pressed.connect(func() -> void:
		open_menu.call(chip, {bookmark = true, address = target, title = l.text, host = b.host, tint = b.tint}))
	return chip


## A recent card from a StartModel.card() row, its picture `picture_dp` tall:
## the host may be cut with "…", the time keeps its own place (review M5).
static func recent(e: Dictionary, model: StartModel, open_menu: Callable, picture_dp: float) -> PictureCard:
	var card := PictureCard.make(e.title, e.subtitle, e.when, e.tint)
	card.tooltip_text = e.address
	card.picture_dp = picture_dp
	card.meta_label.name = "When"
	# The space's colour until the picture decodes (on a worker thread).
	card.picture.loading = e.thumbnail != ""
	model.load_thumbnail(e.thumbnail, card.picture.loaded)  # a method: dropped once the card is freed
	var target: String = e.address
	card.pressed.connect(model.open.bind(target))
	card.long_pressed.connect(func() -> void:
		open_menu.call(card, {bookmark = false, address = target, title = e.title, host = e.subtitle,
			picture = card.picture.texture, tint = e.tint}))
	return card
