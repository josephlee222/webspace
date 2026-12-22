package main

import (
	"fmt"
	"io"
	"net/http"
	"time"

	"github.com/josephlee222/webspace/server/internal/contract"
	"github.com/josephlee222/webspace/server/internal/logic"
)

// fetchCanvases reads where the space's canvases stand from its logic.json,
// so a bot builds only on those within reach (the room refuses a build from
// too far away, and refusals count as strikes). A space without the file has
// none, and bots then build wherever the room lets them.
func fetchCanvases(spaceURL string) (map[string]logic.Canvas, error) {
	client := &http.Client{Timeout: 20 * time.Second}
	resp, err := client.Get(spaceURL + "/logic.json")
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotFound {
		return nil, nil
	}
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("logic.json: %s", resp.Status)
	}
	raw, err := io.ReadAll(io.LimitReader(resp.Body, contract.MaxLogicFileBytes))
	if err != nil {
		return nil, err
	}
	pub, err := logic.ParsePublic(raw)
	if err != nil {
		return nil, fmt.Errorf("logic.json: %w", err)
	}
	return pub.Canvases, nil
}
