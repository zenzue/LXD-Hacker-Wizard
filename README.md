# LXD Hacker Wizard

Interactive Bash automation for creating and managing LXD/LXC containers with Docker support, GPU passthrough, memory limits, network checks, and common LXD lab fixes.

```text
LXD/LXC automation console :: v2.0.0-fixed-selector :: green terminal mode
Author: Aung Myat Thu [W01f]
```

## Overview

`lxd-hacker-wizard-v2.sh` is a terminal-based helper script for LXD hosts. It helps you create new containers or edit existing containers through an interactive hacker-style menu.

It is designed for lab, development, AI, GPU, Docker, and nested-container environments where you often need to repeat the same LXD configuration steps.

## Features

- Create a new LXD instance interactively
- Edit an existing LXD instance
- Show and select available LXD profiles
- Apply Docker-friendly LXD security options
- Add, repair, or remove GPU passthrough
- Support modern NVIDIA CDI GPU mode
- Avoid the common mistake of mixing CDI GPU mode with `nvidia.runtime=true`
- Detect and repair broken `gpu0` device configuration
- Set or remove memory limits
- Install Docker Engine and Docker Compose plugin inside Ubuntu/Debian containers
- Run network tests inside a container
- Fix common `lxdbr0` NAT settings
- Show expanded instance configuration and devices
- Open an interactive shell inside the selected instance
- Includes TTY-safe selector logic to prevent menu text from being captured as an instance name

## Requirements

Run this script on the **LXD host machine**, not inside the container.

Required on host:

```bash
lxc
```

Recommended for NVIDIA GPU passthrough:

```bash
nvidia-smi
nvidia-ctk
nvidia-container-toolkit
```

The Docker installer inside the script currently supports containers based on:

- Ubuntu
- Debian

## Installation

Download or copy the script to your LXD host:

```bash
chmod +x lxd-hacker-wizard-v2.sh
./lxd-hacker-wizard-v2.sh
```

If you previously used an old broken version, remove it first:

```bash
rm -f ./lxd-hacker-wizard.sh ./lxd-hacker-wizard-v2.sh
chmod +x lxd-hacker-wizard-v2.sh
./lxd-hacker-wizard-v2.sh
```

The correct fixed version should show:

```text
LXD/LXC automation console :: v2.0.0-fixed-selector :: green terminal mode
Author: Aung Myat Thu [W01f]
```

If you still see `v1.0.0`, you are running the old script file.

## Main Menu

```text
1) Create new instance
2) Edit existing instance
3) Host diagnostics
4) Fix lxdbr0 NAT
5) List current instances
0) Exit
```

## Create New Instance Flow

When you choose `Create new instance`, the script asks for:

1. Instance name
2. Image name, default: `ubuntu:24.04`
3. LXD profile selection
4. Whether to enable Docker-friendly security options
5. Whether to add GPU passthrough
6. Whether to set memory limit
7. Whether to install Docker and Docker Compose
8. Whether to run a network test

Example:

```text
? Instance name: test
? Image [ubuntu:24.04]: ubuntu:24.04
> Select profile number(s): 1 2
? Enable Docker-friendly security features [Y/n]: y
? Add/repair GPU passthrough [y/N]: y
? Set memory limit [y/N]: y
? Install Docker and Docker Compose plugin [y/N]: y
```

## Edit Existing Instance Flow

When you choose `Edit existing instance`, the script shows available instances:

```text
Existing instances
   1) gpu-test                       RUNNING
   2) test                       STOPPED
   3) test-hdd                       STOPPED
> Select instance number:
```

After selecting an instance, you will see:

```text
Editing: test  status=STOPPED

  1) Apply Docker-friendly security
  2) Add/repair GPU passthrough
  3) Remove GPU passthrough
  4) Set/unset memory limit
  5) Install Docker + Docker Compose plugin
  6) Run network test
  7) Fix lxdbr0 NAT
  8) Show expanded config/devices
  9) Start instance
 10) Stop instance
 11) Restart instance
 12) Open shell
  0) Back
```

## Docker-Friendly LXD Security Options

The script can apply the following settings:

```bash
lxc config set <instance> security.nesting true
lxc config set <instance> security.syscalls.intercept.mknod true
lxc config set <instance> security.syscalls.intercept.setxattr true
lxc config set <instance> limits.kernel.memlock unlimited
```

These options are useful when running Docker inside an LXC container.

The script can also optionally set:

```bash
lxc config set <instance> raw.lxc "lxc.apparmor.profile=unconfined"
```

Use this only for trusted lab or development containers because it reduces isolation.

## GPU Passthrough Modes

The GPU wizard supports four modes:

```text
1) CDI specific NVIDIA GPU  -> id=nvidia.com/gpu=0
2) CDI all NVIDIA GPUs      -> id=nvidia.com/gpu=all
3) Legacy LXD NVIDIA mode   -> no CDI id + nvidia.runtime=true
4) Generic physical GPU     -> no CDI id, no nvidia.runtime
```

Recommended mode for modern NVIDIA setups:

```bash
lxc config device add <instance> gpu0 gpu gputype=physical id=nvidia.com/gpu=0
```

For all NVIDIA GPUs:

```bash
lxc config device add <instance> gpu0 gpu gputype=physical id=nvidia.com/gpu=all
```

The script automatically unsets legacy NVIDIA runtime options when using CDI mode:

```bash
lxc config unset <instance> nvidia.runtime
lxc config unset <instance> nvidia.driver.capabilities
```

This avoids the common error:

```text
CDI mode is incompatible with any NVIDIA instance configuration option ("nvidia.runtime")
```

## Common GPU Repair Flow

If you previously added a broken GPU device, remove it and re-add cleanly:

```bash
lxc stop <instance>
lxc config device remove <instance> gpu0
lxc config unset <instance> nvidia.runtime
lxc config unset <instance> nvidia.driver.capabilities
lxc config device add <instance> gpu0 gpu gputype=physical id=nvidia.com/gpu=0
lxc start <instance>
lxc exec <instance> -- nvidia-smi
```

The script automates this flow through:

```text
2) Add/repair GPU passthrough
```

## NVIDIA CDI Check

On the host, check available CDI devices:

```bash
nvidia-ctk cdi list
```

If CDI devices are missing, regenerate the CDI spec:

```bash
sudo nvidia-ctk cdi generate --output=/var/run/cdi/nvidia.yaml
sudo systemctl restart lxd
```

Then restart the container:

```bash
lxc restart <instance>
lxc exec <instance> -- nvidia-smi
```

## Memory Limit

Set memory limit:

```bash
lxc config set <instance> limits.memory 8GB
```

Remove memory limit:

```bash
lxc config unset <instance> limits.memory
```

The wizard asks for values such as:

```text
2GB
4096MB
12GB
none
```

## Docker Installation Inside Container

The script installs:

- `docker-ce`
- `docker-ce-cli`
- `containerd.io`
- `docker-buildx-plugin`
- `docker-compose-plugin`

It runs the installation inside the selected container:

```bash
lxc exec <instance> -- bash -lc '<docker install commands>'
```

After installation, the script can test Docker using:

```bash
docker run --rm hello-world
```

## Network Test

The network test checks:

- Routing table
- Ping to `1.1.1.1`
- DNS resolution for `google.com`

Equivalent command:

```bash
lxc exec <instance> -- bash -lc 'ip route; ping -c2 1.1.1.1; getent hosts google.com'
```

## Fix lxdbr0 NAT

The wizard can apply common LXD bridge NAT settings:

```bash
lxc network set lxdbr0 ipv4.nat true
lxc network set lxdbr0 ipv4.firewall true
```

Optional settings:

```bash
lxc network set lxdbr0 ipv4.routing true
lxc network set lxdbr0 ipv6.address none
```

Use this when containers cannot access the internet.

## Selector Bug Fix

Older versions had a bug where the instance selector printed menu text to `stdout`. When used with command substitution, the selected instance became polluted like this:

```text
Existing instances
   1) gpu-test
   2) test
gpu-test
```

That caused broken commands such as:

```bash
lxc exec "Existing instances ... gpu-test" -- bash
```

Version `v2.0.0-fixed-selector` fixes this by:

- Printing interactive menus directly to `/dev/tty`
- Reading input directly from `/dev/tty`
- Storing selected values in internal variables
- Never returning menu text through `stdout`
- Validating selected instance names before running LXD commands

### `lxc` cannot connect to LXD

Check LXD status:

```bash
lxc info
```

If permission is denied, add your user to the `lxd` group and re-login:

```bash
sudo usermod -aG lxd "$USER"
newgrp lxd
```

### `gpu0 already exists`

Use the wizard option:

```text
2) Add/repair GPU passthrough
```

Then choose to remove and recreate `gpu0`.

Manual command:

```bash
lxc config device remove <instance> gpu0
```

### `No devices were found` inside container

Check host:

```bash
nvidia-smi
nvidia-smi -L
nvidia-ctk cdi list
```

Check container devices:

```bash
lxc exec <instance> -- ls -lah /dev/nvidia*
```

If `/dev/nvidia0` is missing, GPU passthrough is not correctly applied.

### Docker fails inside container

Apply Docker-friendly security first:

```text
1) Apply Docker-friendly security
```

Then restart the container:

```bash
lxc restart <instance>
```

If Docker still fails in a trusted lab container, you can optionally enable the AppArmor unconfined fallback from the wizard.

## Safety Notes

This script changes LXD instance configuration. Review each prompt before accepting.

Use `raw.lxc = lxc.apparmor.profile=unconfined` only for trusted lab containers because it weakens container isolation.

GPU passthrough and nested Docker are powerful but reduce the isolation boundary compared with a normal container.

## Recommended Lab Flow

For an AI/GPU Docker container:

1. Create a new Ubuntu instance
2. Select your storage/profile, for example `hdd`
3. Enable Docker-friendly security
4. Add GPU passthrough using CDI mode
5. Set memory limit if needed
6. Install Docker and Docker Compose
7. Run network test
8. Run `nvidia-smi` inside the container
9. Open shell

Example commands after setup:

```bash
lxc exec test -- nvidia-smi
lxc exec test -- docker --version
lxc exec test -- docker compose version
lxc exec test -- bash
```

## Author

Aung Myat Thu [W01f]

## License

Use and modify freely for internal lab, development, and educational environments.
