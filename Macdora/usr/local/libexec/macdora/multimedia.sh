#!/usr/bin/env bash
# RPM Fusion multimedia setup for Intel MacBook10,1 on Fedora Workstation.
set -euo pipefail
export PATH=/usr/sbin:/usr/bin LC_ALL=C

if (( EUID != 0 )); then
    echo "Run with sudo." >&2
    exit 1
fi
[[ $(cat /sys/class/dmi/id/product_name) == MacBook10,1 ]] || exit 1

fedora_release=$(rpm -E %fedora)
[[ $fedora_release =~ ^[0-9]+$ ]]

# Standalone runs have no desktop progress channel.
report_progress() {
    [[ ${MACDORA_FIRST_LOGIN:-} == 1 ]] || return 0

    local progress_file=/var/lib/macdora/progress
    printf '%s\n' "$1" > "$progress_file.tmp" &&
        chmod 0644 "$progress_file.tmp" &&
        mv -f "$progress_file.tmp" "$progress_file" || :
}

install_rpm_fusion_repositories() {
    local repository release_package rpm_file signing_key key_database
    local -a verified_packages=()

    for repository in free nonfree; do
        release_package="rpmfusion-$repository-release"
        if rpm -q --quiet "$release_package"; then
            continue
        fi

        rpm_file="$work_dir/$release_package-$fedora_release.noarch.rpm"
        curl -fsSL --retry 3 --proto '=https' --proto-redir '=https' \
            "https://mirrors.rpmfusion.org/$repository/fedora/${rpm_file##*/}" \
            -o "$rpm_file"

        # Verify each repository package against its own Fedora-distributed key.
        signing_key="/usr/share/distribution-gpg-keys/rpmfusion/RPM-GPG-KEY-rpmfusion-$repository-fedora-$fedora_release"
        key_database="$work_dir/$repository"
        mkdir "$key_database"
        rpmkeys --dbpath "$key_database" --import "$signing_key"
        rpmkeys --dbpath "$key_database" --checksig --verbose "$rpm_file" |
            grep 'signature.*: OK'
        [[ $(rpm -qp --qf '%{NAME}-%{VERSION}' "$rpm_file") == "$release_package-$fedora_release" ]]
        verified_packages+=("$rpm_file")
    done

    if (( ${#verified_packages[@]} > 0 )); then
        dnf -y install "${verified_packages[@]}"
    fi
}

work_dir=$(mktemp -d)
trap 'rm -rf -- "$work_dir"' EXIT

report_progress "5 Configuring RPM Fusion and OpenH264"
dnf -y install distribution-gpg-keys dnf5-plugins
command -v curl >/dev/null || dnf -y install curl
install_rpm_fusion_repositories
dnf config-manager setopt fedora-cisco-openh264.enabled=1
dnf -y install rpmfusion-free-appstream-data rpmfusion-nonfree-appstream-data

report_progress "6 Installing FFmpeg and multimedia codecs"
if rpm -q --quiet ffmpeg-free; then
    dnf -y swap ffmpeg-free ffmpeg --allowerasing
elif ! rpm -q --quiet ffmpeg; then
    dnf -y install ffmpeg --allowerasing
fi
dnf -y install @multimedia --setopt=install_weak_deps=False --exclude=PackageKit-gstreamer-plugin

report_progress "7 Installing Intel video acceleration"
dnf -y install intel-media-driver libva-utils
rpm -q ffmpeg intel-media-driver
