#!/bin/bash
# Builds an Armbian trixie image with a PREEMPT_RT kernel, LinuxCNC and LinuxCNC_UI.
# Run inside WSL2 Ubuntu as root:
#   bash /mnt/d/Linuxcnc_RT_ubuntu/build.sh [bigtreetech-cb1|rpi4b]
# rpi4b is Armbian's image for every 64-bit Raspberry Pi (3, 4, 400, 5).
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
BUILD=/root/armbian-build
BOARD="${1:-bigtreetech-cb1}"
case "$BOARD" in bigtreetech-cb1 | rpi4b) ;; *) echo "unsupported board: $BOARD" >&2; exit 2 ;; esac

[[ -d "$BUILD" ]] || git clone --depth=1 https://github.com/armbian/build "$BUILD"
mkdir -p "$BUILD/userpatches/extensions"
cp "$HERE/userpatches/extensions/preempt-rt.sh" "$BUILD/userpatches/extensions/"
install -m 755 "$HERE/userpatches/customize-image.sh" "$BUILD/userpatches/customize-image.sh"
# Boot script: Armbian's treats console=display like console=both (ttyS0 + tty1). Make
# display mean tty1 only, so the kernel console stays off ttyS0 (the M8P's debug UART).
BOOTSCRIPT=boot-sun50i-next.cmd
CONSOLE_LINE='if test "${console}" = "display" || test "${console}" = "both"; then setenv consoleargs "console=ttyS0,115200 console=tty1"; fi'
grep -qxF "$CONSOLE_LINE" "$BUILD/config/bootscripts/$BOOTSCRIPT" || { echo "$BOOTSCRIPT changed upstream, update build.sh" >&2; exit 1; }
mkdir -p "$BUILD/userpatches/bootscripts"
awk -v line="$CONSOLE_LINE" '$0 == line {
	print "if test \"${console}\" = \"display\"; then setenv consoleargs \"console=tty1\"; fi"
	print "if test \"${console}\" = \"both\"; then setenv consoleargs \"console=ttyS0,115200 console=tty1\"; fi"
	next } { print }' "$BUILD/config/bootscripts/$BOOTSCRIPT" > "$BUILD/userpatches/bootscripts/$BOOTSCRIPT"

# The user is created in customize-image.sh, so Armbian's first-login preset must not run
rm -f "$BUILD/userpatches/firstboot.conf"
# LinuxCNC_UI with its frontend prebuilt on this host; customize-image.sh sees it as /tmp/overlay/LinuxCNC_UI
bash "$HERE/stage-ui.sh" "$BUILD/userpatches/overlay/LinuxCNC_UI"

cd "$BUILD"
# Only this build's image should end up in $HERE/output
rm -f output/images/*.img*
./compile.sh build \
	BOARD="$BOARD" \
	BRANCH=current \
	RELEASE=trixie \
	BUILD_MINIMAL=no \
	BUILD_DESKTOP=yes \
	DESKTOP_ENVIRONMENT=xfce \
	DESKTOP_TIER=minimal \
	KERNEL_CONFIGURE=no \
	KERNEL_GIT=shallow \
	INCLUDE_HOME_DIR=yes \
	ENABLE_EXTENSIONS=preempt-rt \
	EXPERT=yes \
	COMPRESS_OUTPUTIMAGE=sha,img,xz \
	PREFER_DOCKER=no

mkdir -p "$HERE/output"
cp -v output/images/*.img* "$HERE/output/"
