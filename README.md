# Macdora

Macdora builds a Fedora Workstation 45 Live ISO for the 2017 12-inch MacBook (MacBook10,1). The image uses Anaconda WebUI, offers a media check with load-to-RAM in GRUB and defaults to Czech Macintosh QWERTZ.

After Fedora is installed, Macdora Setup updates the system and configures audio, the FaceTime HD camera, suspend, Wi-Fi recovery and RPM Fusion multimedia. The setup runs after signing in on the installed MacBook and requires internet access. It downloads the camera firmware directly from Apple and verifies it before installation.

## Build locally

Install the tools on Fedora and run the same builder used by GitHub Actions.

```bash
sudo dnf install git kiwi-cli kiwi-systemdeps distribution-gpg-keys isomd5sum
sudo ./build.sh
```

The output goes to `output/Macdora-45-x86_64.iso` with a SHA-256 checksum. KIWI keeps the build tree and logs under `.build/`. Check available disk space before building. Each attempt creates a new build tree.

Run `./build.sh --prepare-only` to fetch the pinned Fedora description and check that all Macdora patches apply without building an ISO.

## Build on GitHub Actions

Run **Build Macdora ISO** from the Actions tab. The job builds in a Fedora container on a Linux VM and uploads the ISO and SHA-256 file as an artifact.

## Update Fedora's build description

`upstream-revision.txt` pins a commit from the [Fedora KIWI descriptions repository](https://forge.fedoraproject.org/releng/kiwi-descriptions). The builder applies the patches in `patches/` and copies in the Macdora profile and overlay. When changing the pinned commit, run `./build.sh --prepare-only` and review any patch conflicts before building. A pinned description does not freeze package versions in Fedora's repositories.

The repository contains no bundled Apple firmware. Fedora's build description and the patches to it use the GPLv3-or-later license.
