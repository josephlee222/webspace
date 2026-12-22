# syntax=docker/dockerfile:1
# wsd with the sample spaces baked in, for one-click hosting (Coolify,
# Docker, any container host). Build from the repository root:
#   docker build -f deploy/Dockerfile -t webspace-demo .
# SAMPLES names the samples to bake in, by folder; without it every sample but
# the city (about 155 MB of districts before packing), which has a server of
# its own:
#   docker build -f deploy/Dockerfile --build-arg SAMPLES=city -t webspace-city .
# Give such a server a [[redirect]] from /plaza to your main one, so its
# portals home work.
# Spaces are served from /spaces; mount a volume at /spaces/<name> to add
# your own next to the samples. The host's reverse proxy should terminate
# HTTPS: clients only open public spaces over https://.

# Samples are packed (meshopt geometry, KTX2 textures):
# about a quarter of the download. Apps from 0.1.0 on read packed spaces.
# gltfpack from source, so the image builds on any host (release binaries
# are x86-64 only; Coolify hosts are often ARM64). Same version as
# tools/buildkit/spaces.py (VERSIONS.md): meshoptimizer v1.3 with BasisU from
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

FROM --platform=$BUILDPLATFORM golang:1.27.5 AS source
WORKDIR /src/server
COPY VERSION /src/VERSION
COPY server/go.mod server/go.sum ./
RUN go mod download
COPY server/ .

# wsd for the build host: it builds the voxel spaces.
FROM source AS wsd-host
RUN CGO_ENABLED=0 go build -trimpath -o /out/wsd ./cmd/wsd

# The voxel kit. Samples are generated and packed on the build host: the
# output is the same on every arch.
FROM --platform=$BUILDPLATFORM python:3.15-slim AS kit
WORKDIR /src
COPY tools/build.py tools/build.py
COPY tools/buildkit tools/buildkit
COPY tools/pack tools/pack
COPY tools/gltfgen tools/gltfgen
# The kit's block letters are the piece library's.
COPY server/internal/pieces/library/font.json server/internal/pieces/library/font.json
# numpy for the voxel kit (wheels exist for amd64 and arm64).
RUN pip install --no-cache-dir -r tools/gltfgen/requirements.txt

# A sample is made by its generate.py, or by wsd from its voxspace.json.
FROM kit AS generated
ARG SAMPLES=
COPY --from=wsd-host /out/wsd /usr/local/bin/wsd
ENV WSD_BIN=/usr/local/bin/wsd
COPY samples samples
RUN mkdir /made \
 && list="${SAMPLES:-$(ls samples/*/generate.py samples/*/voxspace.json | cut -d/ -f2 | sort -u | grep -vx city)}" \
 && for s in $list; do \
      if [ -f "samples/$s/generate.py" ]; then python3 "samples/$s/generate.py"; else wsd build "samples/$s"; fi || exit 1; \
    done \
 && for s in $list; do mv "samples/$s" /made/ || exit 1; done

# Packing is the slow part. It has a stage of its own, so a server change
# that leaves the generated files as they were reuses the packed ones.
FROM kit AS packed
COPY --from=gltfpack /b/out/gltfpack /usr/local/bin/gltfpack
ENV GLTFPACK=/usr/local/bin/gltfpack
COPY --from=generated /made samples
RUN python3 tools/build.py pack samples/* -o /out/spaces && rm -rf samples

# The app for browsers, which wsd carries (fetch.sh says where it comes from).
# SOURCE_COMMIT makes a new commit look for a newer one.
FROM source AS with-web
ARG WEB_APP=https://github.com/josephlee222/webspace/releases/download/web-app/web-app.tar SOURCE_COMMIT=
RUN echo "commit ${SOURCE_COMMIT:-unknown}" && WEB_APP="$WEB_APP" sh internal/webapp/fetch.sh

FROM with-web AS build
# VERSION (release builds pass it) is reported as is; without it wsd
# reports the repository's VERSION + "-dev", with SOURCE_COMMIT beside it
# when the host passes one (Coolify: "Include source commit in build").
ARG TARGETOS TARGETARCH VERSION= SOURCE_COMMIT=
RUN c="$(printf %.7s "$SOURCE_COMMIT")" && v="${VERSION:-$(cat /src/VERSION)-dev${c:++$c}}" && CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags "-s -w -X main.version=${v}" -o /out/wsd ./cmd/wsd \
    && mkdir -p /out/data

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/wsd /usr/local/bin/wsd
# Writable state ([avatars] dir, [crash] dir): point wsd.toml at /data/...
# and mount a volume there to keep it across deploys.
COPY --from=build --chown=nonroot:nonroot /out/data /data
COPY --from=packed --chown=nonroot:nonroot /out/spaces /spaces
EXPOSE 8080
USER nonroot:nonroot
# GET /healthz: the saved data store opens and every room ticks. The image
# has no shell or curl, so wsd asks itself.
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD ["/usr/local/bin/wsd", "health", "--url", "http://127.0.0.1:8080/healthz"]
ENTRYPOINT ["/usr/local/bin/wsd"]
CMD ["serve", "--dir", "/spaces", "--listen", ":8080"]
