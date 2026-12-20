//go:build windows

package creator

import (
	"os/exec"
	"syscall"
)

// belowNormal is BELOW_NORMAL_PRIORITY_CLASS.
const belowNormal = 0x00004000

// lowPriority starts the build below normal priority, so rooms keep their
// ticks on a busy host.
func lowPriority(cmd *exec.Cmd) {
	cmd.SysProcAttr = &syscall.SysProcAttr{CreationFlags: belowNormal}
}

func afterStart(*exec.Cmd) {}
