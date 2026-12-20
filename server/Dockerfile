# syntax=docker/dockerfile:1
# Multi-arch image for wsd. Build from the repository root (wsd uses the
# shared protocol module in proto/go):
#   docker buildx build --platform linux/amd64,linux/arm64 -f server/Dockerfile .

FROM --platform=$BUILDPLATFORM golang:1.27.5 AS build
ARG TARGETOS TARGETARCH VERSION=
WORKDIR /src/server
COPY proto/go /src/proto/go
COPY server/go.mod server/go.sum ./
RUN go mod download
COPY server/ .
# Without VERSION, wsd reports the repository's VERSION + "-dev" (internal/version).
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags "-s -w ${VERSION:+-X main.version=${VERSION}}" -o /out/wsd ./cmd/wsd

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/wsd /usr/local/bin/wsd
VOLUME ["/spaces"]
EXPOSE 8080
USER nonroot:nonroot
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD ["/usr/local/bin/wsd", "health", "--url", "http://127.0.0.1:8080/healthz"]
ENTRYPOINT ["/usr/local/bin/wsd"]
CMD ["serve", "--dir", "/spaces", "--listen", ":8080"]
