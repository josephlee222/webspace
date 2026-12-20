//go:build !unix && !windows

package creator

import "os/exec"

func lowPriority(*exec.Cmd) {}

func afterStart(*exec.Cmd) {}
