#!/bin/bash

set -e

export LC_ALL=C

# Get all IPv4 addresses
for _ in {1..30}; do
    IP=$(hostname -I)
    if [ -n "$IP" ]; then
        break
    fi
    sleep 1
done

# Get the active Wi-Fi SSID, when connected over Wi-Fi.
WIFI_SSID=$(nmcli -t --escape no -f active,ssid dev wifi list --rescan no 2>/dev/null | awk -F: '$1 == "yes" {print substr($0, 5); exit}')

LOCAL_ACCESS_POINT_PATH=/boot/firmware/local_access_point
LOCAL_ACCESS_POINT_STATUS=not_found
LOCAL_ACCESS_POINT_NOTE="No /boot/firmware/local_access_point file found."

if [ -e "$LOCAL_ACCESS_POINT_PATH" ]; then
    LOCAL_ACCESS_POINT_STATUS=found
    LOCAL_ACCESS_POINT_NOTE="Found /boot/firmware/local_access_point."
elif [ -e "$LOCAL_ACCESS_POINT_PATH (2)" ]; then
    LOCAL_ACCESS_POINT_STATUS=wrong_filename
    LOCAL_ACCESS_POINT_NOTE="Found local_access_point (2). Rename it to exactly local_access_point."
elif [ -e "$LOCAL_ACCESS_POINT_PATH.txt" ]; then
    LOCAL_ACCESS_POINT_STATUS=wrong_filename
    LOCAL_ACCESS_POINT_NOTE="Found local_access_point.txt. Rename it to exactly local_access_point."
fi

report=$(mktemp)
trap 'rm -f "$report"' EXIT
boot_report=/boot/firmware/network_info.txt
{
    printf 'HOSTNAME=%s\nIP=%s\nWIFI_SSID=%s\n' "$(hostname)" "$IP" "$WIFI_SSID"
    printf 'LOCAL_ACCESS_POINT_STATUS=%s\nLOCAL_ACCESS_POINT_NOTE=%s\n' "$LOCAL_ACCESS_POINT_STATUS" "$LOCAL_ACCESS_POINT_NOTE"
    for iface in /sys/class/net/*; do
        printf '%s_MAC=%s\n' "${iface##*/}" "$(<"$iface/address")"
    done

    printf '\n'
    nmcli device status 2>&1 || true
    printf '\nRecent NetworkManager logs:\n'
    journalctl -u NetworkManager -b --no-pager -n 80
} > "$report"

# Publish the complete report on the boot partition only when its contents change.
if ! cmp -s "$report" "$boot_report"; then
    sudo rsync --ignore-times --chmod=F644 "$report" "$boot_report"
fi
