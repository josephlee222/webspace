//go:build !linux

package main

import (
	"errors"
	"time"
)

// processCPU is only available on Linux (/proc); -pid is ignored elsewhere.
func processCPU(int) (time.Duration, error) {
	return 0, errors.New("-pid needs Linux")
}
