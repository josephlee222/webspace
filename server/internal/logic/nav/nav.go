// Package nav finds walking routes for NPCs: A* over a graph of points
// (metres) joined by links that are known to be walkable in a straight line.
// Positions off the graph snap to the nearest point.
//
// A Graph is built once per space and shared by its rooms; it is never
// changed after New, so any number of goroutines may route at once.
package nav

import (
	"container/heap"
	"errors"
	"fmt"
	"math"

	"github.com/josephlee222/webspace/server/internal/contract"
)

// Limits (docs/logic.md).
const (
	// MaxRoute is the most points a route has, both ends included; a longer
	// way is cut and the NPC routes again from where it got to.
	MaxRoute = 64
	// SnapGap: an end this close to the point it snaps to walks straight
	// past it.
	SnapGap = 0.3
)

// Vec is a position in metres.
type Vec = [3]float64

// Graph is a nav graph.
type Graph struct {
	pts []Vec
	adj [][]int32
	// direct[i] holds the points i links to: string pulling skips points
	// between two that see each other.
	direct []map[int32]bool
	// part[i] numbers the linked group point i is in: no route joins two
	// parts.
	part []int32
}

// New checks and builds a graph. Links are pairs of point indexes, walkable
// both ways.
func New(points []Vec, links [][2]int) (*Graph, error) {
	if len(points) > contract.MaxNavPoints {
		return nil, fmt.Errorf("more than %d points", contract.MaxNavPoints)
	}
	if len(links) > contract.MaxNavLinks {
		return nil, fmt.Errorf("more than %d links", contract.MaxNavLinks)
	}
	g := &Graph{pts: append([]Vec(nil), points...), adj: make([][]int32, len(points)),
		direct: make([]map[int32]bool, len(points))}
	for i, p := range points {
		for _, v := range p {
			if math.IsNaN(v) || math.IsInf(v, 0) || math.Abs(v) > 1e5 {
				return nil, fmt.Errorf("points[%d] is out of range", i)
			}
		}
		g.direct[i] = map[int32]bool{}
	}
	for i, l := range links {
		a, b := l[0], l[1]
		if a < 0 || b < 0 || a >= len(points) || b >= len(points) || a == b {
			return nil, fmt.Errorf("links[%d] must join two different points (0 to %d)", i, len(points)-1)
		}
		if g.direct[a][int32(b)] {
			continue
		}
		g.adj[a] = append(g.adj[a], int32(b))
		g.adj[b] = append(g.adj[b], int32(a))
		g.direct[a][int32(b)] = true
		g.direct[b][int32(a)] = true
	}
	g.part = make([]int32, len(points))
	for i := range g.part {
		g.part[i] = -1
	}
	var todo []int32
	for i, n := 0, int32(0); i < len(points); i++ {
		if g.part[i] >= 0 {
			continue
		}
		g.part[i] = n
		todo = append(todo[:0], int32(i))
		for len(todo) > 0 {
			c := todo[len(todo)-1]
			todo = todo[:len(todo)-1]
			for _, k := range g.adj[c] {
				if g.part[k] < 0 {
					g.part[k] = n
					todo = append(todo, k)
				}
			}
		}
		n++
	}
	return g, nil
}

// Part numbers the linked group point i is in: a route exists between two
// points exactly when their parts are the same.
func (g *Graph) Part(i int) int { return int(g.part[i]) }

// Len is the number of points.
func (g *Graph) Len() int {
	if g == nil {
		return 0
	}
	return len(g.pts)
}

// Point returns point i.
func (g *Graph) Point(i int) Vec { return g.pts[i] }

// Nearest is the point closest to p, or -1 for an empty graph. Height
// counts double, so a floor above or below loses to one at the same level.
func (g *Graph) Nearest(p Vec) int {
	if g == nil {
		return -1
	}
	best, bd := -1, math.Inf(1)
	for i, q := range g.pts {
		dx, dy, dz := p[0]-q[0], (p[1]-q[1])*2, p[2]-q[2]
		if d := dx*dx + dy*dy + dz*dz; d < bd {
			best, bd = i, d
		}
	}
	return best
}

// ErrNoWay means the two ends are on parts of the graph with no link
// between them.
var ErrNoWay = errors.New("nav: no way there")

// Route is the way from `from` to `to`: from, the graph points between
// (string-pulled), then to. Without a graph it is the straight line. At
// most MaxRoute points.
func (g *Graph) Route(from, to Vec) ([]Vec, error) {
	if g.Len() == 0 {
		return []Vec{from, to}, nil
	}
	a, b := g.Nearest(from), g.Nearest(to)
	path, ok := g.astar(a, b)
	if !ok {
		return nil, ErrNoWay
	}
	path = g.pull(path)
	out := make([]Vec, 0, len(path)+2)
	out = append(out, from)
	// The ends walk to and from where they snap: the nearest point is the
	// one a straight walk is most likely to reach without a wall between.
	for _, k := range path {
		if p := g.pts[k]; dist(out[len(out)-1], p) > SnapGap {
			out = append(out, p)
		}
	}
	if last := len(out) - 1; last > 0 && dist(out[last], to) <= SnapGap {
		out[last] = to // the end is at the snapped point anyway
	} else if dist(out[last], to) > 1e-6 || last == 0 {
		out = append(out, to)
	}
	if len(out) > MaxRoute {
		out = out[:MaxRoute]
	}
	return out, nil
}

// pull drops points between two that link directly (string pulling).
func (g *Graph) pull(path []int32) []int32 {
	if len(path) < 3 {
		return path
	}
	out := []int32{path[0]}
	i := 0
	for i < len(path)-1 {
		j := len(path) - 1
		for j > i+1 && !g.direct[path[i]][path[j]] {
			j--
		}
		out = append(out, path[j])
		i = j
	}
	return out
}

func (g *Graph) astar(a, b int) ([]int32, bool) {
	if a == b {
		return []int32{int32(a)}, true
	}
	n := len(g.pts)
	cost := make([]float64, n)
	from := make([]int32, n)
	for i := range cost {
		cost[i] = math.Inf(1)
		from[i] = -1
	}
	cost[a] = 0
	open := &queue{{int32(a), dist(g.pts[a], g.pts[b])}}
	done := make([]bool, n)
	for open.Len() > 0 {
		cur := heap.Pop(open).(item).i
		if done[cur] {
			continue
		}
		if int(cur) == b {
			var path []int32
			for k := cur; k != -1; k = from[k] {
				path = append(path, k)
			}
			for l, r := 0, len(path)-1; l < r; l, r = l+1, r-1 {
				path[l], path[r] = path[r], path[l]
			}
			return path, true
		}
		done[cur] = true
		for _, nb := range g.adj[cur] {
			c := cost[cur] + dist(g.pts[cur], g.pts[nb])
			if c < cost[nb] {
				cost[nb] = c
				from[nb] = cur
				heap.Push(open, item{nb, c + dist(g.pts[nb], g.pts[b])})
			}
		}
	}
	return nil, false
}

func dist(a, b Vec) float64 {
	dx, dy, dz := a[0]-b[0], a[1]-b[1], a[2]-b[2]
	return math.Sqrt(dx*dx + dy*dy + dz*dz)
}

type item struct {
	i int32
	f float64
}

type queue []item

func (q queue) Len() int           { return len(q) }
func (q queue) Less(i, j int) bool { return q[i].f < q[j].f }
func (q queue) Swap(i, j int)      { q[i], q[j] = q[j], q[i] }
func (q *queue) Push(x any)        { *q = append(*q, x.(item)) }
func (q *queue) Pop() any {
	old := *q
	it := old[len(old)-1]
	*q = old[:len(old)-1]
	return it
}
