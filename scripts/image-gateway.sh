#!/bin/bash
set -euo pipefail
cd -P "$(dirname "$0")/.."

root="$PWD"
module="$root/Services/ImageGateway"
products="$root/.build/image-gateway"
evidence="$root/.local/image-gateway"
lab=(--package-path "$root/Labs/PrivateReading" --scratch-path "$root/.build/privacy-preview")

usage() {
    cat >&2 <<USAGE
usage: $0 COMMAND

  check              format, vet and test the Go module, then build it for Linux
  linux-test         run four core package suites as a non-root user in a local Linux container
  rehearse           check delivery, replay protection and recovery with the Swift preview on this Mac
  rehearse --linux   the same, with the gateway in hardened Linux containers
  rehearse --go      without the Swift preview. Works on Linux and combines with --linux
  image ARCH TAG     build the container image for amd64 or arm64

linux-test, rehearse --linux and image need a trusted local Docker socket.
For --linux, set IMAGE_GATEWAY_HOST_ADDRESS to the verified IPv4 address that maps to this host’s loopback.
Rehearsals raise each copy’s limit to 200 requests per second with a burst of 400.
USAGE
    exit 2
}

go_module() { (cd "$module" && go "$@"); }

# Pins every later Docker command to a socket on this computer. It only reads Docker’s settings, so a remote
# daemon never hears from this script. If DOCKER_HOST is set, this script uses it and ignores every context.
# That’s a rule of its own, so it clears the other settings instead of relying on Docker’s order.
use_local_docker() {
    local endpoint="${DOCKER_HOST:-}"
    if [[ -z "$endpoint" ]]; then
        endpoint="$(docker context inspect --format '{{.Endpoints.docker.Host}}')"
    fi
    if [[ "$endpoint" != unix:///* || ! -S "${endpoint#unix://}" ]]; then
        echo "Docker has to use a socket on this computer. Start a local Docker, then choose it with docker context use or DOCKER_HOST." >&2
        exit 1
    fi
    unset DOCKER_CONTEXT DOCKER_TLS DOCKER_TLS_VERIFY DOCKER_CERT_PATH
    # Buildx can have a remote builder of its own. This one belongs to the daemon above.
    export DOCKER_HOST="$endpoint" BUILDX_BUILDER=default
}

# The gateway’s containers connect to this address, and only the operator can confirm that it leads back here.
# On another network the same address can be someone else’s device, so there’s no default.
require_host_address() {
    if [[ -z "${IMAGE_GATEWAY_HOST_ADDRESS:-}" ]]; then
        echo "Set IMAGE_GATEWAY_HOST_ADDRESS to the private IPv4 address where your Docker’s containers reach this computer’s loopback. Confirm it first, because a wrong one can belong to another device." >&2
        exit 1
    fi
}

build_linux() {
    CGO_ENABLED=0 GOOS=linux GOARCH="$1" go_module build -trimpath -ldflags='-s -w' \
        -o "$products/linux-$1/image-gateway" ./cmd/image-gateway
}

check() {
    local unformatted
    unformatted="$(cd "$module" && gofmt -l .)"
    if [[ -n "$unformatted" ]]; then
        printf 'Go formatting differs. Run gofmt -w in %s:\n%s\n' "$module" "$unformatted" >&2
        exit 1
    fi
    go_module mod verify
    go_module mod tidy -diff
    go_module vet ./...
    # Go reuses a passing result and doesn’t notice when this file changes, so its tests read this checksum.
    IMAGE_GATEWAY_SCRIPT="$(cksum <"$root/scripts/image-gateway.sh")" go_module test -race ./...
    build_linux amd64
    build_linux arm64
}

linux_test() {
    local arch package tests="$products/linux-tests"
    use_local_docker
    arch="$(docker version --format '{{.Server.Arch}}')"
    mkdir -p "$tests"
    for package in gateway origin spent wire; do
        mkdir -p "$tests/internal/$package"
        CGO_ENABLED=0 GOOS=linux GOARCH="$arch" go_module test -c -o "$tests/internal/$package/run" "./internal/$package"
    done
    rm -rf "$tests/testdata" "$tests/deploy"
    cp -R "$module/testdata" "$module/deploy" "$tests/"
    docker run --rm --network none --user 65532:65532 --read-only --cap-drop ALL \
        --security-opt no-new-privileges:true --tmpfs /tmp:mode=1777 --volume "$tests:/tests:ro" \
        "${LINUX_TEST_IMAGE:-alpine:3.22}" /bin/sh -c '
            for run in /tests/internal/*/run; do
                cd "$(dirname "$run")" && ./run -test.timeout 3m || exit 1
            done'
}

rehearse() {
    local linux=0 swift=1 option arch
    for option in "$@"; do
        case "$option" in
        --linux) linux=1 ;;
        --go) swift=0 ;;
        *) usage ;;
        esac
    done
    if ((linux)); then
        use_local_docker
        require_host_address
    fi
    mkdir -p "$products"
    go_module build -trimpath -o "$products/image-gateway" ./cmd/image-gateway
    go_module build -trimpath -o "$products/rehearsal" ./cmd/rehearsal
    local command=("$products/rehearsal")
    if ((linux)); then
        arch="$(docker version --format '{{.Server.Arch}}')"
        build_linux "$arch"
        command+=(-linux-gateway "$products/linux-$arch/image-gateway" -dockerfile "$module/deploy/Dockerfile"
            -origin-address "$IMAGE_GATEWAY_HOST_ADDRESS" -evidence "$evidence/linux")
    else
        command+=(-gateway "$products/image-gateway" -evidence "$evidence/host")
    fi
    if ((swift)); then
        # Keep the turn after the build, because the rehearsal runs Swift tests.
        source scripts/queue.sh
        take_turn
        swift build -j 4 --build-tests "${lab[@]}"
        command+=(-- swift test --skip-build "${lab[@]}" --filter GatewayRehearsal)
    fi
    exec "${command[@]}"
}

image() {
    [[ "$1" == amd64 || "$1" == arm64 ]] || usage
    use_local_docker
    build_linux "$1"
    # A new folder each time, so a key or store left in .build can’t end up in the image.
    context="$(mktemp -d "$products/context.XXXXXX")"
    trap 'rm -rf "$context"' EXIT
    mkdir "$context/state"
    cp "$products/linux-$1/image-gateway" "$context/"
    docker build --platform "linux/$1" --network none --tag "$2" --file "$module/deploy/Dockerfile" "$context"
}

wants() { (($1 == $2)) || usage; }

case "${1:-}" in
check)
    wants $# 1
    check
    ;;
linux-test)
    wants $# 1
    linux_test
    ;;
rehearse)
    shift
    rehearse "$@"
    ;;
image)
    wants $# 3
    image "$2" "$3"
    ;;
*) usage ;;
esac
