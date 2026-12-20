# syntax=docker/dockerfile:1
# wsd serving only the packed M5 city sample (build plan M5.8), for the
# Gate M5 device run. Kept apart from deploy/Dockerfile so the 340 MB city
# is generated and packed only when it changes. Build from the repository
# root:
#   docker build -f deploy/city.Dockerfile -t webspace-city .
# Serves /city; give it a [[redirect]] from /plaza to your main server so the
# city's portal home works.

# gltfpack from source, so the image builds on any host (release binaries
# are x86-64 only; Coolify hosts are often ARM64). Same version as
# tools/build.py (VERSIONS.md): meshoptimizer v1.3 with BasisU from
# zeux/basis_universal's gltfpack branch, as upstream builds its releases.
FROM --platform=$BUILDPLATFORM debian:bookworm-slim AS gltfpack
ARG MESHOPT_COMMIT=9e1f07b159d3cb777f1c67ed31fc11fd117986f4
ARG BASISU_COMMIT=88e813c46b3ff42e56ef947b3fa11eeee7a504b0
RUN apt-get update -q && apt-get install -y -q --no-install-recommends ca-certificates git cmake make g++ \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /b
RUN git init -q meshoptimizer && git -C meshoptimizer fetch -q --depth 1 https://github.com/zeux/meshoptimizer.git "$MESHOPT_COMMIT" \
 && git -C meshoptimizer checkout -q FETCH_HEAD \
 && git init -q basis_universal && git -C basis_universal fetch -q --depth 1 https://github.com/zeux/basis_universal.git "$BASISU_COMMIT" \
 && git -C basis_universal checkout -q FETCH_HEAD \
 && cmake -S meshoptimizer -B out -DCMAKE_BUILD_TYPE=Release -DMESHOPT_BUILD_GLTFPACK=ON \
      -DMESHOPT_GLTFPACK_BASISU_PATH=/b/basis_universal \
 && cmake --build out --target gltfpack -j "$(nproc)" \
 && out/gltfpack -v

# The packed city is the same on every arch: build it on the build host.
FROM --platform=$BUILDPLATFORM python:3.15-slim AS city
COPY --from=gltfpack /b/out/gltfpack /usr/local/bin/gltfpack
ENV GLTFPACK=/usr/local/bin/gltfpack
WORKDIR /src
COPY tools/build.py tools/build.py
COPY tools/pack tools/pack
COPY tools/gltfgen tools/gltfgen
COPY samples/city samples/city
RUN python3 samples/city/generate.py \
 && python3 tools/build.py pack samples/city -o /out/spaces \
 && rm -rf samples/city/*.glb

FROM --platform=$BUILDPLATFORM golang:1.27.5 AS build
# VERSION (release builds pass it) is reported as is; without it wsd
# reports the repository's VERSION + "-dev", with SOURCE_COMMIT beside it
# when the host passes one (Coolify: "Include source commit in build").
ARG TARGETOS TARGETARCH VERSION= SOURCE_COMMIT=
WORKDIR /src/server
COPY VERSION /src/VERSION
COPY proto/go /src/proto/go
COPY server/go.mod server/go.sum ./
RUN go mod download
COPY server/ .
RUN c="$(printf %.7s "$SOURCE_COMMIT")" && v="${VERSION:-$(cat /src/VERSION)-dev${c:++$c}}" && CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags "-s -w -X main.version=${v}" -o /out/wsd ./cmd/wsd \
    && mkdir -p /out/data

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/wsd /usr/local/bin/wsd
# Writable state ([avatars] dir, [crash] dir): point wsd.toml at /data/...
# and mount a volume there to keep it across deploys.
COPY --from=build --chown=nonroot:nonroot /out/data /data
COPY --from=city --chown=nonroot:nonroot /out/spaces /spaces
EXPOSE 8080
USER nonroot:nonroot
# GET /healthz: the saved data store opens and every room ticks. The image
# has no shell or curl, so wsd asks itself.
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD ["/usr/local/bin/wsd", "health", "--url", "http://127.0.0.1:8080/healthz"]
ENTRYPOINT ["/usr/local/bin/wsd"]
CMD ["serve", "--dir", "/spaces", "--listen", ":8080"]
