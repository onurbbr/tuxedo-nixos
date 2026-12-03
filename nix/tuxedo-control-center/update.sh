#!/usr/bin/env nix-shell
#! nix-shell -i bash -p nix

# Compute the source hash needed to bump tuxedo-control-center to a new
# version in default.nix.
#
# Usage: ./update.sh <tcc-version>
# Example: ./update.sh 3.1.4
#
# The values printed below go into default.nix:
#   - src.hash -> the fetchurl hash of the official RPM

set -eu -o pipefail

if [ "$#" -ne 1 ]; then
    >&2 echo "Error: Missing version parameter"
    >&2 echo
    >&2 echo "Usage: $0 tcc-version"
    >&2 echo
    >&2 echo "Example:"
    >&2 echo "$0 3.1.4"

    exit 1
fi

TUXEDO_VERSION="$1"

echo "Fetching RPM for v${TUXEDO_VERSION} ..."
SRC_HASH=$(nix-prefetch-url --type sha256 \
    "https://rpm.tuxedocomputers.com/fedora/45/x86_64/base/tuxedo-control-center_${TUXEDO_VERSION}.rpm" \
    | tail -1 | xargs nix hash to-sri --type sha256)

echo
echo "Update the following values in default.nix:"
echo
echo "  version = \"${TUXEDO_VERSION}\";"
echo "  src.hash = \"${SRC_HASH}\";"
