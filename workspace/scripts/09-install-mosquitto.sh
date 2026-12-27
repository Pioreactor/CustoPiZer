#!/bin/bash

set -x
set -e

export LC_ALL=C


source /common.sh
install_cleanup_trap


# All images use the same Mosquitto configuration.
if [[ ${NIGHTLY_DEPS:-0} == 1 ]]; then
    bash /files/bash/install-nightly-deps.sh
else
    sudo apt-get install -y mosquitto mosquitto-clients
fi

# create auth file
echo "pioreactor:raspberry" > /etc/mosquitto/pw.txt
# hash password
mosquitto_passwd -U /etc/mosquitto/pw.txt
sudo chown mosquitto:mosquitto /etc/mosquitto/pw.txt
sudo chmod 0700 /etc/mosquitto/pw.txt


grep -qxF 'log_type error'     /etc/mosquitto/mosquitto.conf     || echo "log_type error" | sudo tee /etc/mosquitto/mosquitto.conf -a
grep -qxF 'log_type warning'   /etc/mosquitto/mosquitto.conf     || echo "log_type warning" | sudo tee /etc/mosquitto/mosquitto.conf -a

grep -qxF 'persistence false'  /etc/mosquitto/mosquitto.conf     || echo "persistence false" | sudo tee /etc/mosquitto/mosquitto.conf -a
grep -qxF 'listener 1883'          /etc/mosquitto/mosquitto.conf || echo "listener 1883"         | sudo tee /etc/mosquitto/mosquitto.conf -a
grep -qxF 'protocol mqtt'          /etc/mosquitto/mosquitto.conf || echo "protocol mqtt"         | sudo tee /etc/mosquitto/mosquitto.conf -a
grep -qxF 'listener 9001'          /etc/mosquitto/mosquitto.conf || echo "listener 9001"         | sudo tee /etc/mosquitto/mosquitto.conf -a
grep -qxF 'protocol websockets'    /etc/mosquitto/mosquitto.conf || echo "protocol websockets"   | sudo tee /etc/mosquitto/mosquitto.conf -a
grep -qxF 'allow_anonymous false'  /etc/mosquitto/mosquitto.conf || echo "allow_anonymous false" | sudo tee /etc/mosquitto/mosquitto.conf -a
grep -qxF 'max_inflight_messages 1000'  /etc/mosquitto/mosquitto.conf || echo "max_inflight_messages 1000" | sudo tee /etc/mosquitto/mosquitto.conf -a
grep -qxF 'password_file /etc/mosquitto/pw.txt'  /etc/mosquitto/mosquitto.conf || echo "password_file /etc/mosquitto/pw.txt" | sudo tee /etc/mosquitto/mosquitto.conf -a


if [ "$LEADER" != "1" ]; then
    # The worker target starts the broker when this unit opts in.
    sudo systemctl disable mosquitto.service
fi

# Both images can lead, so both get the same broker and writer start conditions as a release update.
if sudo -u pioreactor /opt/pioreactor/venv/bin/python -c 'import pioreactor.local_bridge'; then
    bash /files/bash/install-local-mqtt-bridge.sh
    if [[ ${NIGHTLY_DEPS:-0} == 1 ]]; then
        # The 2.1 unit sets User=mosquitto. Only the root-owned setup helper
        # needs to replace the broker config and write the bridge fragment.
        bridge_unit=/etc/systemd/system/mosquitto.service.d/30-pioreactor-local-bridge.conf
        sed -i '/prepare-mosquitto\.py$/s|^ExecCondition=/|ExecCondition=!/|' "$bridge_unit"
        grep -q '^ExecCondition=!/.*prepare-mosquitto\.py$' "$bridge_unit"
    fi
fi

# Secure the listener even when the local broker is initially disabled.
bash /files/bash/install-browser-mqtt.sh

if [[ ${NIGHTLY_DEPS:-0} == 1 ]]; then
    mosquitto -c /etc/mosquitto/mosquitto.conf --test-config
fi
