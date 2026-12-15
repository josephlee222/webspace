# server

`wsd`, the 3D Webspace server: one Go binary, no runtime dependencies.

```
cd server
go run ./cmd/wsd serve --dir ../samples --listen :8080
go test ./...
```

| Package | Job |
| --- | --- |
| `cmd/wsd` | Command line: `serve`, `version` |
| `internal/static` | Static file serving: no listings, no dotfiles, no escape from the root (`os.Root`), asset content types, ETag and range requests |

More packages (`config`, `manifest`, `auth`, `room`, ...) arrive with later milestones; see the build plan.
