# Macdora

Macdora builds a Fedora Workstation 45 Live ISO for the 2017 12-inch MacBook (MacBook10,1). The image uses Anaconda WebUI and offers a media check with load-to-RAM in GRUB.

To use the optional **Czech (QWERTZ, Macintosh)** layout, choose **Change system keyboard layout** in the installer, then add it under **Keyboard → Input Sources** in GNOME Settings. The layout is also available in GNOME Settings after installation.

After Fedora is installed, Macdora Setup updates the system and configures audio, the FaceTime HD camera, suspend, Wi-Fi recovery and RPM Fusion multimedia. The setup runs after signing in on the installed MacBook and requires internet access. It downloads the camera firmware directly from Apple and verifies it before installation.

## Build locally

Install the tools on Fedora and run the same builder used by GitHub Actions.

```bash
sudo dnf install git kiwi-cli kiwi-systemdeps distribution-gpg-keys isomd5sum
sudo ./build.sh
```

The output goes to `output/Macdora-45-x86_64.iso` with a SHA-256 checksum. KIWI keeps the build tree and logs under `.build/`. Check available disk space before building. Each attempt creates a new build tree.

Run `./build.sh --prepare-only` to fetch the pinned Fedora description and check that all Macdora patches apply without building an ISO.

## Update Fedora's build description

`upstream-revision.txt` pins a commit from the [Fedora KIWI descriptions repository](https://forge.fedoraproject.org/releng/kiwi-descriptions). The builder applies the patches in `patches/` and copies in the Macdora profile and overlay. Package versions still follow Fedora's repositories.

To test and adopt the latest Fedora `f45` commit, run:

```bash
sudo ./build.sh --update-f45
git diff -- upstream-revision.txt
```

If the pin is already current, the script skips the build. When there is a new commit, it applies the patches, builds a test ISO and verifies the media checksum and SHA-256 before updating `upstream-revision.txt`. A failure leaves the existing pin in place. The ISO, checksum and exact Fedora revision are saved in `output/testing-f45/`.

To try the latest `f45` without changing the pin, use one of these commands:

| Command | Result |
|---|---|
| `./build.sh --latest-f45 --prepare-only` | Check and apply the patches without building an ISO. |
| `sudo ./build.sh --latest-f45` | Build and check an ISO in `output/testing-f45/`. |

The repository contains no bundled Apple firmware. Fedora's build description and the patches to it use the GPLv3-or-later license.
