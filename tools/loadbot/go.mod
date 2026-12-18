module github.com/josephlee222/webspace/tools/loadbot

go 1.27

toolchain go1.27.5

require (
	github.com/coder/websocket v1.8.16
	github.com/google/flatbuffers v26.12.11+incompatible
	github.com/josephlee222/webspace/proto/go v0.0.0
)

replace github.com/josephlee222/webspace/proto/go => ../../proto/go
