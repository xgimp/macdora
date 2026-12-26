#!/usr/bin/env bash
# RPM Fusion multimedia setup for Intel MacBook10,1 on Fedora Workstation.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin LC_ALL=C
[[ $EUID == 0 ]] || { echo "Run with sudo." >&2; exit 1; }
[[ $(cat /sys/class/dmi/id/product_name) == MacBook10,1 ]] || exit 1
release=$(rpm -E %fedora)
[[ $release =~ ^[0-9]+$ ]]
# Standalone runs have no desktop progress channel.
progress() {
    if [[ ${MACDORA_FIRST_LOGIN:-} == 1 ]]; then
        local file=/var/lib/macdora/progress
        printf '%s\n' "$1" > "$file.tmp" && chmod 0644 "$file.tmp" && mv -f "$file.tmp" "$file" || :
    fi
}
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
progress "5 Configuring RPM Fusion and OpenH264"
dnf -y install distribution-gpg-keys dnf5-plugins
command -v curl >/dev/null || dnf -y install curl
repos=()
for kind in free nonfree; do
    pkg=rpmfusion-$kind-release
    if rpm -q --quiet "$pkg"; then continue; fi
    file="$work/$pkg-$release.noarch.rpm"
    curl -fsSL --retry 3 --proto '=https' --proto-redir '=https' \
        "https://mirrors.rpmfusion.org/$kind/fedora/${file##*/}" -o "$file"
    key="/usr/share/distribution-gpg-keys/rpmfusion/RPM-GPG-KEY-rpmfusion-$kind-fedora-$release"
    mkdir "$work/$kind"
    rpmkeys --dbpath "$work/$kind" --import "$key"
    rpmkeys --dbpath "$work/$kind" --checksig --verbose "$file" | grep 'signature.*: OK'
    [[ $(rpm -qp --qf '%{NAME}-%{VERSION}' "$file") == "$pkg-$release" ]]
    repos+=("$file")
done
if (( ${#repos[@]} )); then dnf -y install "${repos[@]}"; fi
dnf config-manager setopt fedora-cisco-openh264.enabled=1
dnf -y install rpmfusion-free-appstream-data rpmfusion-nonfree-appstream-data
progress "6 Installing FFmpeg and multimedia codecs"
if rpm -q --quiet ffmpeg-free; then
    dnf -y swap ffmpeg-free ffmpeg --allowerasing
elif ! rpm -q --quiet ffmpeg; then
    dnf -y install ffmpeg --allowerasing
fi
dnf -y install @multimedia --setopt=install_weak_deps=False --exclude=PackageKit-gstreamer-plugin
progress "7 Installing Intel video acceleration"
dnf -y install intel-media-driver libva-utils
rpm -q ffmpeg intel-media-driver
