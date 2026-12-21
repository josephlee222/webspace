class_name PersonHeader
extends SheetHeader
## A sheet's top row about one person or NPC (0.4.0 M26.25): their Avatar
## left of their name, small chips under it (a key tag, a role, "NPC"),
## then the header's actions and ×. The person card and an NPC's dialogue
## sheet use it, so both read the same way. A sheet gets one by returning
## it from Sheet._make_header().
##
##     header.show_person("Mabel", "", portrait)
##     header.add_chip(StatusChip.make(tr("NPC"), &"bot", &"accent"))

## The avatar's diameter in dp.
const AVATAR_DP := 56.0

var avatar: Avatar
## Under the name; hidden while empty.
var chips: HFlowContainer


func _init() -> void:
	super()
	title_is_data()
	avatar = Avatar.of("", "", AVATAR_DP)
	avatar.visible = false
	add_child(avatar)
	move_child(avatar, back_button.get_index() + 1)
	chips = B.named(B.flow(&"xs"), "Chips") as HFlowContainer
	chips.visible = false
	title_label.get_parent().add_child(chips)
	chips.child_entered_tree.connect(func(_c: Node) -> void: chips.visible = true)


## Shows who it is about: their name as the title, and their portrait or
## initial (`key` picks the colour). An empty name hides the avatar.
func show_person(display_name: String, key := "", portrait: Texture2D = null) -> void:
	title = display_name
	avatar.set_person(display_name, key)
	avatar.texture = portrait
	avatar.visible = display_name != ""


## Adds a chip under the name and returns it.
func add_chip(chip: Control) -> Control:
	chips.add_child(B.align(chip, &"start", &"center"))
	return chip
