#!/bin/bash

# arguments: $RELEASE $LINUXFAMILY $BOARD $BUILD_DESKTOP
# Runs inside the image chroot: installs LinuxCNC (uspace, uses the PREEMPT_RT kernel)
# and LinuxCNC_UI, so the CB1 needs no internet on first boot.

RELEASE=$1
LINUXFAMILY=$2
BOARD=$3
BUILD_DESKTOP=$4

UI_USER=remora
UI_HOME=/home/$UI_USER
UI_DIR=$UI_HOME/LinuxCNC_UI

set -e
export DEBIAN_FRONTEND=noninteractive

apt-get update
# Debian trixie ships LinuxCNC 2.9.x in main, including arm64 builds
apt-get install -y --no-install-recommends linuxcnc-uspace linuxcnc-uspace-dev rt-tests mesaflash || \
	apt-get install -y --no-install-recommends linuxcnc-uspace rt-tests

# Headless access: reachable as remora.local via mDNS, SSH on by default
apt-get install -y --no-install-recommends avahi-daemon openssh-server
systemctl enable ssh avahi-daemon
echo remora > /etc/hostname
sed -i "s/\b${BOARD}\b/remora/g" /etc/hosts
grep -q '\bremora\b' /etc/hosts || echo "127.0.1.1 remora" >> /etc/hosts

# Let users run realtime threads and lock memory without root
cat > /etc/security/limits.d/99-linuxcnc.conf <<- 'EOF'
	*	-	memlock	unlimited
	*	-	rtprio	99
EOF

# Boot settings (/boot/armbianEnv.txt):
# - console=display: kernel console on tty1 only, off ttyS0, which is the M8P's debug UART
#   (needs the patched boot script from build.sh)
# - spidev1_0: SPI1 on the 40-pin header as /dev/spidev1.0 for remora-spi; uart0 is on in
#   the CB1's base device tree anyway (the H616 has no uart0 overlay, so it's a no-op)
# - core 3 reserved for LinuxCNC's realtime threads; rt_group_sched=0 so SCHED_FIFO isn't
#   refused (the kernel is also built without RT_GROUP_SCHED)
if [[ -f /boot/armbianEnv.txt ]]; then
	sed -i '/^console=/d; /^overlays=/d; /^extraargs=/d' /boot/armbianEnv.txt
	cat >> /boot/armbianEnv.txt <<- 'EOF'
		console=display
		overlays=spidev1_0 uart0
		extraargs=isolcpus=3 nohz_full=3 rcu_nocbs=3 irqaffinity=0-2 rt_group_sched=0
	EOF
fi

# CB1: no login prompt on ttyS0, the M8P's debug output would be read as a login
# (the Raspberry Pi keeps its serial console)
[[ "$BOARD" == bigtreetech-cb1 ]] && systemctl mask serial-getty@ttyS0.service

# Debian's rtapi_app 2.9.4 only goes realtime if /sys/kernel/realtime is 1, which
# mainline PREEMPT_RT kernels (6.12+) don't create. Force it for the UI's service
# (which starts LinuxCNC) and for LinuxCNC started by hand, e.g. over SSH.
mkdir -p /etc/systemd/system/linuxcnc-ui-system.service.d
cat > /etc/systemd/system/linuxcnc-ui-system.service.d/realtime.conf <<- 'EOF'
	[Service]
	Environment=LINUXCNC_FORCE_REALTIME=1
EOF
grep -q '^LINUXCNC_FORCE_REALTIME=' /etc/environment || echo "LINUXCNC_FORCE_REALTIME=1" >> /etc/environment

# Keep unattended-upgrades from swapping the self-built RT kernel, the U-Boot without
# bootdelay or the boot script for stock Armbian packages (CB1: linux-image/dtb-current-
# sunxi64, linux-u-boot-…, armbian-bsp-cli-…; the Pi has no U-Boot package)
# (installed ones only: dpkg also knows names like linux-image-armbian that apt can't hold)
apt-mark hold $(dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' 'linux-image-*' 'linux-dtb-*' \
	'linux-u-boot-*' 'armbian-bsp-cli-*' 2> /dev/null | awk '$1 == "ii" { print $2 }')

# --- User account -------------------------------------------------------------
# Created here instead of by Armbian's first-login wizard: LinuxCNC_UI lives in the
# user's home and must be installed at build time. Mirrors what armbian-firstlogin does.
useradd --create-home --shell /bin/bash --comment Remora --user-group "$UI_USER"
for g in sudo netdev audio video disk tty users games dialout plugdev input bluetooth systemd-journal ssh render; do
	usermod -aG "$g" "$UI_USER" 2> /dev/null || true
done
printf '%s\n' "$UI_USER:remora" "root:remora" | chpasswd
touch "$UI_HOME/.Xauthority" && chown "$UI_USER:$UI_USER" "$UI_HOME/.Xauthority"

# Skip the first-login wizard and its console autologin
rm -f /root/.not_logged_in_yet
rm -f /etc/systemd/system/getty@.service.d/override.conf \
	/etc/systemd/system/getty@tty1.service.d/override.conf \
	/etc/systemd/system/serial-getty@.service.d/override.conf \
	/etc/systemd/system/serial-getty@ttyGS0.service.d/override.conf
ln -sf /usr/share/zoneinfo/Europe/Berlin /etc/localtime
echo Europe/Berlin > /etc/timezone
systemctl enable NetworkManager-wait-online 2> /dev/null || true

# Headless: LightDM, Xorg and the greeter take ~130 MB of the CB1's 1 GB, and under that
# memory pressure the RT thread hit a page allocation failure. The desktop packages stay
# installed but don't start; zram stays on.
systemctl set-default multi-user.target
systemctl disable lightdm 2> /dev/null || true
rm -f /etc/systemd/system/display-manager.service

# --- LinuxCNC_UI --------------------------------------------------------------
# The repo arrives with frontend/dist prebuilt on the build host (stage-ui.sh).
# nodejs/npm stay installed for the project's own on-device update scripts.
apt-get install -y nodejs npm
cp -a /tmp/overlay/LinuxCNC_UI "$UI_DIR"
chown -R "$UI_USER:$UI_USER" "$UI_DIR"

# Run the project's own install.sh unchanged, with two build-only shims:
# - npm is a no-op, since frontend/dist is already built (install.sh calls it via
#   `sudo -u`, whose secure_path finds /usr/local/bin before /usr/bin)
# - service (re)starts are no-ops, since nothing runs in a chroot
cat > /usr/local/bin/npm <<- 'EOF'
	#!/bin/sh
	echo "[image build] skipping 'npm $*' (frontend prebuilt on the build host)"
EOF
chmod +x /usr/local/bin/npm
mkdir -p /tmp/build-shims
cat > /tmp/build-shims/systemctl <<- 'EOF'
	#!/bin/sh
	case "$1" in start|stop|restart|reload|try-restart|reload-or-restart) exit 0 ;; esac
	exec /usr/bin/systemctl "$@"
EOF
chmod +x /tmp/build-shims/systemctl
# install.sh's `mkcert -install` runs as the user and would sudo to trust the CA, but
# setuid sudo can't work under qemu emulation. Create and trust the CA as root first,
# so the user's run finds it already trusted. (Replaced per device on first boot.)
apt-get install -y mkcert libnss3-tools
mkdir -p "$UI_HOME/.local/share"
CAROOT="$UI_HOME/.local/share/mkcert" mkcert -install
chown -R "$UI_USER:$UI_USER" "$UI_HOME/.local"
(cd "$UI_DIR" && PATH=/tmp/build-shims:$PATH SUDO_USER=$UI_USER bash ./install.sh)
rm -rf /tmp/build-shims /usr/local/bin/npm
[[ -f "$UI_DIR/frontend/dist/index.html" ]] || { echo "frontend/dist missing after install.sh" >&2; exit 1; }
# install.sh chmods start_network.sh (tracked as 644); ignore mode bits so `git pull` stays clean
sudo -u "$UI_USER" git -C "$UI_DIR" config core.fileMode false
if [[ -n "$(sudo -u "$UI_USER" git -C "$UI_DIR" status --porcelain)" ]]; then
	echo "LinuxCNC_UI checkout is dirty after install:" >&2
	sudo -u "$UI_USER" git -C "$UI_DIR" status --short >&2
	exit 1
fi

# Every flashed card gets its own HTTPS CA on first boot (offline) instead of
# sharing the CA private key created during this build.
cat > /usr/local/sbin/linuxcnc-ui-newca <<- EOF
	#!/bin/bash
	set -e
	CAROOT=$UI_HOME/.local/share/mkcert
	export CAROOT
	rm -rf "\$CAROOT" /usr/local/share/ca-certificates/mkcert_development_CA_*.crt
	mkcert -install
	cd $UI_DIR/frontend/.cert
	mkcert -cert-file localhost.pem -key-file localhost-key.pem localhost 127.0.0.1 \$(hostname -I)
	install -m 644 "\$CAROOT/rootCA.pem" $UI_DIR/frontend/dist/cnc-root.crt
	chown -R $UI_USER:$UI_USER $UI_HOME/.local $UI_DIR/frontend/.cert $UI_DIR/frontend/dist/cnc-root.crt
	mkdir -p /var/lib/linuxcnc-ui && touch /var/lib/linuxcnc-ui/ca-done
EOF
chmod 755 /usr/local/sbin/linuxcnc-ui-newca
cat > /etc/systemd/system/linuxcnc-ui-newca.service <<- 'EOF'
	[Unit]
	Description=LinuxCNC UI - create this device's own HTTPS certificate authority (first boot)
	ConditionPathExists=!/var/lib/linuxcnc-ui/ca-done
	Before=nginx.service linuxcnc-ui-cert.service

	[Service]
	Type=oneshot
	ExecStart=/usr/local/sbin/linuxcnc-ui-newca

	[Install]
	WantedBy=multi-user.target
EOF
systemctl enable linuxcnc-ui-newca

apt-get clean
