class_name CreatorInspectors
extends VBoxContainer
## The editor's panel on the right: the inspector that fits what is being
## done. A picked piece shows its own (CreatorPieceInspector), the Game tool
## the game (CreatorGameInspector), everything else the layer, its colour and
## the space (CreatorInspector). CreatorScreen docks it on desktop and puts it
## in a sheet on a phone.

var layer := CreatorInspector.new()
var piece: CreatorPieceInspector
var game: CreatorGameInspector
## What the phone's sheet is called now.
var title := ""


func _init(m: CreatorModel, dialogs: CreatorDialogs) -> void:
	name = "Inspectors"
	layer.layer_picked.connect(m.layers.choose)
	layer.visible_toggled.connect(m.layers.set_visible)
	layer.locked_toggled.connect(func(on: bool) -> void: m.layers.set_locked(m.layers.current(), on))
	layer.collide_toggled.connect(func(on: bool) -> void: m.layers.set_collide(m.layers.current(), on))
	layer.kind_picked.connect(func(k: CreatorPalette.Kind) -> void: m.layers.set_colour_kind(m.layers.colour(), k))
	layer.colour_edited.connect(func(c: Color) -> void: m.layers.edit_colour(m.layers.colour(), c))
	layer.add_layer_pressed.connect(dialogs.add_layer)
	layer.delete_layer_pressed.connect(dialogs.delete_layer)
	layer.space.horizon_picked.connect(func(h: StringName) -> void: CreatorLook.pick_horizon(m, h))
	layer.space.rain_picked.connect(func(i: int) -> void: CreatorLook.pick_rain_level(m, i))
	piece = CreatorPieceInspector.new(m)
	piece.rename_pressed.connect(dialogs.rename_piece)
	game = CreatorGameInspector.new(m)
	game.rename_pressed.connect(dialogs.rename_game)
	B.add(self, [layer, piece, game])


## Picks which one shows; fill() then brings it up to date.
func choose(m: CreatorModel) -> void:
	var on_piece := m.tools.selected_piece() != ""
	var on_game := m.tools.tool == CreatorTools.Tool.GAME and not on_piece
	piece.visible = on_piece
	game.visible = on_game
	layer.visible = not on_piece and not on_game
	title = tr("Piece") if on_piece else (tr("Game") if on_game else tr("Layer, colour and space"))


## Back to the layers from a picked piece or the Game tool.
func to_layers(m: CreatorModel) -> void:
	if piece.visible:
		m.tools.deselect()
	if m.tools.tool == CreatorTools.Tool.GAME:
		m.tools.set_tool(CreatorTools.Tool.SELECT)


func fill(m: CreatorModel) -> void:
	if piece.visible:
		piece.show_state(m)
	elif game.visible:
		game.show_state(m)
	else:
		layer.show_state(m)
