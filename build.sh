#!/usr/bin/env bash
set -euo pipefail

usage() {
    printf 'Usage: %s [--prepare-only] [--latest-f45]\n       %s --update-f45\n' "${0##*/}" "${0##*/}" >&2
    exit 2
}

prepare_only=false
latest_f45=false
update_f45=false
for option in "$@"; do
    case $option in
        --prepare-only) prepare_only=true ;;
        --latest-f45) latest_f45=true ;;
        --update-f45) update_f45=true ;;
        *) usage ;;
    esac
done
if "$update_f45"; then
    if "$prepare_only"; then usage; fi
    latest_f45=true
fi

project_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
upstream_url=https://forge.fedoraproject.org/releng/kiwi-descriptions.git
pin_file="$project_dir/upstream-revision.txt"
output_dir="$project_dir/output"
if "$update_f45" || ! "$latest_f45"; then
    read -r pinned_revision < "$pin_file"
    if [[ ! $pinned_revision =~ ^[0-9a-f]{40}$ ]]; then
        echo 'upstream-revision.txt must contain a full Git commit ID.' >&2
        exit 1
    fi
fi
if "$latest_f45"; then
    upstream_ref=refs/heads/f45
    output_dir="$output_dir/testing-f45"
else
    upstream_ref=$pinned_revision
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
git -C "$description" fetch --quiet --depth=1 "$upstream_url" "$upstream_ref"
git -C "$description" checkout --quiet --detach FETCH_HEAD
upstream_revision=$(git -C "$description" rev-parse HEAD)
if ! "$latest_f45"; then
    [[ $upstream_revision == "$upstream_ref" ]]
fi
printf 'Fedora revision: %s (%s)\n' "$upstream_revision" "$upstream_ref"
if "$update_f45" && [[ $upstream_revision == "$pinned_revision" ]]; then
    echo 'The project is already pinned to the current Fedora f45 revision.'
    exit 0
fi

for patch in "$project_dir"/patches/*.patch; do
    printf 'Checking patch: %s\n' "${patch##*/}"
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

if "$latest_f45"; then
    # Serialize publication to the shared test output directory.
    exec {output_lock}>"$project_dir/.build/testing-f45.lock"
    flock "$output_lock"
fi
if "$update_f45" && [[ $(< "$pin_file") != "$pinned_revision" ]]; then
    echo 'upstream-revision.txt changed during the build. Leaving its current pin in place.' >&2
    exit 1
fi

mkdir -p "$output_dir"
out=Macdora-45-x86_64.iso
checksum="$build_dir/$out.sha256"
printf '%s  %s\n' "$(sha256sum -- "${images[0]}" | cut -d ' ' -f 1)" "$out" > "$checksum"
# Move only a verified finished image. Keep the KIWI logs and build tree for diagnosis.
chmod 0644 "${images[0]}" "$checksum"
mv -- "${images[0]}" "$output_dir/$out"
mv -- "$checksum" "$output_dir/$out.sha256"
if "$latest_f45"; then
    printf '%s\n' "$upstream_revision" > "$output_dir/upstream-revision.txt"
fi
if "$update_f45"; then
    (cd -- "$output_dir" && sha256sum --check "$out.sha256")
    # Replace the pin atomically and preserve its owner when building under sudo.
    pending_pin="$build_dir/upstream-revision.txt"
    printf '%s\n' "$upstream_revision" > "$pending_pin"
    chmod --reference="$pin_file" "$pending_pin"
    chown --reference="$pin_file" "$pending_pin"
    mv -T -- "$pending_pin" "$pin_file"
    printf 'Updated upstream-revision.txt to %s\n' "$upstream_revision"
fi
printf 'ISO ready: %s\n' "$output_dir/$out"
