#!/usr/bin/env bash
set -euo pipefail
export PATH=/usr/sbin:/usr/bin
state=/var/lib/macdora
[[ ! -e $state/complete ]] || exit 0
if [[ $(cat /sys/class/dmi/id/product_name) != MacBook10,1 ]]; then
    echo "Unsupported Mac model. Skipping Macdora."
    systemctl stop --no-block macdora-setup.timer
    exit 0
fi
# Wait until GNOME Initial Setup has created a local administrator.
session=$(loginctl show-seat seat0 -p ActiveSession --value) || exit 0
[[ -n $session ]] || exit 0
uid=$(loginctl show-session "$session" -p User --value) || exit 0
[[ $uid =~ ^[0-9]+$ && $uid -ge 1000 && -S /run/user/$uid/bus ]] || exit 0
case $(loginctl show-session "$session" -p Type --value) in
    wayland|x11) ;;
    *) exit 0 ;;
esac
account=$(id -nu "$uid")
id -nG "$account" | tr ' ' '\n' | grep -Fx wheel >/dev/null || exit 0
LC_ALL=C nmcli -t -f STATE general | grep "^connected" >/dev/null || exit 0
desktop() {
    runuser -u "$account" -- env XDG_RUNTIME_DIR="/run/user/$uid" \
        DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
        "$@"
}
notify() {
    desktop notify-send --app-name=Macdora -t 0 Macdora "$1" || :
}
report() {
    printf '%s\n' "$1" > "$state/progress.tmp"
    chmod 0644 "$state/progress.tmp"
    mv -f "$state/progress.tmp" "$state/progress"
}
show_setup() {
    # The user manager supplies the active Wayland/X11 environment.
    desktop systemd-run --user --collect --quiet --property=PartOf=graphical-session.target \
        /usr/bin/python3 /usr/local/libexec/macdora/setup-ui.py ||
        echo "Desktop progress window unavailable. Using notifications."
}
booted_default_kernel() {
    local default_kernel
    default_kernel=$(grubby --default-kernel) || return 2
    [[ ${default_kernel##*/} == "vmlinuz-$(uname -r)" ]]
}
restart_for_kernel() {
    report restart
    notify "Restart into the default kernel to continue Macdora Setup."
}

# Resume immediately after booting into the default kernel.
if [[ $(cat "$state/progress" 2>/dev/null) == restart ]]; then
    booted_default_kernel || exit 0
    rm -f "$state/attempt"
fi
# Back off after a failed download or build.
if [[ -f $state/attempt && $(find "$state/attempt" -mmin -15 -print) ]]; then exit 0; fi
touch "$state/attempt"
if [[ -e $state/camera ]]; then
    report "5 Configuring RPM Fusion and OpenH264"
elif [[ -e $state/suspend ]]; then
    report "4 Installing the FaceTime HD camera"
elif [[ -e $state/audio ]]; then
    report "3 Configuring suspend and Wi-Fi recovery"
elif [[ -e $state/updated ]]; then
    report "2 Installing the audio driver"
else
    report "1 Updating Fedora"
fi
show_setup

setup_error() {
    report "error $1"
    notify "$1 Check journalctl -u macdora-setup.service. Retrying in 15 minutes."
    exit 1
}

run_stage() {
    local stage=$1 progress=$2
    shift 2
    [[ ! -e $state/$stage ]] || return 0
    report "$progress"
    systemd-inhibit --what=sleep --mode=block --why="Running Macdora Setup" \
        /usr/bin/bash "$@" || return 1
    touch "$state/$stage"
}

if [[ ! -e $state/updated ]]; then
    notify "Updating Fedora. Keep the lid open and stay signed in."
    if ! systemd-inhibit --what=sleep --mode=block --why="Updating Fedora" \
        dnf -y upgrade --refresh; then
        setup_error "Fedora update failed."
    fi
    touch "$state/updated"
fi
if booted_default_kernel; then
    :
else
    if [[ $? == 2 ]]; then
        setup_error "Could not determine Fedora's default kernel."
    fi
    restart_for_kernel
    exit 0
fi
setup_dir=/usr/local/libexec/macdora
run_stage audio "2 Installing the audio driver" "$setup_dir/hardware.sh" audio ||
    setup_error "Audio setup failed."
run_stage suspend "3 Configuring suspend and Wi-Fi recovery" "$setup_dir/hardware.sh" suspend ||
    setup_error "Suspend setup failed."

pending=()
run_stage camera "4 Installing the FaceTime HD camera" "$setup_dir/hardware.sh" camera ||
    pending+=("Camera setup")
MACDORA_FIRST_LOGIN=1 run_stage multimedia "5 Configuring RPM Fusion and OpenH264" \
    "$setup_dir/multimedia.sh" || pending+=("Multimedia setup")
if (( ${#pending[@]} )); then
    if (( ${#pending[@]} == 1 )); then
        setup_error "${pending[0]} failed. Audio and suspend are configured. Restart before using sleep."
    else
        setup_error "Camera and multimedia setup failed. Audio and suspend are configured. Restart before using sleep."
    fi
fi

touch "$state/complete"
report done
systemctl stop --no-block macdora-setup.timer
notify "Setup complete. Save your work and restart before using sleep."
