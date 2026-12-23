package voxbuild

import (
	"fmt"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/pyjson"
	"github.com/josephlee222/webspace/server/internal/space"
)

// Credits (docs/voxel-spaces.md, credits[]): the spaces this one was remixed
// from, the newest first. They travel in the source, so a remix of a remix
// names both, and the build puts them in space.json for the app to show.

func checkCredits(doc *pyjson.Object, version int) error {
	v, ok := doc.Get("credits")
	if !ok {
		return nil
	}
	if version < 10 {
		return errf("credits needs %s version 10", Source)
	}
	items, ok := v.([]any)
	if !ok || len(items) > contract.MaxCredits {
		return errf("credits lists at most %d spaces", contract.MaxCredits)
	}
	for i, x := range items {
		w := fmt.Sprintf("credits[%d]", i)
		c, ok := x.(*pyjson.Object)
		if !ok {
			return errf("%s must be an object", w)
		}
		if u := sortedUnknown(c, contract.SourceCreditFields); len(u) > 0 {
			return errf("%s: unknown key %s", w, pyjson.ReprString(u[0]))
		}
		for _, k := range c.Keys() {
			if _, ok := get(c, k).(string); !ok {
				return errf("%s.%s must be text", w, k)
			}
		}
		if p := (space.Credit{Title: strOf(get(c, "title")), By: strOf(get(c, "by")), Address: strOf(get(c, "address"))}).Check(); p != "" {
			return errf("%s.%s", w, p)
		}
	}
	return nil
}

// AddCredit is the source text data as a remix starts with it: c put before
// the credits it has already. Past contract.MaxCredits the ones in the middle
// go; the first space of all stays.
func AddCredit(data []byte, c space.Credit) ([]byte, error) {
	v, err := pyjson.Parse(data)
	if err != nil {
		return nil, err
	}
	doc, ok := v.(*pyjson.Object)
	if !ok {
		return nil, errf("%s is not an object", Source)
	}
	entry := pyjson.NewObject("title", c.Title)
	if c.By != "" {
		entry.Set("by", c.By)
	}
	if c.Address != "" {
		entry.Set("address", c.Address)
	}
	had, _ := get(doc, "credits").([]any)
	all := append([]any{entry}, had...)
	if n := len(all); n > contract.MaxCredits {
		all = append(all[:contract.MaxCredits-1:contract.MaxCredits-1], all[n-1])
	}
	doc.Set("credits", all)
	if n, ok := docVersion(doc); ok && n < 10 {
		doc.Set("version", pyjson.Int(10))
	}
	return pyjson.Dumps(doc), nil
}
