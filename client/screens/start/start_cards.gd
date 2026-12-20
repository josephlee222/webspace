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


## A recent card from a StartModel.card() row, its picture `picture_dp` tall.
static func recent(e: Dictionary, model: StartModel, open_menu: Callable, picture_dp: float) -> Card:
	var card := B.data(Card.new()) as Card  # title, address, when: data
	card.tooltip_text = e.address
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# The picture on top of the card, in the space's colour until it
	# decodes (on a worker thread), with a pulsing placeholder meanwhile.
	var picture := B.named(Thumbnail.make(e.tint), "Picture") as Thumbnail
	picture.top_only = true
	picture.initial = e.title  # a cover until (or unless) a picture arrives
	picture.custom_minimum_size.y = Ui.dp(picture_dp)
	picture.loading = e.thumbnail != ""
	model.load_thumbnail(e.thumbnail, picture.loaded)  # a method: dropped once the card is freed
	var title := Text.line(e.title)
	# The host may be cut with "…"; the time keeps its own place (review M5).
	var when := B.named(Text.caption(e.when), "When")
	var host := B.expand(Text.line(e.subtitle, &"CaptionLabel"))
	var text := B.pad(&"Pad12", B.vbox(&"Tight", [title, B.hbox(&"", [host, when])]))
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := B.vbox(&"Flush", [picture, text])
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(box)
	var target: String = e.address
	card.pressed.connect(func() -> void:
		Motion.hero_from(picture)  # the picture grows into the loading card
		model.open(target))
	card.long_pressed.connect(func() -> void:
		open_menu.call(card, {bookmark = false, address = target, title = title.text, host = e.subtitle,
			picture = picture.texture, tint = e.tint}))
	return card
