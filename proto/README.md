# proto

The realtime protocol shared by the client and `wsd`, defined once in `webspace.fbs` (FlatBuffers v26.12.11).

| Path | Contents |
| --- | --- |
| `webspace.fbs` | The schema: `Envelope` with a `ProtocolVersion` and a `Message` union |
| `go/` | Go module `github.com/josephlee222/webspace/proto/go`: encode/decode helpers and tests |
| `go/wsproto/` | Generated Go code (do not edit) |
| `cpp/` | CMake target `webspace::proto` (headers only) and Catch2 tests |
| `cpp/include/webspace/proto/` | Generated C++ header (do not edit) and `quant.hpp` (hand-written quantisation) |
| `go/messages.go`, `go/quant.go` | Encode/Read helpers for every message; position, velocity and rotation quantisation |
| `go/logic.go` | Space logic messages (protocol 3): `LogicInput`, `LogicState`, `LogicEffect` |
| `testdata/` | Cross-language fixtures: `quant_vectors.json`, `golden_welcome.hex`, `golden_logic_state.hex` |

Each WebSocket binary frame is one `Envelope` with the file identifier `WSP1`. The union's type tag is the 1-byte message type from the spec.

## Changing the protocol

1. Edit `webspace.fbs`. Append only; never reorder or remove fields or union members.
2. Bump `ProtocolVersion.Current`, keeping the old value as a named version. Clients keep sending their Hello in a `V2` envelope with their version in `Hello.protocol`, so every server since v0.1 reads it; servers answer with the version they speak in `Welcome.protocol` and send new messages only to clients that speak them.
3. Run `python tools/build.py proto` (downloads the pinned `flatc` on first use).
4. If encodings changed, refresh the golden data: `go run ./cmd/golden` in `proto/go` (Ping bytes), `webspace_proto_tests "[.golden-print]"` for C++, and `go test -run 'TestGoldenWelcome|TestGoldenLogicState' -update` (writes `testdata/golden_welcome.hex` and `golden_logic_state.hex`). After changing `quant.go`, rerun `go run ./cmd/quantvectors > ../testdata/quant_vectors.json`.
5. Commit the schema and both generated outputs together. CI runs `python tools/build.py proto --check`.

## Tests

```
cd proto/go && go test ./...
cmake -S proto/cpp -B build/proto -G Ninja && cmake --build build/proto && ctest --test-dir build/proto
```

Both sides decode each other's golden encoding of `Ping(42)`, C++ decodes a Go-encoded `Welcome` (with users and a snapshot) and `LogicState`, and both quantisers match the same vectors, so a mismatch between the Go and C++ sides fails CI. Message flow and encodings: [docs/realtime.md](../docs/realtime.md).
