package version

import (
	"os"
	"strings"
	"testing"
)

// TestRepoMatchesVERSION keeps version_gen.go in step with the repository's
// VERSION: after a bump, run `go generate ./internal/version`.
func TestRepoMatchesVERSION(t *testing.T) {
	b, err := os.ReadFile("../../../VERSION")
	if err != nil {
		t.Fatal(err)
	}
	if want := strings.TrimSpace(string(b)); Repo != want {
		t.Fatalf("version_gen.go says %q, VERSION says %q: run go generate ./internal/version", Repo, want)
	}
	if Dev != Repo+"-dev" {
		t.Fatalf("Dev = %q", Dev)
	}
}
