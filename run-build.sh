#!/bin/bash
# Wrapper: normalizes line endings, runs build.sh, logs to build.log with the exit code.
#   run-build.sh [bigtreetech-cb1|rpi4b]
HERE="$(cd "$(dirname "$0")" && pwd)"
sed -i 's/\r$//' "$HERE/build.sh" "$HERE/userpatches/customize-image.sh" "$HERE/userpatches/extensions/preempt-rt.sh" "$HERE/stage-ui.sh"
# On a cold WSL start, binfmt-support.service runs in parallel and can drop handlers
# registered meanwhile, so let boot finish first
systemctl is-system-running --wait > /dev/null 2>&1 || true
# WSL2 does not run systemd-binfmt, so register the qemu arm handlers by hand
for f in /usr/lib/binfmt.d/qemu-aarch64.conf /usr/lib/binfmt.d/qemu-arm.conf; do
	name=$(cut -d: -f2 "$f")
	[[ -f "$f" && ! -e "/proc/sys/fs/binfmt_misc/$name" ]] && cat "$f" > /proc/sys/fs/binfmt_misc/register
done
if ! arch-test arm64 > /dev/null 2>&1; then
	echo "arm64 emulation (qemu binfmt) is not working" | tee "$HERE/build.log"
	exit 1
fi
bash "$HERE/build.sh" "$@" > "$HERE/build.log" 2>&1
rc=$?
echo "EXIT=$rc" >> "$HERE/build.log"
exit $rc
