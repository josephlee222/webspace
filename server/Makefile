# Cross-compiles wsd for every supported OS and architecture.
#   make            build for this machine into bin/
#   make all        build the 6 release targets into bin/
#   make docker     build the container image
#   make test       run tests
# On Windows without make: go build -o bin/wsd.exe ./cmd/wsd

VERSION ?= $(shell git describe --tags --always --dirty 2>/dev/null || echo 0.1.0-dev)
LDFLAGS := -s -w -X main.version=$(VERSION)
TARGETS := linux/amd64 linux/arm64 windows/amd64 windows/arm64 darwin/amd64 darwin/arm64

.PHONY: build all test docker

build:
	CGO_ENABLED=0 go build -trimpath -ldflags "$(LDFLAGS)" -o bin/wsd$(shell go env GOEXE) ./cmd/wsd

all:
	@for t in $(TARGETS); do \
		os=$${t%/*}; arch=$${t#*/}; ext=; [ $$os = windows ] && ext=.exe; \
		echo "building $$os/$$arch"; \
		CGO_ENABLED=0 GOOS=$$os GOARCH=$$arch go build -trimpath -ldflags "$(LDFLAGS)" \
			-o bin/wsd-$$os-$$arch$$ext ./cmd/wsd || exit 1; \
	done

test:
	go test -race ./...

docker:
	docker build --build-arg VERSION=$(VERSION) -t webspace/wsd:$(VERSION) -f Dockerfile ..
