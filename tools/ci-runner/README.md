# Self-hosted CI runner

A GitHub Actions runner in a container, for the Linux arm64 checks: the Go server tests (`server.yml`) and the sample checks (`samples.yml`). Everything else stays on GitHub's runners. The image is [myoung34/github-runner](https://github.com/myoung34/docker-github-actions-runner) (Ubuntu 24.04) with the compilers the checks need; it builds for the host's own chip.

## How jobs pick it

Both workflows have a `ubuntu-24.04-arm` matrix entry. When the repository variable `COOLIFY_RUNNER` holds a runner label (`webspace-coolify`), that entry runs on the runner with that label; when the variable is empty or missing, it runs on GitHub's `ubuntu-24.04-arm`. Pull requests from forks always use GitHub's runner. Delete the variable to switch back at once, for example while the host is down: a job for a label with no runner online waits in the queue.

## Set it up on Coolify

1. **Token.** GitHub > Settings > Developer settings > [Fine-grained tokens](https://github.com/settings/personal-access-tokens/new): repository access *Only select repositories* (this one), permission *Administration: Read and write*. The runner uses it only to register itself, and unsets it before it runs a job.
2. **Application.** In Coolify, a new resource from this repository (branch `main`), build pack *Docker Compose*, base directory `/tools/ci-runner`, compose file `/docker-compose.yml`. Set the environment variable `ACCESS_TOKEN` to the token and deploy. The runner appears under the repository's Settings > Actions > Runners as `coolify-arm64`.
3. **Switch.** Repository Settings > Secrets and variables > Actions > Variables: add `COOLIFY_RUNNER` = `webspace-coolify`.
4. **Forks.** The repository is public, so a pull request from a fork could edit a workflow to run on this runner. Settings > Actions > General > *Approval for running fork pull request workflows from contributors*: choose *Require approval for all external contributors*, and approve only pull requests you have read.

`REPO_URL`, `RUNNER_NAME` and `RUNNER_LABEL` can be overridden the same way as `ACCESS_TOKEN`, for a fork or a second runner.

## Resources

The runner may use every core, at a quarter of the CPU weight of the host's other containers (`cpu_shares: 256`), so live services win when both are busy; memory is capped at 8 GB. One runner runs one job at a time. The tool cache, `~/.cache` (pip, the Go build cache, the gltfpack build) and `~/go` (Go modules) are volumes, so they survive redeploys.

## Updating

Dependabot bumps the base image tag weekly. The runner also updates itself when GitHub releases a new version, so it keeps working between image bumps.
