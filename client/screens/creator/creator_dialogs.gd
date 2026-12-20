class_name CreatorDialogs
extends RefCounted
## The editor's dialogs (0.4.0 M23-B): rename the space, add a layer (its
## name and cube size) and delete a layer (asking first when it has cubes).

var model: CreatorModel


func _init(m: CreatorModel) -> void:
	model = m


func rename() -> void:
	var m := model
	var d := Dialog.make(tr("Rename the space"))
	d.add_field("", m.title, tr("Title"))
	d.add_action(Dialog.CANCEL, tr("Cancel"))
	d.add_action(&"save", tr("Save"), Dialog.Style.ACCENT)
	d.chosen.connect(func(id: StringName, text: String) -> void:
		if id == &"save":
			m.rename(text))
	d.open()


func add_layer() -> void:
	var m := model
	var d := Dialog.make(tr("Add a layer"), tr("Pick its cube size: small cubes for detail, big ones for hills."))
	var field := d.add_field(tr("Name"), "", tr("For example trees"))
	for v: float in CreatorModel.CUBE_SIZES:
		d.add_action(StringName(str(v)), tr("%s m") % String.num(v), Dialog.Style.ACCENT if v == 0.25 else Dialog.Style.NORMAL)
	d.chosen.connect(func(id: StringName, text: String) -> void:
		if String(id).is_valid_float():
			var e := m.add_layer(text if text != "" else field.text, float(String(id)))
			if e != "":
				Snackbar.say(e))
	d.open()


func delete_layer() -> void:
	var m := model
	var l: Dictionary = m.layers()[m.layer()]
	if int(l.cubes) == 0:
		m.remove_layer(m.layer())
		return
	var d := Dialog.confirm(tr("Delete %s?") % l.name, tr("Its %s cubes go too, and Undo can't bring them back.")
		% String.num_int64(l.cubes), tr("Delete"), Dialog.Style.DANGER)
	d.chosen.connect(func(id: StringName, _t: String) -> void:
		if id != Dialog.CANCEL:
			m.remove_layer(m.layer()))
	d.open()
