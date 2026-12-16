# syntax=docker/dockerfile:1
# wsd serving only the packed M5 city sample (build plan M5.8), for the
# Gate M5 device run. Kept apart from deploy/Dockerfile so the 340 MB city
# is generated and packed only when it changes. Build from the repository
# root:
#   docker build -f deploy/city.Dockerfile -t webspace-city .
# Serves /city; give it a [[redirect]] from /plaza to your main server so the
# city's portal home works.

# The packed city is the same on every arch: build it natively (gltfpack is x86-64).
FROM --platform=$BUILDPLATFORM python:3.13-slim AS city
WORKDIR /src
COPY tools/build.py tools/build.py
COPY tools/pack tools/pack
COPY tools/gltfgen tools/gltfgen
COPY samples/city samples/city
# build.py pack downloads the pinned, sha256-checked gltfpack.
RUN python3 samples/city/generate.py \
 && python3 tools/build.py pack samples/city -o /out/spaces \
 && rm -rf samples/city/*.glb

FROM --platform=$BUILDPLATFORM golang:1.27 AS build
ARG TARGETOS TARGETARCH VERSION=0.1.0-dev
WORKDIR /src/server
COPY proto/go /src/proto/go
COPY server/go.mod server/go.sum ./
RUN go mod download
COPY server/ .
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags "-s -w -X main.version=${VERSION}" -o /out/wsd ./cmd/wsd

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/wsd /usr/local/bin/wsd
COPY --from=city --chown=nonroot:nonroot /out/spaces /spaces
EXPOSE 8080
USER nonroot:nonroot
ENTRYPOINT ["/usr/local/bin/wsd"]
CMD ["serve", "--dir", "/spaces", "--listen", ":8080"]
