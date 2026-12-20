#!/bin/bash

set -x
set -e

export LC_ALL=C


source /common.sh
install_cleanup_trap
PIO_VENV=/opt/pioreactor/venv
RUN_TMPFS_SIZE="50%"
BOOT_CONFIG="/boot/firmware/config.txt"
KERNEL_CMDLINE="/boot/firmware/cmdline.txt"

[ -f "$BOOT_CONFIG" ] || die "Could not find $BOOT_CONFIG"
[ -f "$KERNEL_CMDLINE" ] || die "Could not find $KERNEL_CMDLINE"

enable_auto_initramfs_boot() {
    if grep -qE '^[[:space:]]*auto_initramfs=' "$BOOT_CONFIG"; then
        sudo sed -i -E 's/^[[:space:]]*auto_initramfs=.*/auto_initramfs=1/' "$BOOT_CONFIG"
    else
        echo "auto_initramfs=1" | sudo tee -a "$BOOT_CONFIG"
    fi
}

set_initramfs_runsize_on_kernel_cmdline() {
    local cmdline_without_runsize
    cmdline_without_runsize="$(sed -E 's/(^| )initramfs\.runsize=[^ ]+//g; s/[[:space:]]+/ /g; s/^ //; s/ $//' "$KERNEL_CMDLINE")"

    if [ -n "$cmdline_without_runsize" ]; then
        echo "${cmdline_without_runsize} initramfs.runsize=${RUN_TMPFS_SIZE}" | sudo tee "$KERNEL_CMDLINE" > /dev/null
    else
        echo "initramfs.runsize=${RUN_TMPFS_SIZE}" | sudo tee "$KERNEL_CMDLINE" > /dev/null
    fi
}

install_initramfs_tools_if_missing() {
    if ! command -v update-initramfs >/dev/null 2>&1; then
        sudo apt-get install -y initramfs-tools
    fi
}

if [ "$WORKER" == "1" ]; then

    ######################################################################
    # Optimize power consumption of Rpi - mostly turn off peripherals
    ######################################################################

    # disable audio, camera autodetects
    echo "dtparam=audio=off"    | sudo tee -a /boot/firmware/config.txt
    echo "camera_auto_detect=0" | sudo tee -a /boot/firmware/config.txt

    # remove activelow LED
    # TODO this doesn't work for RPi Zero, https://mlagerberg.gitbooks.io/raspberry-pi/content/5.2-leds.html
    echo "dtparam=act_led_trigger=none" | sudo tee -a /boot/firmware/config.txt
    echo "dtparam=act_led_activelow=off" | sudo tee -a /boot/firmware/config.txt

    #####################################################################
    #####################################################################

    # add hardware pwm
    echo "dtoverlay=pwm-2chan,pin=12,func=4,pin2=13,func2=4" | sudo tee -a /boot/firmware/config.txt

    # add camera
    echo "dtoverlay=ov5647" | sudo tee -a /boot/firmware/config.txt


    if [ "$HEADLESS" == "1" ]; then

        # assign minimal memory to GPU
        echo "gpu_mem=32"            | sudo tee /boot/firmware/config.txt -a
        echo "display_auto_detect=0" | sudo tee -a /boot/firmware/config.txt
        # disable HDMI:

        #  https://www.cnx-software.com/2021/12/09/raspberry-pi-zero-2-w-power-consumption/
        sed -i '/dtoverlay=vc4-kms-v3d/d' /boot/firmware/config.txt
        echo "dtoverlay=vc4-kms-v3d,nohdmi" | sudo tee -a /boot/firmware/config.txt
        echo "max_framebuffers=1" | sudo tee -a /boot/firmware/config.txt
        echo "disable_fw_kms_setup=1" | sudo tee -a /boot/firmware/config.txt
        echo "disable_overscan=1" | sudo tee -a /boot/firmware/config.txt
        echo "enable_tvout=0" | sudo tee -a /boot/firmware/config.txt
        echo "hdmi_blanking=2" | sudo tee -a /boot/firmware/config.txt
        echo "hdmi_ignore_edid=0xa5000080" | sudo tee -a /boot/firmware/config.txt
        echo "hdmi_ignore_cec_init=1" | sudo tee -a /boot/firmware/config.txt
        echo "hdmi_ignore_cec=1" | sudo tee -a /boot/firmware/config.txt

        # disable POE, LDC probing
        echo "disable_poe_fan=1" | sudo tee -a /boot/firmware/config.txt
        echo "ignore_lcd=1" | sudo tee -a /boot/firmware/config.txt
        echo "disable_touchscreen=1" | sudo tee -a /boot/firmware/config.txt
        echo "disable_fw_kms_setup=1" | sudo tee -a /boot/firmware/config.txt

        # skip display
        echo "display_auto_detect=0" | sudo tee -a /boot/firmware/config.txt



        # disable bluetooth
        echo "dtoverlay=disable-bt" | sudo tee -a /boot/firmware/config.txt
        sudo systemctl disable bluetooth.service
        sudo apt remove --purge bluez -y
        sudo systemctl disable keyboard-setup.service
    fi

fi


### faster boot

# from http://himeshp.blogspot.com/2018/08/fast-boot-with-raspberry-pi.html
echo "disable_splash=1" | sudo tee -a /boot/firmware/config.txt
echo "initial_turbo=30" | sudo tee -a /boot/firmware/config.txt
echo "force_turbo=1" | sudo tee -a /boot/firmware/config.txt

# Make /run tmpfs sizing deterministic via initramfs, not runtime remounting.
enable_auto_initramfs_boot
set_initramfs_runsize_on_kernel_cmdline
install_initramfs_tools_if_missing
# 99-finish.sh rebuilds all initramfs images after package cleanup.


# disable services that slow down boot
# sudo systemctl disable raspi-config.service
# sudo systemctl disable triggerhappy.service
sudo systemctl disable apt-daily.service
sudo systemctl disable apt-daily-upgrade.service
sudo systemctl disable alsa-restore.service
sudo systemctl disable alsa-state.service
sudo systemctl disable userconfig.service
# sudo systemctl disable rpi-display-backlight.service
sudo systemctl disable rpi-eeprom-update.service
sudo systemctl disable ModemManager.service
sudo systemctl disable getty@tty1.service
sudo systemctl disable serial-getty@ttyAMA0.service

sudo systemctl mask apt-daily-upgrade
sudo systemctl mask apt-daily
sudo systemctl disable apt-daily-upgrade.timer
sudo systemctl disable apt-daily.timer
sudo systemctl disable man-db.timer
sudo systemctl mask man-db.timer


# turn off ipv6
file="/etc/sysctl.d/90-disable-ipv6.conf"

lines="net.ipv6.conf.all.disable_ipv6 = 1
net.ipv6.conf.default.disable_ipv6 = 1
net.ipv6.conf.lo.disable_ipv6 = 1"

echo "$lines" | sudo tee "$file" > /dev/null

# resolve .local names through avahi without first asking unicast DNS for a `local.` SOA. mdns4_minimal sends that
# query on every lookup (~20 ms per lookup on a typical LAN); mdns4 skips it when /etc/mdns.allow exists.
# Tradeoff: IPv4 reverse lookups (IP -> name) of non-mDNS hosts now stall ~5 s, e.g. `ping -4` without -n.
sudo sed -i 's/^hosts:.*/hosts:          files mdns4 [NOTFOUND=return] dns/' /etc/nsswitch.conf
printf ".local.\n.local\n" | sudo tee /etc/mdns.allow > /dev/null

# remove man page refreshes
sudo rm /var/lib/man-db/auto-update


# reduce the size that journalctl uses. TODO: test this
sudo "$PIO_VENV/bin/crudini" --set /etc/systemd/journald.conf Journal SystemMaxUse 20M
