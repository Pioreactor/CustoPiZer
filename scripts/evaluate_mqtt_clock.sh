#!/bin/bash
# pio-4lky. Fake only the broker's wall clock. Never change the host or RTC.
set -euo pipefail

mode=${1:---isolated}
case "$mode" in
    --isolated) mqtt=(-h 127.0.0.1 -p 11999) ;;
    --nightly-leader)
        [[ $(hostname) == nightly-leader && -f /opt/nightly-jig/installed && $EUID == 0 ]]
        systemctl is-active --quiet mosquitto
        mqtt=(-h 127.0.0.1 -u pioreactor -P raspberry)
        ;;
    *) exit 2 ;;
esac

work=$(mktemp -d)
chmod 755 "$work"
cd "$work"
restore_broker() {
    rm -f "$override"
    unset override
    systemctl daemon-reload
    systemctl restart mosquitto
}
cleanup() {
    if [[ -n ${subscriber:-} ]]; then kill "$subscriber" 2>/dev/null || true; fi
    if [[ -n ${broker:-} ]]; then
        kill "$broker" 2>/dev/null || true
        wait "$broker" || true
    fi
    if [[ -n ${override:-} ]]; then
        restore_broker
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# Use an unpacked package on the rig so the test leaves its package set intact.
library=(/usr/lib/*/faketime/libfaketime.so.1)
if [[ ! -f ${library[0]} ]]; then
    apt-get download libfaketime
    dpkg-deb -x libfaketime*.deb .
    library=("$work"/usr/lib/*/faketime/libfaketime.so.1)
fi
test -r "${library[0]}"
echo -311d >clock
fake=("LD_PRELOAD=${library[0]}" "FAKETIME_TIMESTAMP_FILE=$work/clock" FAKETIME_NO_CACHE=1 FAKETIME_DONT_FAKE_MONOTONIC=1)

check_jobs() {
    local job topic
    for job in monitor mqtt_to_db_streaming; do
        topic="pioreactor/nightly-leader/\$experiment/$job/\$state"
        systemctl is-active --quiet "pioreactor_startup_run@$job"
        # A non-retained lost message triggers the job's own state repair.
        # Ignore cached ready until we see a fresh response from the job.
        mosquitto_sub "${mqtt[@]}" -t "$topic" -R -C 2 -W 10 -F '%p' >reply &
        local reader=$!
        sleep 1
        mosquitto_pub "${mqtt[@]}" -t "$topic" -m lost -q 1
        wait "$reader"
        [[ $(cat reply) == $'lost\nready' ]]
        mosquitto_sub "${mqtt[@]}" -t "$topic" -C 1 -W 5 -F '%r %p' | grep -x '1 ready'
    done
}

if [[ $mode == --isolated ]]; then
    env "${fake[@]}" "${BROKER:-mosquitto}" -p 11999 -v >broker.log 2>&1 &
    broker=$!
    sleep 1
    kill -0 "$broker" || { cat broker.log; exit 1; }
else
    dir=/run/systemd/system/mosquitto.service.d
    mkdir -p "$dir"
    override=$(mktemp "$dir/clock-test-XXXXXX.conf")
    printf '[Service]\nEnvironment=%s\n' "${fake[*]}" >"$override"
    systemctl daemon-reload
    systemctl restart mosquitto
    grep -Fq "${library[0]}" "/proc/$(systemctl show -p MainPID --value mosquitto)/maps"
    sleep 10
    check_jobs
    log_start=$(stat -c %s /var/log/pioreactor.log)
fi

# A subscriber may reconnect and still receive the second publish. Count
# CONNACKs so that a dropped connection cannot pass unnoticed.
topic="nightly/clock-test/$$"
stdbuf -oL mosquitto_sub "${mqtt[@]}" -d -k 125 -t "$topic" -C 2 -W 25 >client.log 2>&1 &
subscriber=$!
sleep 1
mosquitto_pub "${mqtt[@]}" -t "$topic" -m before -q 1
sleep 1
grep -qx before client.log
offset=$(( $(date +%s) - $(env "${fake[@]}" date +%s) ))
(( offset >= 311*86400-1 && offset <= 311*86400+1 ))
echo +0 >next
mv next clock
sleep 6
offset=$(( $(date +%s) - $(env "${fake[@]}" date +%s) ))
(( offset >= -1 && offset <= 1 ))
mosquitto_pub "${mqtt[@]}" -t "$topic" -m after -q 1
wait "$subscriber" || { cat client.log; exit 1; }
unset subscriber
grep -qx after client.log
if [[ $(grep -c 'received CONNACK' client.log) != 1 ]]; then
    cat client.log
    echo 'MQTT session interrupted by clock correction' >&2
    exit 1
fi
if [[ $mode == --nightly-leader ]]; then
    check_jobs
    tail -c "+$((log_start+1))" /var/log/pioreactor.log >events
    if grep -Ei '(monitor|mqtt_to_db_streaming).*(Disconnected from MQTT|Message publish failed|Lost contact with MQTT)' events; then
        exit 1
    fi
    restore_broker
    sleep 10
    check_jobs
fi
echo "PASS ($mode): MQTT session survived a 311-day forward clock correction"
