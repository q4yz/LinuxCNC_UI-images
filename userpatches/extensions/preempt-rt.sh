# Fully preemptible (PREEMPT_RT) kernel for LinuxCNC.
# PREEMPT_RT is in mainline since 6.12, so no external RT patch is needed.

function custom_kernel_config__preempt_rt() {
	kernel_config_force_n PREEMPT_NONE PREEMPT_VOLUNTARY PREEMPT PREEMPT_LAZY PREEMPT_DYNAMIC
	opts_y+=("EXPERT" "PREEMPT_RT")

	# 1 kHz tick, keep CPUs at max clock to reduce latency jitter
	kernel_config_force_n HZ_100 HZ_250 HZ_300
	opts_y+=("HZ_1000")
	opts_y+=("CPU_FREQ_DEFAULT_GOV_PERFORMANCE")

	# Allow isolating a core for the servo thread (isolcpus/nohz_full)
	opts_y+=("NO_HZ_FULL" "RCU_NOCB_CPU")

	# With RT group scheduling and the cgroup cpu controller on, SCHED_FIFO is refused
	# ("Operation not permitted", even for root), so LinuxCNC's threads can't go realtime
	kernel_config_force_n RT_GROUP_SCHED
}

# U-Boot: autoboot without a delay and without checking for a key press. The Manta M8P's
# debug UART is wired to the CB1's UART0 (the U-Boot console), and its output would
# otherwise count as a key press and stop autoboot.
function post_config_uboot_target__cb1_no_bootdelay() {
	run_host_command_logged scripts/config --set-val CONFIG_BOOTDELAY -2
}

# Raspberry Pi (no U-Boot, no armbianEnv.txt): the family writes config.txt and cmdline.txt
# in pre_umount_final_image hooks, after customize-image.sh, so the realtime boot parameters
# and SPI go in here — 999_ sorts this after the family's own hooks.
function pre_umount_final_image__999_rpi_realtime() {
	[[ "${BOARDFAMILY}" == "bcm2711" ]] || return 0
	# Same as the CB1's extraargs: core 3 for LinuxCNC's realtime threads (every 64-bit Pi
	# has 4 cores); rt_group_sched=0 so SCHED_FIFO isn't refused
	sed -i '1 s/$/ isolcpus=3 nohz_full=3 rcu_nocbs=3 irqaffinity=0-2 rt_group_sched=0/' "${MOUNT}/boot/firmware/cmdline.txt"
	# SPI0 for remora-spi (/dev/spidev0.0; on a Pi the driver uses the SPI hardware directly)
	sed -i 's/^#dtparam=spi=on$/dtparam=spi=on/' "${MOUNT}/boot/firmware/config.txt"
	grep -qx 'dtparam=spi=on' "${MOUNT}/boot/firmware/config.txt" || exit_with_error "config.txt: enabling SPI failed"
	display_alert "Raspberry Pi realtime cmdline" "$(cat "${MOUNT}/boot/firmware/cmdline.txt")" "info"
}
