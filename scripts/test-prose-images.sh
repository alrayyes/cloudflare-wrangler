#!/usr/bin/env bash
# scripts/vale.sh and scripts/ltex.sh run Vale and ltex-cli-plus from the images
# pinned in .github/vale/Dockerfile and .github/ltex/Dockerfile. A fake docker
# records what it was asked to run, so nothing is pulled.
set -euo pipefail

# A hook run from a linked worktree exports GIT_DIR, and git obeys it over the
# directory it is told to work in.
for var in $(git rev-parse --local-env-vars); do unset "$var"; done

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
tmp=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$tmp"' EXIT

failed=0
fail() {
	echo "FAIL: $1"
	failed=1
}

mkdir -p "$tmp/repo/scripts" "$tmp/repo/.github/vale" "$tmp/repo/.github/ltex" "$tmp/tools" "$tmp/docker" "$tmp/ltex"
for s in vale.sh ltex.sh; do
	cp "$root/scripts/$s" "$tmp/repo/scripts/$s"
done
cp "$root/.github/vale/Dockerfile" "$tmp/repo/.github/vale/Dockerfile"
cp "$root/.github/ltex/Dockerfile" "$tmp/repo/.github/ltex/Dockerfile"

# PATH holds only these, so a docker, vale or ltex on this machine never counts.
for t in bash sh dirname sed grep id head cat; do
	ln -s "$(command -v "$t")" "$tmp/tools/$t"
done
cat >"$tmp/docker/docker" <<FAKE
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$tmp/docker.log"
[ "\$1" != image ] || exit "\${NO_IMAGE:-0}"
[ "\$1" != pull ] || exit "\${NO_PULL:-0}"
FAKE
chmod +x "$tmp/docker/docker"
cat >"$tmp/ltex/ltex-cli-plus" <<FAKE
#!/usr/bin/env bash
printf '%s\n' "\$*" >"$tmp/ltex.log"
FAKE
chmod +x "$tmp/ltex/ltex-cli-plus"

cd "$tmp/repo"

# try <dir...> -- <command...>: runs it with those shims and the tools on PATH.
try() {
	local p=""
	while [ "$1" != -- ]; do
		p="$p$1:"
		shift
	done
	shift
	: >"$tmp/docker.log"
	if env PATH="$p$tmp/tools" "$@" >"$tmp/log" 2>&1; then echo 0; else echo "$?"; fi
}

vale_image=$(sed -n 's/^FROM //p' .github/vale/Dockerfile)
ltex_image=$(sed -n 's/^FROM //p' .github/ltex/Dockerfile)
printf '%s\n' "$vale_image" | grep -Eq '^ghcr\.io/alrayyes/vale:[^ ]+@sha256:[0-9a-f]{64}$' || fail "the Vale pin is not an image by tag and digest: $vale_image"
printf '%s\n' "$ltex_image" | grep -Eq '^ghcr\.io/alrayyes/ltex-cli-plus:[^ ]+@sha256:[0-9a-f]{64}$' || fail "the ltex pin is not an image by tag and digest: $ltex_image"

[ "$(try "$tmp/docker" -- scripts/vale.sh --minAlertLevel=error README.md)" = 0 ] || fail "vale.sh failed: $(cat "$tmp/log")"
grep -Fq -- "run --rm --network=none --read-only --cap-drop=ALL --security-opt=no-new-privileges --user $(id -u):$(id -g) --volume $tmp/repo:/work:ro --workdir /work $vale_image --minAlertLevel=error README.md" "$tmp/docker.log" ||
	fail "vale.sh did not run the pinned image over the tree: $(cat "$tmp/docker.log")"
[ "$(try -- scripts/vale.sh README.md)" != 0 ] || fail "vale.sh passed without docker"

[ "$(try "$tmp/docker" -- sh scripts/ltex.sh)" = 0 ] || fail "the ltex image run failed: $(cat "$tmp/log")"
grep -Fq -- "run --rm --user $(id -u):$(id -g) -v $tmp/repo:/work:ro -w /work --entrypoint /usr/local/bin/ltex-cli-plus $ltex_image --client-configuration=.ltex.json README.md CONTRIBUTING.md" "$tmp/docker.log" ||
	fail "the pinned ltex image was not run over the documents: $(cat "$tmp/docker.log")"
! grep -q '^pull' "$tmp/docker.log" || fail "an image already here was pulled again"
[ "$(NO_IMAGE=1 try "$tmp/docker" -- sh scripts/ltex.sh)" = 0 ] || fail "a missing image was not pulled: $(cat "$tmp/log")"
grep -Fxq "pull $ltex_image" "$tmp/docker.log" || fail "the pinned image was not the one pulled"
[ "$(NO_IMAGE=1 NO_PULL=1 try "$tmp/docker" -- sh scripts/ltex.sh)" != 0 ] || fail "a failed pull passed"
grep -Fq "could not pull $ltex_image" "$tmp/log" || fail "a failed pull is not named: $(cat "$tmp/log")"
[ "$(try "$tmp/ltex" -- sh scripts/ltex.sh)" = 0 ] || fail "the ltex on PATH did not run: $(cat "$tmp/log")"
grep -Fq -- '--client-configuration=.ltex.json README.md CONTRIBUTING.md' "$tmp/ltex.log" || fail "ltex on PATH got the wrong arguments"
[ "$(try -- sh scripts/ltex.sh)" != 0 ] || fail "passed with neither docker nor ltex-cli-plus"
grep -Fq 'needs docker, or ltex-cli-plus on PATH' "$tmp/log" || fail "the missing tool is not named: $(cat "$tmp/log")"
: >.github/ltex/Dockerfile
[ "$(try "$tmp/docker" -- sh scripts/ltex.sh)" != 0 ] || fail "passed with no image pinned"
grep -Fq "no ltex-cli-plus image in .github/ltex/Dockerfile" "$tmp/log" || fail "the missing pin is not named: $(cat "$tmp/log")"

# Nothing is downloaded, synced or installed from this repository's scripts.
cd "$root"
! grep -nE 'curl|wget|vale sync|\.tar\.gz|\.tools' scripts/vale.sh scripts/ltex.sh package.json lefthook.yml .github/workflows/ci.yml ||
	fail "something still downloads or syncs"

exit "$failed"
