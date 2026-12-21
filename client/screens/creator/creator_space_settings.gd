class_name CreatorSpaceSettings
extends VBoxContainer
## The space's own settings in the editor's inspector (0.4.0 M24-B): its
## sky horizon and its weather (CreatorLook). Shows the model's state and
## says what was picked; CreatorScreen hands the picks to the model.

signal horizon_picked(horizon: StringName)
signal rain_picked(level: int)

var horizon: SegmentedRow
var weather: SegmentedRow


func _init() -> void:
	name = "Space"
	theme_type_variation = &"RoomyVBox"
	horizon = SegmentedRow.new(tr("Sky horizon"),
		PackedStringArray([tr("None"), tr("Hills"), tr("Trees"), tr("City"), tr("Megacity")]), 0,
		tr("What stands on the far horizon. Megacity lights its windows at night."))
	horizon.name = "Horizon"
	horizon.selected.connect(func(i: int) -> void: horizon_picked.emit(CreatorLook.HORIZONS[i]))
	weather = SegmentedRow.new(tr("Weather"),
		PackedStringArray([tr("Dry"), tr("Drizzle"), tr("Rain"), tr("Downpour")]), 0,
		tr("Rain falls round each visitor and wets the ground."))
	weather.name = "Weather"
	weather.selected.connect(func(i: int) -> void: rain_picked.emit(i))
	add_child(B.section(tr("Space"), [horizon, weather]))


func show_state(m: CreatorModel) -> void:
	var env := CreatorLook.environment_of(m)
	horizon.index = maxi(CreatorLook.HORIZONS.find(CreatorLook.horizon(env)), 0)
	weather.index = CreatorLook.rain_level(env)
