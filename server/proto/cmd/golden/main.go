// Command golden prints the Go encoding of Ping(42) as a C++/Go byte list.
// Run it after changing the schema to refresh the golden bytes used by the
// cross-language tests: go run ./proto/cmd/golden
package main

import (
	"fmt"

	flatbuffers "github.com/google/flatbuffers/go"

	protogo "github.com/josephlee222/webspace/server/proto"
)

func main() {
	b := flatbuffers.NewBuilder(64)
	frame := protogo.EncodePing(b, 42)
	for i, c := range frame {
		fmt.Printf("0x%02x,", c)
		if i%12 == 11 {
			fmt.Println()
		}
	}
	fmt.Println()
}
