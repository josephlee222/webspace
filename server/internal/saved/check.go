package saved

import (
	"encoding/json"
	"fmt"
	"sort"
	"strings"

	"github.com/josephlee222/webspace/server/internal/logic"
	"github.com/josephlee222/webspace/server/internal/store"
)

// Check reports what p's rules will do to the data a store holds for the
// space at spacePath (wsd validate --saved, M14.6): values whose kind
// changed reset to their start values, renames carry data across, and
// stored names that are no longer saved stay untouched. It changes nothing.
func Check(st store.Store, spacePath string, p *logic.Program) ([]string, error) {
	defs := map[string]logic.SavedVar{}
	for _, v := range p.SavedVars() {
		key := "r" + v.Name
		if v.Player {
			key = "p" + v.Name
		}
		defs[key] = v
	}
	renames := p.SavedRenames()
	var notes []string
	look := func(kind, name string, raw []byte, count map[string]int) {
		target, renamed := name, false
		if to, ok := renames[name]; ok {
			target, renamed = to, true
		}
		def, ok := defs[kind+target]
		if !ok {
			count["unsaved "+name]++
			return
		}
		v, err := Decode(raw)
		switch {
		case err != nil || v.Kind() != def.Init.Kind():
			got := "unreadable"
			if err == nil {
				got = "a " + v.Kind().String()
			}
			count[fmt.Sprintf("reset %s (stored %s, rules start with a %s)", target, got, def.Init.Kind())]++
		case renamed:
			count[fmt.Sprintf("rename %s -> %s", name, target)]++
		}
	}
	room := map[string]int{}
	err := st.Scan(RoomPrefix(spacePath), func(k string, v []byte) error {
		look("r", strings.TrimPrefix(k, RoomPrefix(spacePath)), v, room)
		return nil
	})
	if err != nil {
		return nil, err
	}
	players, total := map[string]int{}, 0
	err = st.Scan(PlayerPrefix(spacePath), func(k string, v []byte) error {
		total++
		var doc PlayerDoc
		if json.Unmarshal(v, &doc) != nil {
			players["reset every variable (unreadable record)"]++
			return nil
		}
		for name, raw := range doc.Vars {
			look("p", name, raw, players)
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	for _, n := range sortedNames(room) {
		notes = append(notes, "room variable: "+n)
	}
	for _, n := range sortedNames(players) {
		notes = append(notes, fmt.Sprintf("player variable: %s (%d of %d players)", n, players[n], total))
	}
	sort.Strings(notes)
	return notes, nil
}
