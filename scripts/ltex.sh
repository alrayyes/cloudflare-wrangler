#!/usr/bin/env sh
# Grammar and spelling, over the documents a human wrote.
#
# One script so the pre-push hook and the CI job run the same command. A linter
# whose invocation lives inline in the workflow is the one that ends up missing
# from the hooks, and the copy that knows less is the one that fails a commit
# over prose nobody wrote.
#
# It runs ghcr.io/alrayyes/ltex-cli-plus, the image .github/ltex/Dockerfile
# pins, so a machine needs docker and nothing else, and the hook and CI cannot
# use different versions. Where ltex-cli-plus is already on PATH, as inside that
# image, it runs as it is.
set -eu

cd "$(dirname "$0")/.."

# The files are named rather than passing `.`: LTeX traverses recursively and
# reads plain text as prose, so a bare dot lints the committed Vale vocabulary
# as though it were a document. CHANGELOG.md is left out because release-please
# writes it from commit subjects and nobody can fix it in place.
#
# It reports findings with exit code 3, not 1. `set -e` catches any non-zero,
# which is the right test - anything checking for 1 specifically would pass a
# failing document.
if command -v ltex-cli-plus >/dev/null 2>&1; then
	exec ltex-cli-plus --client-configuration=.ltex.json README.md CONTRIBUTING.md
fi

if ! command -v docker >/dev/null 2>&1; then
	echo "ltex needs docker, or ltex-cli-plus on PATH" >&2
	exit 1
fi
image=$(sed -n 's/^FROM //p' .github/ltex/Dockerfile)
if [ -z "$image" ]; then
	echo "no ltex-cli-plus image in .github/ltex/Dockerfile" >&2
	exit 1
fi
# Pulled first, so a download that fails is named and never read as a prose
# finding.
if ! docker image inspect "$image" >/dev/null 2>&1 && ! docker pull "$image"; then
	echo "could not pull $image" >&2
	exit 1
fi
exec docker run --rm --user "$(id -u):$(id -g)" -v "$(pwd -P):/work:ro" -w /work \
	--entrypoint /usr/local/bin/ltex-cli-plus "$image" \
	--client-configuration=.ltex.json README.md CONTRIBUTING.md
