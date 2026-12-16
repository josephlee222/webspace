package space

import (
	"fmt"

	"github.com/josephlee222/webspace/server/internal/gltfstat"
)

// Tier is a device class with its content budget (spec: "Content budgets").
type Tier struct {
	Name         string
	Download     int64 // bytes, first load
	Triangles    int64 // in view; the validator counts the whole file, an upper bound
	DrawCalls    int
	TextureBytes int64 // GPU memory
}

// The two tiers from the spec. Mobile is the 2020 mid-range default.
var (
	Mobile  = Tier{Name: "mobile", Download: 50 << 20, Triangles: 300_000, DrawCalls: 200, TextureBytes: 256 << 20}
	Desktop = Tier{Name: "desktop", Download: 250 << 20, Triangles: 2_000_000, DrawCalls: 1000, TextureBytes: 1 << 30}
)

// BudgetRow is one measured file against its tier.
type BudgetRow struct {
	Label string // "scene", "scene.desktop", "chunks[2]"
	Tier  Tier
	Bytes int64
	Stats gltfstat.Stats
}

// Over lists what the row exceeds, empty when it fits.
func (b BudgetRow) Over() []string {
	var over []string
	if b.Bytes > b.Tier.Download {
		over = append(over, fmt.Sprintf("download %s > %s", mib(b.Bytes), mib(b.Tier.Download)))
	}
	if b.Stats.Triangles > b.Tier.Triangles {
		over = append(over, fmt.Sprintf("triangles %d > %d", b.Stats.Triangles, b.Tier.Triangles))
	}
	if b.Stats.DrawCalls > b.Tier.DrawCalls {
		over = append(over, fmt.Sprintf("draw calls %d > %d", b.Stats.DrawCalls, b.Tier.DrawCalls))
	}
	if b.Stats.TextureBytes > b.Tier.TextureBytes {
		over = append(over, fmt.Sprintf("texture memory %s > %s", mib(b.Stats.TextureBytes), mib(b.Tier.TextureBytes)))
	}
	return over
}

func checkBudget(label string, size int64, st *gltfstat.Stats, tier Tier, rep *Report) {
	row := BudgetRow{Label: label, Tier: tier, Bytes: size, Stats: *st}
	rep.Budgets = append(rep.Budgets, row)
	for _, o := range row.Over() {
		rep.addf("%s is over the %s budget: %s", label, tier.Name, o)
	}
}

func mib(b int64) string { return fmt.Sprintf("%.1f MiB", float64(b)/(1<<20)) }

// MiB formats a byte count for reports.
func MiB(b int64) string { return mib(b) }
