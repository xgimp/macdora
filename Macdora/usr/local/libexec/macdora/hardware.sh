#!/usr/bin/env bash
set -euo pipefail
export PATH=/usr/sbin:/usr/bin LC_ALL=C
source_dir=$(dirname -- "${BASH_SOURCE[0]}")
kernel=$(uname -r)

fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ $EUID == 0 && $(cat /sys/class/dmi/id/product_name) == MacBook10,1 ]] ||
    fail 'Run as root on MacBook10,1.'
[[ $(grubby --default-kernel) == */vmlinuz-"$kernel" ]] ||
    fail 'Boot the default kernel before installing the drivers.'
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

checkout() {
    local url=$1 revision=$2 destination=$3
    git init --quiet "$destination"
    git -C "$destination" fetch --quiet --depth=1 "$url" "$revision"
    git -C "$destination" checkout --quiet --detach FETCH_HEAD
    [[ $(git -C "$destination" rev-parse HEAD) == "$revision" ]]
}

install_module() {
    local name=$1 version=$2 module=$3 module_path
    if ! dkms status -m "$name" -v "$version" -k "$kernel" | grep -F ': installed' >/dev/null; then
        dkms install -m "$name" -v "$version" -k "$kernel" --force
    fi
    depmod -a "$kernel"
    module_path=$(modinfo -k "$kernel" -n "$module")
    [[ $module_path == */extra/* || $module_path == */updates/* ]] ||
        fail "The kernel would load the wrong module at $module_path."
    printf 'Module %s\n' "$module_path"
}

install_software_volume() {
    local codec card_number= card_path bus_path device_name
    local mixer_config=51-macbook-cs4208-softvol.conf
    local mixer_destination="/etc/wireplumber/wireplumber.conf.d/$mixer_config"

    for codec in /sys/bus/hdaudio/devices/hdaudioC*D*; do
        [[ -r $codec/vendor_id && $(< "$codec/vendor_id") == 0x10134208 ]] || continue
        [[ ${codec##*/} =~ ^hdaudioC([0-9]+)D[0-9]+$ ]] || continue
        if [[ -n $card_number && $card_number != "${BASH_REMATCH[1]}" ]]; then
            fail 'Found more than one ALSA card with a Cirrus CS4208 codec.'
        fi
        card_number=${BASH_REMATCH[1]}
    done
    [[ -n $card_number ]] || fail 'The Cirrus CS4208 codec was not detected. Restart and retry audio setup.'

    card_path="/sys/class/sound/card$card_number"
    bus_path=$(udevadm info --query=property --property=ID_PATH --value --path="$card_path") &&
        [[ $bus_path =~ ^pci-[[:xdigit:]]{4}:[[:xdigit:]]{2}:[[:xdigit:]]{2}\.[0-7]$ ]] ||
        fail "Could not determine the PCI path of the Cirrus CS4208 card at $card_path."

    # WirePlumber replaces the colons in the PCI path with underscores.
    device_name="alsa_card.${bus_path//:/_}"
    sed "s/@DEVICE_NAME@/$device_name/" "$source_dir/$mixer_config.in" > "$work/$mixer_config"
    install -D -m 0644 "$work/$mixer_config" "$mixer_destination"
    restorecon "$mixer_destination"
    printf 'Enabled software volume control for %s\n' "$device_name"
}

install_audio() {
    dnf -y install dkms gcc make "kernel-devel-$kernel" elfutils-libelf-devel \
        git patch xz tar gzip dracut
    command -v curl >/dev/null || dnf -y install curl
    local source=/usr/src/macbook12-audio-driver-0.1
    checkout https://github.com/leifliddy/macbook12-audio-driver.git \
        e204ce5649c9a48b2e73109a0d102139b75b66bb "$work/audio"
    install -d -m 0755 "$work/source"
    (
        cd "$work/audio"
        install -m 0644 dkms.conf Makefile_cirrus Makefile_cs420x prepare.ubuntu-hwe.py "$work/source/"
        install -m 0755 prepare.cirrus.driver.sh "$work/source/"
        cp -r patch_cirrus "$work/source/"
    )
    if [[ -e $source ]]; then
        diff -qr "$work/source" "$source" || fail "Review the existing driver source at $source."
    else
        cp -a "$work/source" "$source"
        restorecon -RF "$source"
    fi
    install_module macbook12-audio-driver 0.1 snd_hda_codec_cs420x
    systemctl enable dkms.service
    dracut --force --gzip --kver "$kernel"
    install_software_volume
}

install_camera() {
    dnf -y install dnf5-plugins which
    checkout https://github.com/patjak/facetimehd-firmware.git \
        961774dc3bbcb77c5b1ed257b179fb37d0d9534e "$work/camera"
    (
        cd "$work/camera"
        # Require HTTPS and certificate verification for Apple's range requests.
        sed -i "s/curl -k -s -L /curl --proto '=https' --proto-redir '=https' -fsSL /g" Makefile
        make FW_VER=5.60.0
        sha256sum -c - <<'CHECKSUMS'
240ef2e991f1d089d8228ce11d92b66bfa4b3d7289ec4fee228b64a713024330  firmware.bin
b7a38aef2755721bb28c92d84a15654b17e9fb3b0a0f088a384a981fc8fe16d6  1675_01XX.dat
CHECKSUMS
        install -d -m 0755 /usr/lib/firmware/facetimehd
        install -m 0644 firmware.bin 1675_01XX.dat /usr/lib/firmware/facetimehd/
        restorecon -RF /usr/lib/firmware/facetimehd
    )
    local repo=copr:copr.fedorainfracloud.org:frgt10:facetimehd-dkms version
    if ! dnf -q repo list --enabled | awk '{print $1}' | grep -Fx "$repo" >/dev/null; then
        dnf -y copr enable frgt10/facetimehd-dkms
    fi
    dnf -y install --from-repo="$repo" facetimehd
    version=$(rpm -q --qf '%{VERSION}' facetimehd)
    install_module facetimehd "$version" facetimehd
}

install_suspend() {
    local wifi=/sys/bus/pci/devices/0000:02:00.0
    [[ $(cat "$wifi/vendor") == 0x14e4 && $(cat "$wifi/device") == 0x43a3 &&
       $(realpath "$wifi") == */0000:00:1d.0/0000:02:00.0 ]] ||
        fail 'Unexpected Broadcom Wi-Fi PCIe layout.'
    local units=/etc/systemd/system
    local dropins="$units/systemd-suspend.service.d"
    local suspend="$source_dir/suspend"
    local -a helpers=(/usr/local/libexec/macbook-sleep /usr/local/libexec/macbook-wifi-recover)
    local -a configs=("$units/macbook-wifi-recover.service" "$dropins/50-macbook-camera.conf"
                      "$dropins/60-macbook-wifi.conf")
    local file
    for file in "${helpers[@]}" "${configs[@]}"; do
        if [[ -L $file || ( -e $file && ! -f $file ) ]]; then
            fail "Unexpected file type at $file."
        fi
        if [[ -f $file ]] && ! cmp -s "$suspend/${file##*/}" "$file"; then
            fail "Review the existing suspend or Wi-Fi configuration at $file."
        fi
    done
    for file in "${helpers[@]}"; do
        install -D -m 0755 "$suspend/${file##*/}" "$file"
    done
    for file in "${configs[@]}"; do
        install -D -m 0644 "$suspend/${file##*/}" "$file"
    done
    restorecon -v /usr/local/libexec "$dropins" "${helpers[@]}" "${configs[@]}"
    grubby --update-kernel=ALL --args=pcie_port_pm=off
    systemctl daemon-reload
    systemctl enable --now macbook-wifi-recover.service
    systemctl is-active --quiet macbook-wifi-recover.service
}

case ${1:-} in
    audio) install_audio ;;
    camera) install_camera ;;
    suspend) install_suspend ;;
    *) fail 'Expected audio, camera or suspend.' ;;
esac
