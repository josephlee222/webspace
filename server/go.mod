module github.com/josephlee222/webspace/server

go 1.27

require (
	github.com/BurntSushi/toml v1.6.0
	github.com/google/flatbuffers v26.12.11+incompatible
	github.com/josephlee222/webspace/proto/go v0.0.0
)

require github.com/coder/websocket v1.8.16 // indirect

replace github.com/josephlee222/webspace/proto/go => ../proto/go
