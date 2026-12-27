#!/bin/bash

: "${1?"Usage: $0 PIO_VERSION"}"

PIO_VERSION=$1
CONFIG=$2
HEADLESS=$3

scripts/sync_pioreactor_assets.sh "${PIOREACTOR_REPO:-../pioreactor}"

GIT_COMMIT="$(git show --format="%h" --no-patch)"

OUTPUT=pioreactor_leader_worker.img.zip

rm -f workspace/$OUTPUT

docker run --rm --privileged \
    -e PYYAML_WHEEL_MODE \
    -e NIGHTLY_DEPS \
    -e PIO_VERSION="$PIO_VERSION" \
    -e CUSTOPIZER_GIT_COMMIT="$GIT_COMMIT" \
    -e WORKER=1 \
    -e LEADER=1 \
    -e HEADLESS="$HEADLESS" \
    -v "$(pwd)"/workspace:/CustoPiZer/workspace/  -v "$CONFIG":/CustoPiZer/config.local ghcr.io/octoprint/custopizer:main \
    && (cd workspace/; zip $OUTPUT output.img) \
    && echo $OUTPUT \
    && md5sum workspace/$OUTPUT \
    && rm workspace/output.img
