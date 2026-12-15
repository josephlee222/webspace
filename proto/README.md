# proto

The realtime protocol shared by the client and `wsd`, defined once in `webspace.fbs` (FlatBuffers v26.12.11).

| Path | Contents |
| --- | --- |
| `webspace.fbs` | The schema: `Envelope` with a `ProtocolVersion` and a `Message` union |
| `go/` | Go module `github.com/josephlee222/webspace/proto/go`: encode/decode helpers and tests |
| `go/wsproto/` | Generated Go code (do not edit) |
| `cpp/` | CMake target `webspace::proto` (headers only) and Catch2 tests |
| `cpp/include/webspace/proto/` | Generated C++ header (do not edit) |

Each WebSocket binary frame is one `Envelope` with the file identifier `WSP1`. The union's type tag is the 1-byte message type from the spec.

## Changing the protocol

1. Edit `webspace.fbs`. Append only; never reorder or remove fields or union members.
2. Bump `ProtocolVersion.Current`.
3. Run `tools/gen-proto.sh` (downloads the pinned `flatc` on first use).
4. If encodings changed, refresh the golden bytes: `go run ./cmd/golden` in `proto/go`, and `webspace_proto_tests "[.golden-print]"` for C++.
5. Commit the schema and both generated outputs together. CI runs `tools/gen-proto.sh --check`.

## Tests

```
cd proto/go && go test ./...
cmake -S proto/cpp -B build/proto -G Ninja && cmake --build build/proto && ctest --test-dir build/proto
```

Both sides decode each other's golden encoding of `Ping(42)`, so a mismatch between the Go and C++ generators fails CI.
