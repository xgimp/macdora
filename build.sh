#!/usr/bin/env bash
set -euo pipefail

usage() {
    printf 'Usage: %s [--prepare-only]\n' "${0##*/}" >&2
    exit 2
}

if (( $# > 1 )); then usage; fi
case ${1:-} in
    '') prepare_only=false ;;
    --prepare-only) prepare_only=true ;;
    *) usage ;;
esac

project_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
upstream_url=https://forge.fedoraproject.org/releng/kiwi-descriptions.git
read -r upstream_revision < "$project_dir/upstream-revision.txt"
if [[ ! $upstream_revision =~ ^[0-9a-f]{40}$ ]]; then
    echo 'upstream-revision.txt must contain a full Git commit ID.' >&2
    exit 1
fi

if ! "$prepare_only"; then
    if (( EUID != 0 )); then
        echo 'Run the ISO build with sudo on Fedora or as root in the build container.' >&2
        exit 1
    fi
    for tool in kiwi-ng checkisomd5; do
        command -v "$tool" >/dev/null || { echo "Missing $tool. See README.md." >&2; exit 1; }
    done
fi

mkdir -p "$project_dir/.build"
build_dir=$(mktemp -d "$project_dir/.build/run.XXXXXXXX")
description="$build_dir/kiwi-descriptions"
printf 'Build workspace: %s\n' "$build_dir"
git init --quiet "$description"
git -C "$description" fetch --quiet --depth=1 "$upstream_url" "$upstream_revision"
git -C "$description" checkout --quiet --detach FETCH_HEAD
[[ $(git -C "$description" rev-parse HEAD) == "$upstream_revision" ]]

for patch in "$project_dir"/patches/*.patch; do
    git -C "$description" apply --check --whitespace=error-all "$patch"
    git -C "$description" apply --whitespace=error-all "$patch"
done
cp -a -- "$project_dir/Macdora" "$description/"
install -m 0644 "$project_dir/teams/macdora.xml" "$description/teams/macdora.xml"

if "$prepare_only"; then
    printf 'Prepared KIWI description: %s\n' "$description"
    exit 0
fi

result_dir="$build_dir/result-build"
kiwi-ng --kiwi-file=Fedora.kiwi --profile=Macdora --type=iso system build \
    --description="$description" --target-dir="$result_dir"

shopt -s nullglob
images=("$result_dir/"*.iso)
if (( ${#images[@]} != 1 )); then
    echo 'Expected one ISO in the KIWI result directory.' >&2
    exit 1
fi
checkisomd5 "${images[0]}"

mkdir -p "$project_dir/output"
out=Macdora-45-x86_64.iso
checksum="$build_dir/$out.sha256"
printf '%s  %s\n' "$(sha256sum -- "${images[0]}" | cut -d ' ' -f 1)" "$out" > "$checksum"
# Move only a verified finished image. Keep the KIWI logs and build tree for diagnosis.
chmod 0644 "${images[0]}" "$checksum"
mv -- "${images[0]}" "$project_dir/output/$out"
mv -- "$checksum" "$project_dir/output/$out.sha256"
printf 'ISO ready: %s\n' "$project_dir/output/$out"
