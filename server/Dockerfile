# syntax=docker/dockerfile:1
# Multi-arch image for wsd: docker buildx build --platform linux/amd64,linux/arm64 .

FROM --platform=$BUILDPLATFORM golang:1.27 AS build
ARG TARGETOS TARGETARCH VERSION=0.1.0-dev
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY . .
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags "-s -w -X main.version=${VERSION}" -o /out/wsd ./cmd/wsd

FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/wsd /usr/local/bin/wsd
VOLUME ["/spaces"]
EXPOSE 8080
USER nonroot:nonroot
ENTRYPOINT ["/usr/local/bin/wsd"]
CMD ["serve", "--dir", "/spaces", "--listen", ":8080"]
