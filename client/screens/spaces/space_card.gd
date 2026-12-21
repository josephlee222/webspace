class_name SpaceCard
extends RefCounted
## One of a server's spaces as a card (v0.4.0 R.29, mockup board 8): its
## picture on top (the space's colour and initial until it arrives), the
## title, and how many are there now ("22 here" in the good tone,
## "nobody yet" muted). The start page's row and the Spaces page share it.

## A card for `row` (SpacesModel.rows()); pressing it opens the space.
static func make(model: SpacesModel, row: Dictionary, compact: bool) -> PictureCard:
	var someone: bool = int(row.people) > 0 or row.here
	var card := PictureCard.make(row.title, "", SpacesModel.people_text(row), row.tint)
	card.tooltip_text = row.address
	card.picture_dp = PictureCard.PICTURE_COMPACT_DP if compact else PictureCard.PICTURE_DP
	card.meta_tone = &"good" if someone else &"neutral"
	card.meta_label.name = "People"
	card.picture.loading = String(row.thumbnail) != ""
	model.load_picture(row, card.picture.loaded)  # a method: dropped once the card is freed
	card.pressed.connect(model.open.bind(String(row.address)))
	return card
