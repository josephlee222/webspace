extends GutTest
## The app's own tables cover the words it shares with the server and the
## tools (Contract, made from proto/contract.json): a word added there has a
## title, a number or a sound here too.


func _sorted(list: Array) -> Array:
	var out := list.map(func(v: Variant) -> String: return str(v))
	out.sort()
	return out


func test_every_word_has_its_part_in_the_app() -> void:
	var tables := {
		"PieceCategories": [CreatorLibrary.CATEGORIES.map(func(c: Dictionary) -> String: return c.name),
			Contract.PIECE_CATEGORIES],
		"SkyPresets": [SkyPresets.PRESETS.keys(), Contract.SKY_PRESETS],
		"creator horizons": [CreatorLook.HORIZONS, SkyPresets.HORIZONS],
		"NpcGestures": [AvatarAnimator.GESTURES, Contract.NPC_GESTURES],
		"ReportReasons": [PersonCard.REASONS.map(func(r: Array) -> StringName: return r[0]), Contract.REPORT_REASONS],
		"PortalSounds": [["none"] + PortalSynth.LOOPS, Contract.PORTAL_SOUNDS],
		"PortalEnterSounds": [["none"] + PortalSynth.SHOTS, Contract.PORTAL_ENTER_SOUNDS],
		"PortalParticles": [["none"] + PortalParticles.KINDS.keys(), Contract.PORTAL_PARTICLES],
	}
	for what: String in tables:
		assert_eq(_sorted(tables[what][0]), _sorted(tables[what][1]), what)


func test_numbered_words_keep_their_order() -> void:
	assert_eq(WsNeon.ANIMS.keys(), Contract.NEON_ANIMS, "the neon shader's numbers")
	assert_eq(WsNeon.ANIMS.values(), range(1, Contract.NEON_ANIMS.size() + 1))
	for i in Contract.NPC_GESTURES.size():
		assert_eq(RemoteAvatar.GESTURE_OF_EMOTE[i + 1], StringName(Contract.NPC_GESTURES[i]), "emote %d" % (i + 1))
