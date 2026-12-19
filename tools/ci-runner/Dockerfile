# syntax=docker/dockerfile:1
# Self-hosted GitHub Actions runner for the Linux arm64 checks (Go server
# tests and sample checks), for a Coolify host or any Docker host
# (README.md). Ubuntu 24.04 like GitHub's ubuntu-24.04 runners, so
# setup-python and setup-go pick the same builds (ImageOS). gcc is for
# `go test -race`; cmake and g++ let `build.py pack` build gltfpack, which
# has no arm64 release binary (kept in the cache volume after the first run).
FROM myoung34/github-runner:2.339.1-ubuntu-noble
RUN apt-get update -q && apt-get install -y -q --no-install-recommends \
      build-essential ca-certificates cmake curl git git-lfs python3 python3-venv unzip xz-utils \
 && rm -rf /var/lib/apt/lists/*
ENV ImageOS=ubuntu24 \
    AGENT_TOOLSDIRECTORY=/opt/hostedtoolcache \
    RUNNER_TOOL_CACHE=/opt/hostedtoolcache
# Cache folders the compose file keeps in volumes. Docker copies an empty
# volume's owner from the image, so the runner user (uid 1001) can write.
RUN mkdir -p /opt/hostedtoolcache /home/runner/.cache /home/runner/go \
 && chown -R 1001:121 /opt/hostedtoolcache /home/runner
