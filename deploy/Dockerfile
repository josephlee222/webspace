# syntax=docker/dockerfile:1
# wsd with the sample spaces baked in, for one-click hosting (Coolify,
# Docker, any container host). Build from the repository root:
#   docker build -f deploy/Dockerfile -t webspace-demo .
# Spaces are served from /spaces; mount a volume at /spaces/<name> to add
# your own next to the samples. The host's reverse proxy should terminate
# HTTPS: clients only open public spaces over https://.

FROM python:3.13-slim AS samples
WORKDIR /src
COPY tools/gltfgen tools/gltfgen
COPY samples samples
RUN for g in samples/*/generate.py; do python3 "$g" || exit 1; done \
 && mkdir -p /out/spaces \
 && for d in samples/*/; do \
      [ -f "$d/space.json" ] || continue; \
      name=$(basename "$d"); mkdir -p "/out/spaces/$name"; \
      cp "$d/space.json" "/out/spaces/$name/"; \
      find "$d" -maxdepth 1 -type f \( -name '*.glb' -o -name '*.png' -o -name '*.jpg' -o -name '*.ktx2' -o -name '*.webp' \) \
        -exec cp {} "/out/spaces/$name/" \; ; \
    done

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
COPY --from=samples --chown=nonroot:nonroot /out/spaces /spaces
EXPOSE 8080
USER nonroot:nonroot
ENTRYPOINT ["/usr/local/bin/wsd"]
CMD ["serve", "--dir", "/spaces", "--listen", ":8080"]
