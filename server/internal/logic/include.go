package logic

import (
	"io/fs"
	"path"
	"slices"
	"strconv"
	"strings"

	"github.com/josephlee222/webspace/server/internal/contract"
)

// includeRules merges the files rules.json includes into one Rules: the
// included files first, in order, then rules.json itself. An included file
// is a rules file of logic/ that includes nothing more; a name (variable,
// timer, proc, machine, data file) may come from only one file.
func includeRules(fsys fs.FS, main *Rules, ps *problems) *Rules {
	if len(main.Include) == 0 {
		return main
	}
	const file = RulesDir + "/" + RulesFile
	if len(main.Include) > contract.MaxIncludes {
		ps.addf("%s: include lists more than %d files", file, contract.MaxIncludes)
		return main
	}
	out := &Rules{Format: main.Format}
	from := map[string]string{} // "vars.x" -> the file it came from
	seen := map[string]bool{}
	for i, name := range main.Include {
		label := file + ": include[" + strconv.Itoa(i) + "]"
		if name != path.Base(name) || !strings.HasSuffix(name, ".json") || name == RulesFile ||
			strings.HasPrefix(name, ".") {
			ps.addf("%s: %q must be a .json file name in logic/ (not rules.json)", label, name)
			continue
		}
		if seen[name] {
			ps.addf("%s: %q is included twice", label, name)
			continue
		}
		seen[name] = true
		inc := RulesDir + "/" + name
		data, err := readFile(fsys, inc)
		if err != nil {
			ps.addf("%s: %s: %v", label, inc, err)
			continue
		}
		r, err := ParseRules(data)
		if err != nil {
			ps.addf("%s: %v", inc, err)
			continue
		}
		if len(r.Include) > 0 {
			ps.addf("%s: include works one level deep: an included file includes nothing", inc)
			continue
		}
		mergeRules(out, r, inc, from, ps)
	}
	mergeRules(out, main, file, from, ps)
	return out
}

func mergeRules(out, r *Rules, file string, from map[string]string, ps *problems) {
	maps := []struct {
		section string
		dst     *map[string]any
		src     map[string]any
	}{
		{"vars", &out.Vars, r.Vars},
		{"player_vars", &out.PlayerVars, r.PlayerVars},
		{"private", &out.Private, r.Private},
		{"private_player_vars", &out.PrivatePlayerVars, r.PrivatePlayerVars},
	}
	claim := func(section, name string) bool {
		key := section + "." + name
		if other, dup := from[key]; dup {
			ps.addf("%s: %s %q is also in %s", file, section, name, other)
			return false
		}
		from[key] = file
		return true
	}
	for _, m := range maps {
		for _, k := range sortedKeys(m.src) {
			if claim("variable", k) {
				if *m.dst == nil {
					*m.dst = map[string]any{}
				}
				(*m.dst)[k] = m.src[k]
			}
		}
	}
	for _, k := range sortedKeys(r.Data) {
		if claim("data", k) {
			if out.Data == nil {
				out.Data = map[string]string{}
			}
			out.Data[k] = r.Data[k]
		}
	}
	for _, k := range sortedKeys(r.Procs) {
		if claim("proc", k) {
			if out.Procs == nil {
				out.Procs = map[string]Proc{}
			}
			out.Procs[k] = r.Procs[k]
		}
	}
	for _, k := range sortedKeys(r.Machines) {
		if claim("machine", k) {
			if out.Machines == nil {
				out.Machines = map[string]Machine{}
			}
			out.Machines[k] = r.Machines[k]
		}
	}
	for _, k := range sortedKeys(r.SavedRenames) {
		if claim("saved_renames", k) {
			if out.SavedRenames == nil {
				out.SavedRenames = map[string]string{}
			}
			out.SavedRenames[k] = r.SavedRenames[k]
		}
	}
	for _, t := range r.Timers {
		if claim("timer", t) {
			out.Timers = append(out.Timers, t)
		}
	}
	for _, s := range r.Saved {
		if !slices.Contains(out.Saved, s) {
			out.Saved = append(out.Saved, s)
		}
	}
	setting := func(name string, set bool) bool {
		return !set || claim("setting", name)
	}
	if setting("keep_players_seconds", r.KeepPlayersSeconds != nil) && r.KeepPlayersSeconds != nil {
		out.KeepPlayersSeconds = r.KeepPlayersSeconds
	}
	if setting("saved_keep_days", r.SavedKeepDays != nil) && r.SavedKeepDays != nil {
		out.SavedKeepDays = r.SavedKeepDays
	}
	if setting("time_zone", r.TimeZone != "") && r.TimeZone != "" {
		out.TimeZone = r.TimeZone
	}
	out.Rules = append(out.Rules, r.Rules...)
}
