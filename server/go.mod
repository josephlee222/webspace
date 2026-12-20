module github.com/josephlee222/webspace/server

go 1.27

toolchain go1.27.5

require (
	github.com/BurntSushi/toml v1.6.0
	github.com/coder/websocket v1.8.16
	github.com/google/flatbuffers v26.12.11+incompatible
	github.com/josephlee222/webspace/proto/go v0.0.0
	go.etcd.io/bbolt v1.5.1
	golang.org/x/crypto v0.62.0
	golang.org/x/net v0.65.0
)

require (
	golang.org/x/sys v0.51.0 // indirect
	golang.org/x/text v0.45.0 // indirect
	rsc.io/qr v0.2.0 // indirect
)

replace github.com/josephlee222/webspace/proto/go => ../proto/go
