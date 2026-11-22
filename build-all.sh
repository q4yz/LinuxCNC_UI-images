#!/bin/bash
# Builds every supported board one after the other; each board's log is kept as build-<board>.log.
#   bash /mnt/d/Linuxcnc_RT_ubuntu/build-all.sh [board...]   (default: rpi4b bigtreetech-cb1)
HERE="$(cd "$(dirname "$0")" && pwd)"
boards=("$@")
[[ ${#boards[@]} -gt 0 ]] || boards=(rpi4b bigtreetech-cb1)
rm -rf /root/armbian-build/.tmp
status=0
for board in "${boards[@]}"; do
	bash "$HERE/run-build.sh" "$board"
	rc=$?
	cp "$HERE/build.log" "$HERE/build-$board.log"
	echo "$board: exit $rc"
	[[ $rc -eq 0 ]] || status=1
done
exit $status
