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

## Release builds

`make all` cross-compiles static binaries (no cgo) for linux, windows and darwin on amd64 and arm64 into `bin/`. `make docker` builds a distroless, non-root image that serves `/spaces` on port 8080:

```
docker run -p 8080:8080 -v ./spaces:/spaces webspace/wsd
```

More packages (`config`, `manifest`, `auth`, `room`, ...) arrive with later milestones; see the build plan.
