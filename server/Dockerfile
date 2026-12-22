# syntax=docker/dockerfile:1
# Multi-arch image for wsd. Build from the repository root:
#   docker buildx build --platform linux/amd64,linux/arm64 -f server/Dockerfile .

FROM --platform=$BUILDPLATFORM golang:1.27.5 AS source
WORKDIR /src/server
COPY server/go.mod server/go.sum ./
RUN go mod download
COPY server/ .

# The app for browsers, which wsd carries (fetch.sh says where it comes from).
# SOURCE_COMMIT makes a new commit look for a newer one.
FROM source AS with-web
ARG WEB_APP=https://github.com/josephlee222/webspace/releases/download/web-app/web-app.tar SOURCE_COMMIT=
RUN echo "commit ${SOURCE_COMMIT:-unknown}" && WEB_APP="$WEB_APP" sh internal/webapp/fetch.sh

FROM with-web AS build
ARG TARGETOS TARGETARCH VERSION=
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
