# LinuxCNC_UI images

Ready-to-flash SD card images with a real-time Linux kernel, LinuxCNC and
[LinuxCNC_UI](https://github.com/q4yz/LinuxCNC_UI) preinstalled. Flash, power on, open
the UI in a browser. No internet connection is needed on the board.

**Download:** [Releases](https://github.com/q4yz/LinuxCNC_UI-images/releases)

| Image | Boards |
|---|---|
| `…Bigtreetech-cb1…img.xz` | BigTreeTech CB1 (Allwinner H616), e.g. on a Manta M8P |
| `…Rpi4b…img.xz` | every 64-bit Raspberry Pi: 3, 4, 400, 5, CM4, CM5 |

## What's in the image

* Armbian (Debian 13 "trixie"), kernel 6.18 built with `PREEMPT_RT`
* LinuxCNC 2.9.4 (uspace) and LinuxCNC_UI, its frontend already built
* The Remora HAL components from [Remora-m8p](https://github.com/q4yz/Remora-m8p):
  `remora-spi`, `remora-eth-3.0`, `remora_lpc`, `PIDcontroller`, `nvmpg`,
  `PRUencoder`, plus `remora-upload`, `remora-compensation`, `rpi-monitor`
* Headless: boots to the console, no desktop running (the desktop packages are
  installed but don't start, to keep RAM free on 1 GB boards)

### Real-time setup

* CPU core 3 is reserved for LinuxCNC's real-time threads:
  `isolcpus=3 nohz_full=3 rcu_nocbs=3 irqaffinity=0-2`
* `rt_group_sched=0`, and the kernel is built without `RT_GROUP_SCHED`; otherwise
  `SCHED_FIFO` is refused
* `LINUXCNC_FORCE_REALTIME=1` for the UI's service and in `/etc/environment`: Debian's
  LinuxCNC 2.9.4 only checks `/sys/kernel/realtime`, which mainline PREEMPT_RT kernels
  don't create
* `memlock unlimited`, `rtprio 99` for all users
* The kernel, device tree, U-Boot and BSP packages are on `apt-mark hold`, so
  `unattended-upgrades` can't swap the RT kernel for a stock one

### Board specifics

| | CB1 | Raspberry Pi |
|---|---|---|
| SPI for `remora-spi` | `/dev/spidev1.0` (overlay `spidev1_0`) | SPI0 (`dtparam=spi=on`) |
| Boot settings | `/boot/armbianEnv.txt` | `/boot/firmware/cmdline.txt`, `config.txt` |
| Serial console | off: `ttyS0` is the M8P's debug UART. U-Boot boots without waiting for a key (`bootdelay=-2`), no kernel console or login on `ttyS0` | on (`serial0`) |

## Flashing

Write the `.img.xz` to an SD card (8 GB or more) with
[balenaEtcher](https://etcher.balena.io/),
[Raspberry Pi Imager](https://www.raspberrypi.com/software/) ("Use custom") or
[Rufus](https://rufus.ie/) (DD mode). All three unpack `.xz` themselves.

Check the download against the `.sha` file next to it, e.g. on Linux:

```bash
sha256sum -c Armbian-*.img.xz.sha
```

## First boot

1. Connect Ethernet and power on. The first boot takes a few minutes: the file system
   grows to fill the card and the UI creates this device's own HTTPS certificate.
2. Open **http://remora.local** (or the board's IP address) in a browser.
3. SSH:

   ```bash
   ssh remora@remora.local
   ```

| User | Password |
|---|---|
| `remora` (sudo) | `remora` |
| `root` | `remora` |

**Change both passwords** after the first login (`passwd`, `sudo passwd root`). Every
image has the same default password.

### Checking real time

With LinuxCNC running (started from the UI):

```bash
ps -o cls,rtprio,comm -L -p $(pgrep -x rtapi_app)
```

The real-time threads show `FF 98` / `FF 97`. Latency without LinuxCNC:

```bash
sudo cyclictest -m -Sp90 -i200 -h400 -q -D 60
```

## Building a new version on GitHub

*Actions → Build images → Run workflow*: give the images a version (e.g. `v1.1.0`). It
builds both boards with the newest LinuxCNC_UI release, or with the release tag you enter,
and puts them in a **draft** release. Boot them on a board, then publish the draft.

## Building the images yourself

On Ubuntu 24.04 (native, or WSL2 on Windows), as root:

```bash
git clone https://github.com/q4yz/LinuxCNC_UI-images
cd LinuxCNC_UI-images
bash build-all.sh                    # both boards
bash run-build.sh bigtreetech-cb1    # or one board: bigtreetech-cb1 | rpi4b
```

* The first build takes about 1–2 hours per board (kernel compile), later ones about
  20 minutes. It needs about 40 GB of disk.
* The images land in `output/`, the log in `build.log`.
* LinuxCNC_UI comes from `main` on GitHub. `UI_REPO=<path or URL>` and
  `UI_BRANCH=<branch or release tag>` pick another checkout or version; only committed changes are used.
* The build clones the [Armbian build framework](https://github.com/armbian/build) to
  `/root/armbian-build` on first use.
* On WSL2, keep the Ubuntu disk on a drive with enough space
  (`wsl --manage Ubuntu --move D:\WSL\Ubuntu`).

| File | Does |
|---|---|
| `build-all.sh` | builds every board, keeps `build-<board>.log` |
| `run-build.sh` | sets up arm64 emulation (qemu binfmt), then `build.sh` with a log |
| `build.sh` | runs the Armbian build with the settings above |
| `stage-ui.sh` | clones LinuxCNC_UI and builds its frontend on the build host |
| `userpatches/customize-image.sh` | runs inside the image: LinuxCNC, user, LinuxCNC_UI's `install.sh`, OS settings |
| `userpatches/extensions/preempt-rt.sh` | kernel config (PREEMPT_RT), U-Boot `bootdelay`, Raspberry Pi boot files |
