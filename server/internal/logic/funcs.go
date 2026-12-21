package logic

import (
	"errors"
	"fmt"
	"math"
	"sort"
	"strings"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic/expr"
)

// addSavedFuncs adds the functions for games that last (v0.3 M14.8): the
// wall clock, map helpers and the space-wide ranking.
func addSavedFuncs(m map[string]*expr.Func) {
	// now(): seconds since 1970 on the server's clock, to store and compare.
	m["now"] = &expr.Func{Min: 0, Max: 0, Fn: func(env expr.Env, _ []expr.Value) (expr.Value, error) {
		e := env.(*scope).e
		return expr.NumValue(float64(e.opts.Wall().UnixMilli()) / 1000), nil
	}}
	// today(): the day number in the rules' time_zone (days since
	// 1970-01-01 there), for daily rewards.
	m["today"] = &expr.Func{Min: 0, Max: 0, Fn: func(env expr.Env, _ []expr.Value) (expr.Value, error) {
		e := env.(*scope).e
		y, mo, d := e.opts.Wall().In(e.p.zone).Date()
		return expr.NumValue(float64(dayNumber(y, int(mo), d))), nil
	}}
	m["time_text"] = &expr.Func{Min: 1, Max: 1, Fn: func(_ expr.Env, a []expr.Value) (expr.Value, error) {
		n, ok := a[0].Num()
		if !ok {
			return expr.Value{}, errors.New("time_text() needs seconds")
		}
		return expr.TextValue(TimeText(n)), nil
	}}
	// date_text(seconds): the calendar day of a now() value in the rules'
	// time_zone, as "21 Dec" (0.4.0 M25-A, for labels such as the Hall's).
	m["date_text"] = &expr.Func{Min: 1, Max: 1, Fn: func(env expr.Env, a []expr.Value) (expr.Value, error) {
		n, ok := a[0].Num()
		if !ok || math.IsNaN(n) || math.IsInf(n, 0) {
			return expr.Value{}, errors.New("date_text() needs seconds since 1970, such as now()")
		}
		e := env.(*scope).e
		return expr.TextValue(DateText(time.UnixMilli(int64(n * 1000)).In(e.p.zone))), nil
	}}
	m["keys"] = &expr.Func{Min: 1, Max: 1, Fn: func(_ expr.Env, a []expr.Value) (expr.Value, error) {
		mp, ok := a[0].Map()
		if !ok {
			return expr.Value{}, fmt.Errorf("keys() needs a map, not a %s", a[0].Kind())
		}
		out := make([]expr.Value, 0, len(mp))
		for _, k := range sortedKeys(mp) {
			out = append(out, expr.TextValue(k))
		}
		return expr.ListValue(out), nil
	}}
	m["values"] = &expr.Func{Min: 1, Max: 1, Fn: func(_ expr.Env, a []expr.Value) (expr.Value, error) {
		mp, ok := a[0].Map()
		if !ok {
			return expr.Value{}, fmt.Errorf("values() needs a map, not a %s", a[0].Kind())
		}
		out := make([]expr.Value, 0, len(mp))
		for _, k := range sortedKeys(mp) {
			out = append(out, mp[k])
		}
		return expr.ListValue(out), nil
	}}
	m["has"] = &expr.Func{Min: 2, Max: 2, Fn: func(_ expr.Env, a []expr.Value) (expr.Value, error) {
		_, ok, err := itemAt(a[0], a[1], "has")
		return expr.BoolValue(ok), err
	}}
	m["get"] = &expr.Func{Min: 2, Max: 3, Fn: func(_ expr.Env, a []expr.Value) (expr.Value, error) {
		v, ok, err := itemAt(a[0], a[1], "get")
		if err != nil {
			return expr.Value{}, err
		}
		if !ok {
			if len(a) == 3 {
				return a[2], nil
			}
			return expr.NullValue(), nil
		}
		return v, nil
	}}
	m["sum"] = &expr.Func{Min: 1, Max: 1, Fn: func(_ expr.Env, a []expr.Value) (expr.Value, error) {
		total := 0.0
		for _, v := range items(a[0]) {
			n, ok := v.Num()
			if !ok {
				return expr.Value{}, fmt.Errorf("sum() of a %s", v.Kind())
			}
			total += n
		}
		if _, isList := a[0].List(); !isList {
			if _, isMap := a[0].Map(); !isMap {
				return expr.Value{}, fmt.Errorf("sum() needs a list or a map, not a %s", a[0].Kind())
			}
		}
		return expr.NumValue(total), nil
	}}
	m["count"] = &expr.Func{Min: 1, Max: 2, Fn: func(_ expr.Env, a []expr.Value) (expr.Value, error) {
		_, isList := a[0].List()
		_, isMap := a[0].Map()
		if !isList && !isMap {
			return expr.Value{}, fmt.Errorf("count() needs a list or a map, not a %s", a[0].Kind())
		}
		all := items(a[0])
		if len(a) == 1 {
			return expr.NumValue(float64(len(all))), nil
		}
		n := 0
		for _, v := range all {
			if expr.Equal(v, a[1]) {
				n++
			}
		}
		return expr.NumValue(float64(n)), nil
	}}
	m["saved_ranking"] = &expr.Func{Min: 2, Max: 2, Fn: fnSavedRanking}
}

// dayNumber is days since 1970-01-01 of a calendar date.
func dayNumber(y, m, d int) int64 {
	// Days from civil (Howard Hinnant's algorithm), exact for any year.
	if m <= 2 {
		y--
	}
	era := y / 400
	if y < 0 && y%400 != 0 {
		era--
	}
	yoe := y - era*400
	mp := (m + 9) % 12
	doy := (153*mp+2)/5 + d - 1
	doe := yoe*365 + yoe/4 - yoe/100 + doy
	return int64(era)*146097 + int64(doe) - 719468
}

// TimeText writes seconds as a short duration: "45 s", "3 min 20 s",
// DateText is a day as date_text() shows it: the day of the month and the
// month's short English name, "21 Dec" (rules' text is the space's own
// language; numbers keep it short and clear).
func DateText(t time.Time) string {
	return fmt.Sprintf("%d %s", t.Day(), t.Month().String()[:3])
}

// "2 h 5 min", "3 d 4 h". Negative times count as 0.
func TimeText(secs float64) string {
	s := int64(math.Ceil(math.Max(0, secs)))
	d, h, mi, se := s/86400, s/3600%24, s/60%60, s%60
	switch {
	case d > 0:
		return join2(d, "d", h, "h")
	case h > 0:
		return join2(h, "h", mi, "min")
	case mi > 0:
		return join2(mi, "min", se, "s")
	}
	return fmt.Sprintf("%d s", se)
}

func join2(a int64, au string, b int64, bu string) string {
	if b == 0 {
		return fmt.Sprintf("%d %s", a, au)
	}
	return fmt.Sprintf("%d %s %d %s", a, au, b, bu)
}

// itemAt reads a map's key or a list's index (from 0).
func itemAt(x, k expr.Value, fn string) (expr.Value, bool, error) {
	if mp, ok := x.Map(); ok {
		key, err := mapKey(k)
		if err != nil {
			return expr.Value{}, false, fmt.Errorf("%s(): %v", fn, err)
		}
		v, has := mp[key]
		return v, has, nil
	}
	if l, ok := x.List(); ok {
		n, isNum := k.Num()
		if !isNum {
			return expr.Value{}, false, fmt.Errorf("%s(): a list index must be a number", fn)
		}
		if n != math.Trunc(n) || n < 0 || int(n) >= len(l) {
			return expr.Value{}, false, nil
		}
		return l[int(n)], true, nil
	}
	return expr.Value{}, false, fmt.Errorf("%s() needs a map or a list, not a %s", fn, x.Kind())
}

// items lists a list's items or a map's values (in key order).
func items(x expr.Value) []expr.Value {
	if l, ok := x.List(); ok {
		return l
	}
	mp, _ := x.Map()
	keys := make([]string, 0, len(mp))
	for k := range mp {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	out := make([]expr.Value, len(keys))
	for i, k := range keys {
		out[i] = mp[k]
	}
	return out
}

// fnSavedRanking is saved_ranking('coins', 10): the space's top players by a
// saved number player variable, whether here or not, as a list of
// {key, name, value, place} (ties share a place). Without a store it ranks
// the players here.
func fnSavedRanking(env expr.Env, a []expr.Value) (expr.Value, error) {
	e := env.(*scope).e
	i, err := pvarArg(e, a[0], "saved_ranking")
	if err != nil {
		return expr.Value{}, err
	}
	if !e.p.pvars[i].saved {
		return expr.Value{}, fmt.Errorf("saved_ranking(): %q is not in saved", e.p.pvars[i].name)
	}
	if _, ok := e.p.pvars[i].init.Num(); !ok {
		return expr.Value{}, fmt.Errorf("saved_ranking(): %q is not a number", e.p.pvars[i].name)
	}
	n, ok := a[1].Num()
	if !ok || n < 0 {
		return expr.Value{}, errors.New("saved_ranking() needs how many players to list")
	}
	n = math.Min(n, contract.MaxListItems)
	var rows []SavedRank
	if e.opts.Saved != nil {
		rows = e.opts.Saved.Ranking(e.p.pvars[i].name, int(n))
	} else {
		for _, pl := range e.players {
			v, _ := pl.vars[i].Num()
			rows = append(rows, SavedRank{Key: pl.keyID, Name: pl.name, Value: v})
		}
		SortRanks(rows)
		if len(rows) > int(n) {
			rows = rows[:int(n)]
		}
	}
	out := make([]expr.Value, len(rows))
	place := 0
	for k, r := range rows {
		if k == 0 || r.Value != rows[k-1].Value {
			place = k + 1
		}
		out[k] = expr.MapValue(map[string]expr.Value{
			"key": expr.TextValue(r.Key), "name": expr.TextValue(r.Name),
			"value": expr.NumValue(r.Value), "place": expr.NumValue(float64(place)),
		})
	}
	return expr.ListValue(out), nil
}

// SortRanks orders a ranking: highest value first, then by name and key so
// equal values list the same way every time.
func SortRanks(rows []SavedRank) {
	sort.SliceStable(rows, func(x, y int) bool {
		a, b := rows[x], rows[y]
		if a.Value != b.Value {
			return a.Value > b.Value
		}
		if c := strings.Compare(a.Name, b.Name); c != 0 {
			return c < 0
		}
		return a.Key < b.Key
	})
}
