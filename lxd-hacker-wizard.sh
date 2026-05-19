#!/usr/bin/env bash
# lxd-hacker-wizard-v2.sh
# Interactive LXD/LXC creator/editor for Docker, GPU passthrough, memory limits, and network fixes.
# Author: Aung Myat Thu [W01f]
# Run this on the LXD HOST, not inside the container.

set -Eeuo pipefail
IFS=$'\n\t'

VERSION="2.0.0-fixed-selector"
AUTHOR="Aung Myat Thu [W01f]"

# -----------------------------
# TTY-safe UI helpers
# -----------------------------
# IMPORTANT:
# All menus/prompts write directly to /dev/tty.
# This prevents the old bug where command substitution captured menu text
# and polluted the instance name, e.g. instance="Existing instances...gpu-test".
if [[ -r /dev/tty && -w /dev/tty ]]; then
  UI_OUT="/dev/tty"
  UI_IN="/dev/tty"
else
  UI_OUT="/dev/stderr"
  UI_IN="/dev/stdin"
fi

if [[ -t 1 || -w /dev/tty ]]; then
  C_RESET='\033[0m'
  C_GREEN='\033[38;5;46m'
  C_RED='\033[38;5;196m'
  C_YELLOW='\033[38;5;220m'
  C_BLUE='\033[38;5;45m'
  C_PURPLE='\033[38;5;129m'
  C_DIM='\033[2m'
  C_BOLD='\033[1m'
else
  C_RESET=''; C_GREEN=''; C_RED=''; C_YELLOW=''; C_BLUE=''; C_PURPLE=''; C_DIM=''; C_BOLD=''
fi

ui() { printf "%b\n" "$*" > "$UI_OUT"; }
ui_raw() { printf "%b" "$*" > "$UI_OUT"; }
say()   { ui "${C_GREEN}[+]${C_RESET} $*"; }
warn()  { ui "${C_YELLOW}[!]${C_RESET} $*"; }
err()   { ui "${C_RED}[-]${C_RESET} $*"; }
info()  { ui "${C_BLUE}[i]${C_RESET} $*"; }
step()  { ui "\n${C_PURPLE}==>${C_RESET} ${C_BOLD}$*${C_RESET}"; }
cmdlog(){ ui "${C_DIM}\$ $*${C_RESET}"; }

read_ui() {
  local __var="$1"
  local __prompt="$2"
  local __tmp=""
  IFS= read -r -p "$__prompt" __tmp < "$UI_IN" || true
  printf -v "$__var" '%s' "$__tmp"
}

pause() {
  local _tmp
  read_ui _tmp "$(printf "%b" "${C_GREEN}Press Enter to continue...${C_RESET} ")"
}

banner() {
  clear > "$UI_OUT" 2>/dev/null || true
  ui_raw "${C_GREEN}"
  cat > "$UI_OUT" <<'ART'
 ██╗     ██╗  ██╗██████╗     ██╗    ██╗██╗███████╗ █████╗ ██████╗ ██████╗ 
 ██║     ╚██╗██╔╝██╔══██╗    ██║    ██║██║╚══███╔╝██╔══██╗██╔══██╗██╔══██╗
 ██║      ╚███╔╝ ██║  ██║    ██║ █╗ ██║██║  ███╔╝ ███████║██████╔╝██║  ██║
 ██║      ██╔██╗ ██║  ██║    ██║███╗██║██║ ███╔╝  ██╔══██║██╔══██╗██║  ██║
 ███████╗██╔╝ ██╗██████╔╝    ╚███╔███╔╝██║███████╗██║  ██║██║  ██║██████╔╝
 ╚══════╝╚═╝  ╚═╝╚═════╝      ╚══╝╚══╝ ╚═╝╚══════╝╚═╝  ╚═╝╚═╝  ╚═╝╚═════╝ 
ART
  ui "${C_RESET}${C_DIM}          LXD/LXC automation console :: v${VERSION} :: green terminal mode${C_RESET}"
  ui "${C_RESET}${C_DIM}          Author: ${AUTHOR}${C_RESET}\n"
}

# -----------------------------
# Generic helpers
# -----------------------------
need_cmd() {
  command -v "$1" >/dev/null 2>&1 || {
    err "Missing command: $1"
    exit 1
  }
}

run() {
  cmdlog "$*"
  "$@"
}

ask_yes_no() {
  local prompt="$1"
  local default="${2:-n}"
  local answer suffix
  case "${default,,}" in
    y|yes) suffix="Y/n"; default="y" ;;
    *) suffix="y/N"; default="n" ;;
  esac

  while true; do
    read_ui answer "$(printf "%b" "${C_GREEN}?${C_RESET} ${prompt} [${suffix}]: ")"
    answer="${answer:-$default}"
    case "${answer,,}" in
      y|yes) return 0 ;;
      n|no)  return 1 ;;
      *) warn "Please answer y or n." ;;
    esac
  done
}

READ_VALUE=""
read_nonempty() {
  local prompt="$1"
  local value
  READ_VALUE=""
  while true; do
    read_ui value "$(printf "%b" "${C_GREEN}?${C_RESET} ${prompt}: ")"
    # Trim leading/trailing whitespace without external dependency.
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    if [[ -n "$value" ]]; then
      READ_VALUE="$value"
      return 0
    fi
    warn "Value cannot be empty."
  done
}

valid_lxd_name() {
  [[ "$1" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]{0,62}$ ]]
}

instance_exists() {
  lxc info "$1" >/dev/null 2>&1
}

instance_status() {
  lxc info "$1" 2>/dev/null | awk -F': ' '/^Status:/ {print $2; exit}'
}

is_running() {
  [[ "$(instance_status "$1" || true)" == "RUNNING" ]]
}

safe_device_exists() {
  local inst="$1" dev="$2"
  lxc config device show "$inst" 2>/dev/null | grep -qE "^${dev}:$"
}

preflight() {
  need_cmd lxc
  if ! lxc info >/dev/null 2>&1; then
    err "Cannot talk to LXD. Check that LXD is running and your user is in the lxd group."
    exit 1
  fi
}

# -----------------------------
# Instance/profile selectors
# -----------------------------
SELECTED_INSTANCE=""
SELECTED_PROFILES=()

list_instances_table() {
  local line name status idx=1
  local rows=()
  mapfile -t rows < <(lxc list --format csv -c ns 2>/dev/null | sed '/^$/d')

  if [[ ${#rows[@]} -eq 0 ]]; then
    return 1
  fi

  ui "\n${C_BOLD}Existing instances${C_RESET}"
  for line in "${rows[@]}"; do
    name="${line%%,*}"
    status="${line#*,}"
    [[ "$status" == "$name" ]] && status="unknown"
    printf "  %b%2d)%b %-30s %b%s%b\n" \
      "${C_GREEN}" "$idx" "${C_RESET}" "$name" "${C_DIM}" "$status" "${C_RESET}" > "$UI_OUT"
    ((idx++))
  done
  return 0
}

select_instance() {
  SELECTED_INSTANCE=""
  local rows=()
  local line name choice max

  mapfile -t rows < <(lxc list --format csv -c ns 2>/dev/null | sed '/^$/d')
  if [[ ${#rows[@]} -eq 0 ]]; then
    warn "No LXD instances found."
    return 1
  fi

  # Print menu directly to TTY. Do not echo from this function.
  list_instances_table || return 1

  max="${#rows[@]}"
  while true; do
    read_ui choice "$(printf "%b" "${C_GREEN}>${C_RESET} Select instance number: ")"
    if [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= max )); then
      line="${rows[$((choice-1))]}"
      name="${line%%,*}"
      if valid_lxd_name "$name" && instance_exists "$name"; then
        SELECTED_INSTANCE="$name"
        return 0
      fi
      err "Selected value is not a valid instance name: [$name]"
      return 1
    fi
    warn "Invalid choice. Choose 1-${max}."
  done
}

select_profiles() {
  SELECTED_PROFILES=()
  local profiles=()
  local raw idx part selected=()

  mapfile -t profiles < <(lxc profile list --format csv 2>/dev/null | awk -F',' '{print $1}' | sed '/^$/d')
  if [[ ${#profiles[@]} -eq 0 ]]; then
    warn "No profiles found. Using default."
    SELECTED_PROFILES=("default")
    return 0
  fi

  ui "\n${C_BOLD}Available profiles${C_RESET}"
  for idx in "${!profiles[@]}"; do
    printf "  %b%2d)%b %s\n" "${C_GREEN}" "$((idx+1))" "${C_RESET}" "${profiles[$idx]}" > "$UI_OUT"
  done
  ui "${C_DIM}Example: 1 or 1 2. Press Enter for default profile.${C_RESET}"

  read_ui raw "$(printf "%b" "${C_GREEN}>${C_RESET} Select profile number(s): ")"
  raw="${raw:-}"
  if [[ -z "$raw" ]]; then
    SELECTED_PROFILES=("default")
    return 0
  fi

  # Split by normal spaces typed by user.
  IFS=' ' read -r -a selected <<< "$raw"
  for part in "${selected[@]}"; do
    if [[ "$part" =~ ^[0-9]+$ ]] && (( part >= 1 && part <= ${#profiles[@]} )); then
      SELECTED_PROFILES+=("${profiles[$((part-1))]}")
    else
      warn "Ignoring invalid profile choice: $part"
    fi
  done

  if [[ ${#SELECTED_PROFILES[@]} -eq 0 ]]; then
    SELECTED_PROFILES=("default")
  fi
}

# -----------------------------
# Stop/restart helpers for config changes
# -----------------------------
RESTART_AFTER_CONFIG=0
stop_if_running_for_config() {
  local inst="$1"
  RESTART_AFTER_CONFIG=0
  if is_running "$inst"; then
    warn "'$inst' is running. Some LXD config changes need stop/start."
    if ask_yes_no "Stop '$inst', apply changes, then start it again" y; then
      run lxc stop "$inst"
      RESTART_AFTER_CONFIG=1
    fi
  fi
}

restart_if_needed() {
  local inst="$1"
  if [[ "${RESTART_AFTER_CONFIG:-0}" == "1" ]]; then
    run lxc start "$inst"
    RESTART_AFTER_CONFIG=0
  fi
}

# -----------------------------
# LXD actions
# -----------------------------
apply_docker_security() {
  local inst="$1"
  step "Applying Docker-friendly LXD security options to $inst"
  stop_if_running_for_config "$inst"

  run lxc config set "$inst" security.nesting true
  run lxc config set "$inst" security.syscalls.intercept.mknod true
  run lxc config set "$inst" security.syscalls.intercept.setxattr true
  run lxc config set "$inst" limits.kernel.memlock unlimited

  if ask_yes_no "Add AppArmor unconfined fallback? Only for trusted lab/dev containers" n; then
    run lxc config set "$inst" raw.lxc "lxc.apparmor.profile=unconfined"
    warn "This reduces isolation. Use only for trusted containers."
  fi

  restart_if_needed "$inst"
  say "Docker-friendly security options applied to $inst."
}

set_memory_limit() {
  local inst="$1" limit
  step "Memory limit for $inst"
  ui "${C_DIM}Examples: 2GB, 4096MB, 12GB. Type 'none' to unset.${C_RESET}"
  read_nonempty "Memory limit"
  limit="$READ_VALUE"

  if [[ "${limit,,}" == "none" ]]; then
    run lxc config unset "$inst" limits.memory || true
    say "Memory limit removed."
  else
    run lxc config set "$inst" limits.memory "$limit"
    say "Memory limit set to $limit."
  fi
}

show_config() {
  local inst="$1"
  step "Expanded config for $inst"
  run lxc config show "$inst" --expanded
  step "Local devices for $inst"
  run lxc config device show "$inst"
}

network_test() {
  local inst="$1"
  step "Network test inside $inst"
  if ! is_running "$inst"; then
    run lxc start "$inst"
  fi
  run lxc exec "$inst" -- bash -lc 'set +e; echo "== route =="; ip route; echo; echo "== ping 1.1.1.1 =="; ping -c2 1.1.1.1; echo; echo "== DNS =="; getent hosts google.com || true'
}

fix_lxdbr0_nat() {
  step "Fix lxdbr0 NAT"
  if ! lxc network show lxdbr0 >/dev/null 2>&1; then
    warn "lxdbr0 not found. Skipping."
    return 0
  fi
  run lxc network set lxdbr0 ipv4.nat true
  run lxc network set lxdbr0 ipv4.firewall true
  if ask_yes_no "Enable ipv4.routing on lxdbr0" n; then
    run lxc network set lxdbr0 ipv4.routing true
  fi
  if ask_yes_no "Disable IPv6 address on lxdbr0? Useful if IPv6 is broken" n; then
    run lxc network set lxdbr0 ipv6.address none
  fi
  say "lxdbr0 updated. Restart affected instances if needed."
}

host_diagnostics() {
  step "Host diagnostics"
  run lxc version || true
  echo
  run lxc info || true
  echo
  run lxc list || true
  echo
  run lxc profile list || true
  echo
  run lxc network list || true
  echo
  gpu_host_info
}

# -----------------------------
# GPU actions
# -----------------------------
gpu_host_info() {
  step "Host GPU/CDI quick check"
  if command -v nvidia-smi >/dev/null 2>&1; then
    run nvidia-smi -L || true
  else
    warn "nvidia-smi not found on host. Host NVIDIA driver may be missing."
  fi

  if command -v nvidia-ctk >/dev/null 2>&1; then
    run nvidia-ctk cdi list || true
  else
    warn "nvidia-ctk not found. CDI mode may need nvidia-container-toolkit."
  fi
}

remove_gpu_device_if_needed() {
  local inst="$1"
  local current_id=""
  if safe_device_exists "$inst" gpu0; then
    current_id="$(lxc config device get "$inst" gpu0 id 2>/dev/null || true)"
    warn "gpu0 already exists on $inst. Current id: ${current_id:-<empty>}"
    if [[ "$current_id" == *"\\n"* || "$current_id" =~ n$ ]]; then
      warn "The GPU id looks suspicious, like the previous id=nvidia.com/gpu=0\\n mistake."
    fi
    if ask_yes_no "Remove and recreate gpu0" y; then
      run lxc config device remove "$inst" gpu0
    else
      return 1
    fi
  fi
  return 0
}

add_or_repair_gpu() {
  local inst="$1" choice gpu_id
  step "GPU passthrough wizard for $inst"
  gpu_host_info
  stop_if_running_for_config "$inst"

  remove_gpu_device_if_needed "$inst" || {
    warn "Keeping existing gpu0. Skipping GPU add."
    restart_if_needed "$inst"
    return 0
  }

  ui "\n${C_BOLD}GPU passthrough mode${C_RESET}"
  ui "  1) CDI specific NVIDIA GPU  -> id=nvidia.com/gpu=0    [recommended]"
  ui "  2) CDI all NVIDIA GPUs      -> id=nvidia.com/gpu=all"
  ui "  3) Legacy LXD NVIDIA mode   -> no CDI id + nvidia.runtime=true"
  ui "  4) Generic physical GPU     -> no CDI id, no nvidia.runtime"
  read_ui choice "$(printf "%b" "${C_GREEN}>${C_RESET} Select mode [1]: ")"
  choice="${choice:-1}"

  case "$choice" in
    1)
      gpu_id="nvidia.com/gpu=0"
      run lxc config unset "$inst" nvidia.runtime || true
      run lxc config unset "$inst" nvidia.driver.capabilities || true
      run lxc config device add "$inst" gpu0 gpu gputype=physical id="$gpu_id"
      ;;
    2)
      gpu_id="nvidia.com/gpu=all"
      run lxc config unset "$inst" nvidia.runtime || true
      run lxc config unset "$inst" nvidia.driver.capabilities || true
      run lxc config device add "$inst" gpu0 gpu gputype=physical id="$gpu_id"
      ;;
    3)
      run lxc config set "$inst" nvidia.runtime true
      run lxc config set "$inst" nvidia.driver.capabilities compute,utility
      run lxc config device add "$inst" gpu0 gpu gputype=physical
      ;;
    4)
      run lxc config unset "$inst" nvidia.runtime || true
      run lxc config unset "$inst" nvidia.driver.capabilities || true
      run lxc config device add "$inst" gpu0 gpu gputype=physical
      ;;
    *)
      warn "Invalid GPU mode. Skipping."
      restart_if_needed "$inst"
      return 0
      ;;
  esac

  restart_if_needed "$inst"
  say "GPU config added/repaired for $inst."

  if ask_yes_no "Run nvidia-smi inside $inst now" y; then
    if ! is_running "$inst"; then run lxc start "$inst"; fi
    run lxc exec "$inst" -- bash -lc 'nvidia-smi || { echo; echo "No NVIDIA device yet. Check /dev/nvidia* and host CDI."; ls -lah /dev/nvidia* 2>/dev/null || true; }'
  fi
}

remove_gpu() {
  local inst="$1"
  step "Remove GPU passthrough from $inst"
  stop_if_running_for_config "$inst"
  if safe_device_exists "$inst" gpu0; then
    run lxc config device remove "$inst" gpu0
  else
    warn "gpu0 does not exist on $inst."
  fi
  if ask_yes_no "Unset NVIDIA runtime options too" y; then
    run lxc config unset "$inst" nvidia.runtime || true
    run lxc config unset "$inst" nvidia.driver.capabilities || true
  fi
  restart_if_needed "$inst"
}

# -----------------------------
# Docker install
# -----------------------------
install_docker() {
  local inst="$1"
  step "Install Docker + Docker Compose plugin inside $inst"

  if ! is_running "$inst"; then
    run lxc start "$inst"
  fi

  warn "Docker inside LXC needs nesting and syscall intercept settings."
  if ask_yes_no "Apply Docker-friendly security options first" y; then
    apply_docker_security "$inst"
    if ! is_running "$inst"; then run lxc start "$inst"; fi
  fi

  run lxc exec "$inst" -- bash -lc '
set -Eeuo pipefail
export DEBIAN_FRONTEND=noninteractive
if [[ ! -r /etc/os-release ]]; then
  echo "Cannot detect OS" >&2
  exit 1
fi
. /etc/os-release
if [[ "${ID}" != "ubuntu" && "${ID}" != "debian" ]]; then
  echo "This installer supports Ubuntu/Debian only. Detected: ${ID}" >&2
  exit 1
fi
apt-get update
apt-get install -y ca-certificates curl gnupg lsb-release apt-transport-https
install -m 0755 -d /etc/apt/keyrings
if [[ ! -f /etc/apt/keyrings/docker.gpg ]]; then
  curl -fsSL "https://download.docker.com/linux/${ID}/gpg" | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
fi
chmod a+r /etc/apt/keyrings/docker.gpg
ARCH="$(dpkg --print-architecture)"
CODENAME="${VERSION_CODENAME:-${UBUNTU_CODENAME:-}}"
if [[ -z "$CODENAME" ]]; then
  echo "Cannot detect distro codename." >&2
  exit 1
fi
cat > /etc/apt/sources.list.d/docker.list <<DOCKERREPO
deb [arch=${ARCH} signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/${ID} ${CODENAME} stable
DOCKERREPO
apt-get update
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
systemctl enable --now docker || service docker start || true
docker --version
docker compose version
'

  if ask_yes_no "Test Docker with hello-world" y; then
    run lxc exec "$inst" -- bash -lc 'docker run --rm hello-world'
  fi

  say "Docker install flow completed for $inst."
}

# -----------------------------
# Create/edit flows
# -----------------------------
create_instance() {
  local name image p
  local args=()
  step "Create new LXD instance"

  while true; do
    read_nonempty "Instance name"
    name="$READ_VALUE"
    if ! valid_lxd_name "$name"; then
      warn "Use letters, numbers, dot, and dash. Must start with letter/number."
      continue
    fi
    if instance_exists "$name"; then
      warn "Instance '$name' already exists."
      continue
    fi
    break
  done

  read_ui image "$(printf "%b" "${C_GREEN}?${C_RESET} Image [ubuntu:24.04]: ")"
  image="${image:-ubuntu:24.04}"

  select_profiles
  for p in "${SELECTED_PROFILES[@]}"; do
    args+=(--profile "$p")
  done

  step "Launching $name from $image"
  run lxc launch "$image" "$name" "${args[@]}"

  if ask_yes_no "Enable Docker-friendly security features" y; then
    apply_docker_security "$name"
  fi
  if ask_yes_no "Add/repair GPU passthrough" n; then
    add_or_repair_gpu "$name"
  fi
  if ask_yes_no "Set memory limit" n; then
    set_memory_limit "$name"
  fi
  if ask_yes_no "Install Docker and Docker Compose plugin" n; then
    install_docker "$name"
  fi
  if ask_yes_no "Run network test" y; then
    network_test "$name"
  fi

  say "Instance '$name' is ready. bye :P"
}

open_shell() {
  local inst="$1"
  if ! is_running "$inst"; then
    if ask_yes_no "'$inst' is not running. Start it now" y; then
      run lxc start "$inst"
    else
      return 0
    fi
  fi
  run lxc exec "$inst" -- bash || run lxc exec "$inst" -- sh || true
}

edit_instance_menu() {
  local inst="$1" choice status
  while true; do
    banner
    status="$(instance_status "$inst" || true)"
    status="${status:-unknown}"
    ui "${C_BOLD}Editing:${C_RESET} $inst  ${C_DIM}status=${status}${C_RESET}"
    cat > "$UI_OUT" <<MENU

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
MENU
    read_ui choice "$(printf "%b" "${C_GREEN}root@lxd-wizard${C_RESET}:${C_DIM}~${C_RESET}# ")"
    case "$choice" in
      1) apply_docker_security "$inst"; pause ;;
      2) add_or_repair_gpu "$inst"; pause ;;
      3) remove_gpu "$inst"; pause ;;
      4) set_memory_limit "$inst"; pause ;;
      5) install_docker "$inst"; pause ;;
      6) network_test "$inst"; pause ;;
      7) fix_lxdbr0_nat; pause ;;
      8) show_config "$inst"; pause ;;
      9) run lxc start "$inst" || true; pause ;;
      10) run lxc stop "$inst" || true; pause ;;
      11) run lxc restart "$inst" || true; pause ;;
      12) open_shell "$inst"; pause ;;
      0) break ;;
      *) warn "Unknown option."; pause ;;
    esac
  done
}

edit_instance() {
  local inst
  select_instance || return 0
  inst="$SELECTED_INSTANCE"

  # Hard safety guard: never allow menu text/newlines to become instance name.
  if [[ -z "$inst" || "$inst" == *$'\n'* || "$inst" == *$'\r'* ]] || ! valid_lxd_name "$inst" || ! instance_exists "$inst"; then
    err "Invalid selected instance value: [$inst]"
    return 1
  fi

  edit_instance_menu "$inst"
}

# -----------------------------
# Main menu
# -----------------------------
main_menu() {
  local choice
  while true; do
    banner
    cat > "$UI_OUT" <<MENU
  1) Create new instance
  2) Edit existing instance
  3) Host diagnostics
  4) Fix lxdbr0 NAT
  5) List current instances
  0) Exit
MENU
    read_ui choice "$(printf "%b" "${C_GREEN}root@lxd-wizard${C_RESET}:${C_DIM}~${C_RESET}# ")"
    case "$choice" in
      1) create_instance; pause ;;
      2) edit_instance; pause ;;
      3) host_diagnostics; pause ;;
      4) fix_lxdbr0_nat; pause ;;
      5) list_instances_table || warn "No instances found."; pause ;;
      0) say "bye :P"; exit 0 ;;
      *) warn "Unknown option."; pause ;;
    esac
  done
}

preflight
main_menu
