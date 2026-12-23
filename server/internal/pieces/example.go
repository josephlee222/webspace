package pieces

import "github.com/josephlee222/webspace/server/internal/pyjson"

// ExampleDoc is a small source holding one piece as its template's example
// (and the pieces it names, "with", and the game it is for): the expected
// expansions and the pieces' logic tests build it.
func (l *Library) ExampleDoc(kind string) *pyjson.Object {
	t := l.Templates[kind]
	ex, _ := get(t, "example").(*pyjson.Object)
	or := func(k string, def any) any {
		if v, ok := ex.Get(k); ok {
			return clone(v)
		}
		return def
	}
	piece := pyjson.NewObject("kind", kind, "name", or("name", kind),
		"position", or("position", []any{pyjson.Int(0), pyjson.Int(0), pyjson.Int(0)}))
	if ex.Has("yaw") {
		piece.Set("yaw", or("yaw", nil))
	}
	piece.Set("settings", or("settings", pyjson.NewObject()))
	pieces := append([]any{piece}, objList(or("with", []any{}))...)
	f := func(v float64) any { return pyjson.Float(v) }
	version := 9
	if m := strOf(get(t, "min_app")); m != "" && !newer(GameMinApp, m) {
		version = 10
	}
	doc := pyjson.NewObject(
		"format", "webspace-voxspace", "version", pyjson.Int(version),
		"manifest", pyjson.NewObject("title", get(t, "title")),
		"layers", []any{pyjson.NewObject("name", "ground", "file", "voxels/ground.vox", "voxel", f(0.5),
			"bounds", pyjson.NewObject("lo", []any{f(-16), f(-0.5), f(-16)}, "hi", []any{f(16), f(0), f(16)}))},
		"spawns", []any{pyjson.NewObject("name", "start", "position", []any{f(0), f(0), f(8)})},
		"pieces", pieces)
	if ex.Has("game") {
		doc.Set("game", or("game", nil))
	}
	return doc
}
