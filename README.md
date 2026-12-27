# CustoPiZer for Pioreactor

This repo customizes Raspberry Pi OS Lite with Pioreactor software and files. Builds currently target Debian Trixie with Python 3.13.

### How does it work?

Releases of [Pioreactor](https://github.com/Pioreactor/pioreactor) trigger two parallel ARMHF builds in GitHub Actions, one for leader-worker and one for leader. A single release job collects both ZIPs and their image checksums before publishing. Manual runs only publish when `publish_release` is enabled.

The following url will point to a specific asset in the latest release:
```
https://github.com/pioreactor/custopizer/releases/latest/download/<asset_name>
```

### Nightlies

Available at [nightly.pioreactor.com/](https://nightly.pioreactor.com/)

The nightly host builds images sequentially. Its ARMHF leader-worker build exports a PyYAML wheel with LibYAML support for the worker build in the same run. Standalone and release ARMHF builds compile their own copy. ARM64 uses a prebuilt wheel.

#### Nightly clock regression (pio-4lky)

After the idle test Pi boots a new image, run `make evaluate-nightly` from the Mac over Tailscale.
This connects through MGMT, restarts Mosquitto with its wall clock 311 days behind,
then steps it forward to the present. The host clock and RTC stay unchanged.
The test checks session continuity, fresh and retained `ready` responses from
`monitor` and `mqtt_to_db_streaming`, and new MQTT errors in the Pioreactor log.
On exit it removes the runtime override and restarts the normal broker.
Run this separately from image publication, since it interrupts MQTT on the jig.

For a broker-only check on Debian with Mosquitto and its clients installed, run
`bash scripts/evaluate_mqtt_clock.sh --isolated`. It uses local port 11999 and
downloads and unpacks libfaketime temporarily if needed. A second CONNACK
indicates a disconnect even if both test messages arrived.

### Local build

With Docker running:

```
bash make_leader_image.sh <version> ./config.local
```

Other local image helpers are `make_leader_worker_image.sh` and `make_worker_image.sh`.

**Systemd Targets**
- Common: `pioreactor.target` — pulls up shared services (`pioreactor-web.target`, `everyboot`, `firstboot`, `wifi_powersave`, `write_ip`, `bootfs_wifi`, `bootfs_plugins.service`, `local_access_point`, `pioreactor_startup_run@monitor`, `network-info.timer`, `pioreactor-wifi-recovery.timer`).
- Leader: `pioreactor-leader.target` — adds `mosquitto`, `pioreactor_startup_run@mqtt_to_db_streaming`, `backup-database.timer`, `ui-exports-cleanup.timer`.
- Worker: `pioreactor-worker.target` — adds `load_rp2040`.
- Web: `pioreactor-web.target` — groups `lighttpd.service` and `huey.service` for joint start/stop/restart.

Enable only the appropriate targets during image build; individual units are not enabled directly in scripts anymore.

**Timers (replaces cron)**
- `network-info.timer`: updates `/boot/firmware/network_info.txt` every 5 minutes.
- `pioreactor-wifi-recovery.timer`: retries stranded autoconnect Wi-Fi clients at most every five minutes; resets the Wi-Fi MMC host only for the existing Broadcom SDIO failure checks. Its script and units are synced from Pioreactor `packaging/runtime-files/`.
- `backup-database.timer`: weekly database backup via `pio run backup_database`.
- `ui-exports-cleanup.timer`: monthly cleanup of exported files in `/run/pioreactor/exports`.

Check with `systemctl list-dependencies pioreactor*.target` and `systemctl list-timers` on a device.

**Boot Partition Inputs**

The boot partition (`bootfs`, mounted at `/boot/firmware`) is a FAT volume that shows up as a drive when the flashed card is put in a PC, so files placed there reach the unit without SSH or a network.
- `config.ini`: merged into `unit_config.ini` by `everyboot.sh` on every boot.
- `wifi.ini`: `[wifi] ssid`/`passphrase`, applied by `bootfs_wifi.service` before `network-online.target`.
- `local_access_point`: presence enables the hotspot; the first two characters set the Wi-Fi regulatory country.
- `pioreactor/plugins/*.whl`: plugin wheels (the same layout as a USB drive), installed by `bootfs_plugins.service`. Each wheel with a `[pioreactor.plugins]` entry point is installed with `pip --no-index --find-links` against that folder, so dependency wheels dropped alongside resolve offline, then handed to `pio plugins install --source`, which merges UI assets and `additional_config.ini` exactly as the UI does. `LEADER_ONLY` plugins are skipped on workers. Corrupt wheels and wheels with direct URL dependencies are rejected before installation and moved to `failed/` with diagnostics. Archive checks and installation commands have timeouts, and the complete service is bounded to one hour. A plugin that fails to install is moved to `pioreactor/plugins/failed/` next to a `.log` of the attempt. The service runs at boot after `firstboot.service` and `everyboot.service`. Workers without `/home/pioreactor/.pioreactor/config.ini` leave the wheels untouched; installation runs on the next boot after cluster addition delivers the config and reboots the worker. Config arrival does not trigger installation during onboarding.

**Web Stack Ops**
- Restart both web services: `sudo systemctl restart pioreactor-web.target`
- Start/stop both: `sudo systemctl start|stop pioreactor-web.target`

**Environment File**
- Shared env for units at `/etc/pioreactor.env`:
  - `DOT_PIOREACTOR=/home/pioreactor/.pioreactor` (used to locate configs and data)
  - `RUN_PIOREACTOR=/run/pioreactor` (tmpfs for ephemeral runtime files)
  - `PIO_EXPORTS_DIR=/run/pioreactor/exports` (override to redirect `/exports/` storage)
  - `LG_WD=/run/pioreactor` and `TMPDIR=/tmp/` for temp paths
- Units reference it via `EnvironmentFile=/etc/pioreactor.env`.
- `/usr/local/bin/pio` and `/usr/local/bin/pios` source `/etc/pioreactor.env` before delegating into `/opt/pioreactor/venv/bin`, so non-interactive SSH commands and `nohup` inherit the same Pioreactor environment.

**Image Flavors → Targets**
- Leader: enable `pioreactor.target` + `pioreactor-leader.target`.
- Worker: enable `pioreactor.target` + `pioreactor-worker.target`.
- Leader+Worker: enable all three targets.

These are applied by the top-level `make_*_image.sh` scripts and in CI.

**Exports Location**
- `/exports/` is served from `/run/pioreactor/exports` (tmpfs, cleared on reboot). No exports are stored under `~/.pioreactor` unless you set `PIO_EXPORTS_DIR` to a persistent path, which will be symlinked into `/run/pioreactor/exports` on boot.

**FastCGI Socket**
- lighttpd connects to the Flask backend via Unix socket `RUN_PIOREACTOR/pioreactor_web.sock`.

**Cache**
- Transient UI/Huey/cache files live under `/run/pioreactor/cache` (created on boot via tmpfiles), replacing the previous `/tmp/pioreactor_cache`.

## Repository Purpose and Usage
- Builds Pioreactor-ready Raspberry Pi OS images from the official “lite” base by applying ordered customizations in `workspace/scripts/`.
- Produces three headless image flavors: leader, worker, and leader+worker, which differ by enabled systemd targets. Releases ship only leader+worker and leader: every unit starts standalone and becomes a worker when a leader adds it. The worker image is still buildable locally, and older releases still have worker and Zero W worker images. Build locally with Docker via `make_leader_image.sh`, `make_worker_image.sh`, or `make_leader_worker_image.sh` (`bash <script> <pio_version> ./config.local`), which output zipped `.img` files in `workspace/`.
- GitHub Actions receives dispatches from upstream `pioreactor` releases, runs the same containerized build (see `action.yml`), and attaches the images to the latest release; nightly images are hosted at `https://nightly.pioreactor.com/`.
- Artifacts: `workspace/scripts/files/` (systemd units/targets/timers, bash helpers, lighttpd configs, tmpfiles rules, firstboot/everyboot scripts, NetworkManager profiles) and `src/` (CustoPiZer driver files used in the container build).
- End users download the desired image (leader/worker/leader_worker) from GitHub releases or nightlies, flash to an SD card, and boot; services come pre-enabled via targets (`pioreactor.target`, `pioreactor-leader.target`, `pioreactor-worker.target`, `pioreactor-web.target`) so Pioreactor CLI/UI work immediately.

## Shared Pioreactor assets
- The Pioreactor application repo owns shared provisioning assets under `packaging/shared-assets`, including SQL schema files, default config, exportable datasets, and UI descriptor YAML.
- Before building images, run `scripts/sync_pioreactor_assets.sh ../pioreactor`.
- The local `make_*_image.sh` scripts run this automatically using `PIOREACTOR_REPO` or `../pioreactor`.
- The GitHub workflow checks out the matching Pioreactor ref and syncs those assets before each image build.
- The synced destinations under `workspace/scripts/files/sql/`, `workspace/scripts/files/pioreactor/config.example.ini`, `workspace/scripts/files/pioreactor/exportable_datasets/`, `workspace/scripts/files/pioreactor/ui/`, and the shared leader service/config files are generated build inputs and intentionally ignored by Git here.
- CustoPiZer still owns image-only boot and hardware services such as firstboot, worker targets, local access point setup, and RP2040 loading.

### Boot-partition YAML assets

Place `.yaml` or `.yml` files under `pioreactor/experiment_profiles/`,
`pioreactor/models/`, or `pioreactor/hardware/` on the SD card's boot partition.
Experiment profiles import on leaders only; models and hardware import on either
role. Preserve hardware subdirectories such as `hardware/hats/1.2/pwm.yaml` and
`hardware/models/my_model/1.0/adc.yaml`. Profile and model files must be directly
inside their respective directories.

After firstboot/everyboot and before application services start, the importer
validates each file and atomically replaces its matching `$DOT_PIOREACTOR` file,
without a backup. Imported files belong to `pioreactor:www-data`. Successful
inputs are removed; failures remain with an adjacent `<filename>.log` for retry
on the next boot. Hardware validation checks YAML mappings; runtime checks still
determine layered hardware compatibility. Profiles are made available, never
started automatically. Workers without `config.ini` defer imports until the
onboarding reboot. Other files and profiles staged on workers remain untouched.

Plugin wheels retain their separate boot installer. YAML importer runtime assets
are synced from Pioreactor's `packaging/runtime-files/`. This applies to leader,
leader-worker, and worker image builds.
