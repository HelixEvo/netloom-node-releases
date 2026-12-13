# NetLoom Node for Ubuntu

This repository distributes the NetLoom compute agent for Ubuntu Server 24.04 and 26.04 amd64. The compute host opens outbound HTTPS connections to the NetLoom dashboard. Browser consoles use secure WebSockets (WSS) through the dashboard relay. No inbound node port is needed. Use a dedicated host with systemd, Ubuntu Universe enabled, and /dev/kvm for QEMU guests.

## Optional company storage for labs and Canvas

In the dashboard, open **Company storage** and choose **Add company storage** to register a connector. Select the connector when creating a lab or diagram, or use the dashboard’s move action for an existing item. The wizard downloads `install-node-storage.sh` from a published node release and gives you a separate connector token. Paste that token at the hidden terminal prompt. The role installer requires sudo, systemd, curl, Python 3 and a Debian-based Linux host with apt. The storage node uses `/var/lib/netloom-storage/` with `canvas/` for diagrams and `labs/` for labs. To use a dedicated disk, mount it there before enrollment and configure it to mount at boot.

On a packaged compute node with company storage support, enrollment preserves the running service, configuration and package version. Use **Infrastructure → Update node** separately to upgrade the compute agent. Install version 0.9.54-1 or later for the current draw.io export layers. On a separate amd64 or arm64 host, the same wizard installs the lightweight `netloom-node-storage` package and starts `netloom-node.service`. Each host runs one node service.

To pause company storage, run `sudo bash ./install-node-storage.sh --disable` on the host. Rerun the wizard command for the same connector to resume. Pausing keeps stored labs and diagrams, the disk identity and compute configuration. Back up the storage volume and `/etc/netloom/storage.env` (or its `.disabled` copy) securely. Stored labs use readable JSON under `labs/<lab-uuid>/`. The lab definition is `lab.json` and related records use `<collection>/<record-uuid>.json`. `committed.data` holds the last finalized contents. Each Canvas diagram has a JSON record and an editable draw.io file under `canvas/`. These files can be read offline with standard tools, independently of the dashboard and its application key. Images and VM disks stay on their compute hosts. The packaged `CANVAS-STORAGE-FORMAT.md` covers interrupted writes, version fields and offline recovery.

## Install

Sign in to the dashboard and open **Infrastructure → Add my node**. Enter a name for this Ubuntu host. Copy the configuration shown once and keep it private. An administrator can also register a compute host and assign it to your account.

Each registration is for one compute host. Your device allowance is shared across every node you own, including devices started by people you have shared a node with.

Use the installation command shown with your registration. It verifies the installer against the selected release. The download below selects the latest stable release when you need a fresh copy. Check the SHA-256 value against the release before running the installer with sudo.

```bash
curl -qfsSL --proto '=https' --proto-redir '=https' \
  https://github.com/HelixEvo/netloom-node-releases/releases/latest/download/install.sh \
  --output install-netloom-node.sh && sha256sum install-netloom-node.sh
```

Run `sudo bash ./install-netloom-node.sh`. Release installers use the Debian package from their own tag, even if a newer release is published between downloads. Both compute and storage-only downloads require 0.9.54-1 or later. The installer checks the release asset’s SHA-256 digest, size, package name, version and architecture before invoking APT.

Before first startup, it checks QEMU using the runtime helper packaged with the node. On Ubuntu 26.04 with the affected QEMU package, it downloads and verifies the prebuilt AHCI repair. An already repaired host is left in place. Ubuntu 24.04 uses its distribution QEMU. Unknown Ubuntu 26.04 QEMU versions require review and are never automatically downgraded.

At first setup, paste the full configuration block from the dashboard. The input is hidden. Press Enter on a blank line to finish. The installer writes it to `/etc/blocpow/netloom.env` with mode `0600` and starts the node. Each compute host has its own UUID and credentials. The public release contains placeholders only.

If you already have the dashboard-issued configuration in a protected local file, use `sudo bash ./install-netloom-node.sh --config /path/to/node.env`. The optional `--qemu-bundle /path/to/qemu-ahci-ubuntu26.04-amd64.zip` uses a local copy of the exact verified runtime release. If you defer configuration, edit `/etc/blocpow/netloom.env` with `sudoedit`, then run `sudo systemctl enable --now docker.service openvswitch-switch.service netloom-node.service`.

Check the installed version with `/usr/bin/netloom-node --version`. In the dashboard, confirm **Online**, open the image inventory and check a running guest console for **WSS**. The console requires the matching dashboard, relay and compute agent. The relay authentication key stays on the dashboard server.

## Updates

Save guest configurations and finish captures, imports and operations. Stop the lab devices before using **Update node**. For a manual package upgrade, download the installer for the intended release. Rerunning a saved installer checks its original release.

Before upgrading, the installer checks existing node settings with the new binary. Keep the assigned UUID and credentials in `/etc/blocpow/netloom.env` with root ownership and mode `0600`. Set `NETLOOM_TRANSPORT=outbound`, use the HTTPS dashboard origin for `NETLOOM_CENTRAL_URL` and remove any `NETLOOM_LISTEN` entry. Existing storage enrollments and guest disks stay in place.

If QEMU needs replacement, stop all QEMU guests first. After a manual upgrade, restart the agent with `sudo systemctl restart netloom-node.service` and check its version, inventory and console. Hosts installed from a source checkout use their original update procedure.

## Runtime release maintenance

Each dedicated QEMU release listed by `bash /usr/lib/netloom-node/install-qemu-runtime.sh --list-reviewed-releases`
must contain the verified `qemu-ahci-ubuntu26.04-amd64.zip` and `qemu-ahci-corresponding-source.tar.xz`.
Publish those releases **without marking them Latest**. The release workflow pins both installers to the node tag.
The packaged runtime helper pins each QEMU bundle to its own reviewed tag and SHA-256.
The node workflow checks the QEMU assets before building a new node package.
Publish the reviewed installer changes before tagging the private node release.

On an installed node, run
`sudo bash /usr/lib/netloom-node/install-qemu-runtime.sh --check` to inspect the
runtime. After saving and stopping QEMU guests, `--install` installs the selected
repair, retaining original packages and rollback instructions. The dashboard's
agent updater does not automatically replace QEMU. No APT hold is installed.
Review future Ubuntu QEMU updates before rolling them across lab hosts.

Use an `agent/<task-name>` branch from `dev`, PR into `dev`, then a separate
reviewed PR to `main`. The release preparation does not merge or deploy changes.

Copyright © 2026 Marcus & Rhys Phillips (blocpow.io). All rights reserved. Third-party components are distributed under their respective licences; notices accompany the Debian package.
