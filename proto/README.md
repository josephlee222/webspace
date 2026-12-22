# proto

What more than one part of the project knows, written down once: the realtime protocol and the contract file.

The realtime protocol shared by the client and `wsd`, defined once in `webspace.fbs` (FlatBuffers v26.12.11).

| Path | Contents |
| --- | --- |
| `webspace.fbs` | The schema: `Envelope` with a `ProtocolVersion` and a `Message` union |
| `contract.json` | The limits, word lists and text patterns the server, app, voxel tools and JSON schemas share |
| `../server/proto/` | Go package of the server's module: encode/decode helpers and tests |
| `../server/proto/wsproto/` | Generated Go code (do not edit) |
| `cpp/` | CMake target `webspace::proto` (headers only) and Catch2 tests |
| `cpp/include/webspace/proto/` | Generated C++ headers (do not edit) and `quant.hpp` (hand-written quantisation) |
| `../server/proto/messages.go`, `quant.go` | Encode/Read helpers for every message; position, velocity and rotation quantisation |
| `../server/proto/logic.go` | Space logic messages (protocol 3): `LogicInput`, `LogicState`, `LogicEffect` |
| `testdata/` | Cross-language fixtures: `quant_vectors.json`, `golden_welcome.hex`, `golden_logic_state.hex` |

Each WebSocket binary frame is one `Envelope` with the file identifier `WSP1`. The union's type tag is the 1-byte message type from the spec.

## Changing the protocol

1. Edit `webspace.fbs`. Append only; never reorder or remove fields or union members.
2. Bump `ProtocolVersion.Current`, keeping the old value as a named version. Clients keep sending their Hello in a `V2` envelope with their version in `Hello.protocol`, so every server since v0.1 reads it; servers answer with the version they speak in `Welcome.protocol` and send new messages only to clients that speak them.
3. Run `python tools/build.py proto` (downloads the pinned `flatc` on first use).
4. If encodings changed, refresh the golden data: `go run ./proto/cmd/golden` in `server` (Ping bytes), `webspace_proto_tests "[.golden-print]"` for C++, and `go test ./proto -run 'TestGoldenWelcome|TestGoldenLogicState' -update` (writes `testdata/golden_welcome.hex` and `golden_logic_state.hex`). After changing `quant.go`, rerun `go run ./proto/cmd/quantvectors > ../proto/testdata/quant_vectors.json`.
5. Commit the schema and both generated outputs together. CI runs `python tools/build.py proto --check`.

## Changing a shared limit or list

`contract.json` holds every limit, word list and text pattern that more than one part of the project knows, such as the most cubes in a build canvas or the names of the portal frames. Never type such a value again in code.

1. Edit or add the entry in `contract.json`: `value` (a number, a size such as `"256 KiB"`, a list of words or a regular expression without `^` and `$`), `about` (what it counts), `cpp` (its C++ type, when `int` or `double` does not fit) and `schema` (where the value stands in `docs/schemas`, such as `logic#/$defs/name/maxLength`).
2. Run `python tools/build.py proto`. It writes the value for every language and into the schemas.
3. Use it by its name in each language, and commit the generated files too. CI runs `python tools/build.py proto --check`.

| Written to | An entry named `MaxSets` is |
| --- | --- |
| `server/internal/contract/contract.go` | `contract.MaxSets` |
| `proto/cpp/include/webspace/proto/contract_generated.h` | `webspace::contract::kMaxSets` |
| `client/runtime/contract.gd` | `Contract.MAX_SETS` |
| `tools/gltfgen/contract.py` | `contract.MAX_SETS` |
| `docs/schemas/*.schema.json` | the number at each `schema` place |

A value that only one part knows stays a constant in that part.

## Tests

```
cd server && go test ./proto/...
cmake -S proto/cpp -B build/proto -G Ninja && cmake --build build/proto && ctest --test-dir build/proto
```

Both sides decode each other's golden encoding of `Ping(42)`, C++ decodes a Go-encoded `Welcome` (with users and a snapshot) and `LogicState`, and both quantisers match the same vectors, so a mismatch between the Go and C++ sides fails CI. Message flow and encodings: [docs/realtime.md](../docs/realtime.md).
