//go:build unix

package creator

import (
	"os/exec"
	"syscall"
)

func lowPriority(*exec.Cmd) {}

// afterStart lowers the build's priority (nice 10), so rooms keep their
// ticks on a busy host.
func afterStart(cmd *exec.Cmd) {
	if cmd.Process != nil {
		_ = syscall.Setpriority(syscall.PRIO_PROCESS, cmd.Process.Pid, 10)
	}
}
