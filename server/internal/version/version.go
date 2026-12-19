// Package version holds the repository's VERSION for wsd (v0.3.1 M19.27),
// so a plain `go build` reports the version it was built from (Repo +
// "-dev") instead of a stale literal. Release builds still stamp the exact
// version with -ldflags "-X main.version=...".
//
// version_gen.go is generated from ../../../VERSION and checked in; run
// `go generate ./internal/version` (build.py version --set does) after
// changing VERSION. TestRepoMatchesVERSION fails when the two drift.
package version

//go:generate go run ./gen

// Dev is what a plain build of wsd reports: the repository's version with
// a "-dev" suffix.
const Dev = Repo + "-dev"
