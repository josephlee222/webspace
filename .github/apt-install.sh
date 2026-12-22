#!/usr/bin/env bash
# Installs Ubuntu packages in a CI job: .github/apt-install.sh [OPTION...] PACKAGE...
#
# A mirror that accepts the connection and then sends nothing held a job for
# over 20 minutes. So each try has a limit, and there are three.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
options=(-q -o Acquire::Retries=2 -o Acquire::http::Timeout=20 -o Acquire::https::Timeout=20)
for try in 1 2 3; do
    if sudo timeout -k 10 90 apt-get "${options[@]}" update &&
        sudo timeout -k 10 240 apt-get "${options[@]}" install -y "$@" > /dev/null; then
        exit 0
    fi
    echo "apt-get: try $try did not work"
done
exit 1
