#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail
export PATH="/data/data/com.termux/files/usr/bin:$PATH"

UBUNTU_DIR="/data/ubuntu"
CHROOT_DIR="$UBUNTU_DIR/root"
LOG_FILE="/data/ubuntu/chroot.log"
VERBOSE=false
INTERACTIVE=false
COMMAND=""
GITHUB_USERNAME="username"

# ============================================================================
# LOGGING FUNCTIONS
# ============================================================================

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" >> "$LOG_FILE"
    if $VERBOSE; then
        echo "$*"
    fi
}

error() {
    log "ERROR: $*"
    echo "ERROR: $*" >&2
}

# ============================================================================
# MOUNT RELATED FUNCTIONS
# ============================================================================

safe_mount() {
    local source="$1"
    local target="$2"
    local type="${3:-}"
    local options="${4:-}"
    
    # Check if already mounted
    if mount | grep -q " on $target "; then
        log "$target already mounted, skipping"
        return 0
    fi
    
    mkdir -p "$target"
    
    if [[ -n "$type" ]]; then
        if [[ -n "$options" ]]; then
            mount -t "$type" -o "$options" "$source" "$target"
        else
            mount -t "$type" "$source" "$target"
        fi
    else
        mount --bind "$source" "$target"
    fi
    
    log "Mounted $source -> $target"
}

setup_mounts() {
    log "Setting up chroot mounts..."
    
    local resolv_conf_path="/data/data/com.termux/files/usr/etc/resolv.conf"
    
    # Mount ubuntu first
    cd "$UBUNTU_DIR"
    bash mount-ubuntu.sh $($VERBOSE && echo "-v")
    
    # Essential mounts
    safe_mount /proc "$CHROOT_DIR/proc" proc
    safe_mount /sys "$CHROOT_DIR/sys" sysfs
    safe_mount /dev "$CHROOT_DIR/dev"
    safe_mount /dev/pts "$CHROOT_DIR/dev/pts" devpts
    safe_mount /dev/shm "$CHROOT_DIR/dev/shm" tmpfs
    
    # DNS resolution - force overwrite with working resolv.conf
    rm -f "$CHROOT_DIR/etc/resolv.conf"
    cp "$resolv_conf_path" "$CHROOT_DIR/etc/resolv.conf"
    chmod 644 "$CHROOT_DIR/etc/resolv.conf"
    log "Copied resolv.conf from Termux"
    
    # Optional: Android storage access
    if [[ -d /sdcard ]]; then
        mkdir -p "$CHROOT_DIR/mnt/sdcard"
        safe_mount /sdcard "$CHROOT_DIR/mnt/sdcard"
    fi
    
    log "All mounts complete"
}

cleanup_mounts() {
    log "Cleaning up mounts..."
    
    stop_sshd
    
    # Kill any remaining processes that might be using the chroot
    local pids=$(lsof -t "$CHROOT_DIR" 2>/dev/null || true)
    if [[ -n "$pids" ]]; then
        log "Killing processes still using chroot: $pids"
        kill -9 $pids 2>/dev/null || true
        sleep 1
    fi
    
    local mounts=(
        "$CHROOT_DIR/mnt/sdcard"
        "$CHROOT_DIR/dev/shm"
        "$CHROOT_DIR/dev/pts"
        "$CHROOT_DIR/dev"
        "$CHROOT_DIR/sys"
        "$CHROOT_DIR/proc"
    )
    
    for mount_point in "${mounts[@]}"; do
        # Check if mounted before unmounting
        if mount | grep -q " on $mount_point "; then
            umount "$mount_point" 2>/dev/null || umount -l "$mount_point"
            log "Unmounted $mount_point"
        fi
    done
    
    # Unmount ubuntu image
    cd "$UBUNTU_DIR"
    bash mount-ubuntu.sh -u $($VERBOSE && echo "-v")
    log "Unmounted ubuntu image"
}

# ============================================================================
# CHROOT EXECUTION FUNCTIONS
# ============================================================================

in_chroot() {
    chroot "$CHROOT_DIR" /bin/bash <<CHROOT_EOF 2>&1 | tee -a "$LOG_FILE" | if $VERBOSE; then cat; else cat > /dev/null; fi
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/games:/usr/local/games:/snap/bin
$@
CHROOT_EOF
}

enter_interactive() {
    log "Entering interactive chroot session..."
    chroot "$CHROOT_DIR" /bin/bash -c "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/games:/usr/local/games:/snap/bin exec /bin/bash"
    log "Exited interactive session"
}

wait_for_chroot_processes() {
    log "Waiting for chroot processes to finish..."
    echo "Container running. Press Ctrl+C to stop and cleanup."
    
    # Wait for all processes to exit (check if any processes are using the chroot)
    while lsof -t "$CHROOT_DIR" &>/dev/null; do
        sleep 5
    done
    
    log "All chroot processes finished"
}

# ============================================================================
# CHROOT ENVIRONMENT SETUP FUNCTIONS
# ============================================================================

set_hostname() {
    log "Setting hostname..."
    
    local host_name=$(hostname)
    
    in_chroot "
        echo '$host_name' > /etc/hostname
        hostname '$host_name'
        
        # Also update /etc/hosts
        if ! grep -q '127.0.1.1' /etc/hosts; then
            echo '127.0.1.1 $host_name' >> /etc/hosts
        fi
    "
    
    log "Hostname set to $host_name"
}

run_cloud_init() {
    log "Running cloud-init to create ubuntu user..."
    
    in_chroot '
        # Configure cloud-init to use only NoCloud datasource (fast, no network)
        echo "datasource_list: [ NoCloud, None ]" > /etc/cloud/cloud.cfg.d/90_dpkg.cfg
        # Run cloud-init with NoCloud only
        cloud-init clean --logs
        cloud-init init --local
        cloud-init init
        echo "Cloud-init completed"
    '
    
    log "Cloud-init finished"
}

setup_and_start_sshd() {
    log "Setting up SSH daemon..."
    
    in_chroot '
        [[ ! -f /etc/ssh/ssh_host_rsa_key ]] && ssh-keygen -A
        mkdir -p /run/sshd
        chown root:root /run/sshd
        chmod 755 /run/sshd
        /usr/sbin/sshd
    '
    
    log "SSH daemon started"
}

stop_sshd() {
    log "Stopping SSH daemon..."
    
    # Kill all sshd processes in the chroot
    if chroot "$CHROOT_DIR" pgrep sshd >/dev/null 2>&1; then
        chroot "$CHROOT_DIR" pkill sshd
        # Wait for processes to actually die
        sleep 1
        log "SSH daemon stopped"
    else
        log "SSH daemon not running"
    fi
}

set_ubuntu_password() {
    log "Configuring ubuntu user..."
    
    in_chroot "
        if id ubuntu &>/dev/null; then
            echo 'ubuntu:ubuntu' | chpasswd
            sudo -u ubuntu ssh-import-id gh:$GITHUB_USERNAME
        else
            echo 'WARNING: ubuntu user does not exist'
        fi
    "
    
    log "Ubuntu user configured"
}

# ============================================================================
# ARGUMENT PARSING AND MAIN
# ============================================================================

usage() {
    cat <<EOF
Usage: ${0##*/} [OPTIONS]

Setup and enter Ubuntu chroot environment

OPTIONS:
    -c COMMAND           Run command inside chroot
    -i, --interactive    Enter interactive bash shell
    -k, --kill           Stop sshd and unmount
    -v, --verbose        Show log messages in terminal
    -h, --help           Show this help message

EXAMPLES:
    ${0##*/} -v              # Start chroot, wait for processes
    ${0##*/} -i              # Start and enter interactive
    ${0##*/} -c 'apt update' # Run command in chroot
    ${0##*/} --kill          # Stop and cleanup

EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -c) COMMAND="$2"; shift 2 ;;
            -i|--interactive) INTERACTIVE=true; shift ;;
            -k|--kill) cleanup_mounts; exit 0 ;;
            -v|--verbose) VERBOSE=true; shift ;;
            -h|--help) usage; exit 0 ;;
            *) echo "Unknown option: $1" >&2; usage >&2; return 1 ;;
        esac
    done
}

main() {
    parse_args "$@"
    
    
    # Disable auto-fail if interactive mode requested
    if $INTERACTIVE; then
        set +e
    fi
    
    # Set up cleanup trap
    trap 'cleanup_mounts' EXIT INT TERM
    
    # Do all setup
    setup_mounts
    set_hostname
    run_cloud_init
    setup_and_start_sshd
    set_ubuntu_password
    
    log "Chroot setup complete"
    
    # Run command if provided
    if [[ -n "$COMMAND" ]]; then
        log "Running command in chroot: $COMMAND"
        in_chroot "$COMMAND"
    fi
    
    # Enter interactive if requested, otherwise wait for processes
    if $INTERACTIVE; then
        enter_interactive
    else
        wait_for_chroot_processes
    fi
}

# Run if executed directly
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    main "$@"
fi