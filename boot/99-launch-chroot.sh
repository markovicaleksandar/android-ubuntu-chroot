#!/system/bin/sh

CHROOT_SCRIPT="/data/ubuntu/start-ubuntu.sh"
LOG_FILE="/data/local/tmp/chroot-boot.log"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S'): $*"
}

(
    # Redirect all output to log file
    exec >> "$LOG_FILE" 2>&1
    
    log "Boot launcher started"
    
    # Wait for boot completion
    log "Waiting for boot completion"
    while [ "$(getprop sys.boot_completed)" != "1" ]; do
        sleep 1
    done
    log "Boot completed"
    
    # Wait for network (default route in any routing table)
    log "Waiting for network (default route)"
    timeout=120
    count=0
    
    while [ $count -lt $timeout ]; do
        if ip route show table all | grep -q default; then
            log "Network ready - default route found"
            break
        fi
        sleep 1
        count=$((count + 1))
    done
    
    if [ $count -ge $timeout ]; then
        log "WARNING: Network not ready after ${timeout}s, proceeding anyway"
    fi

    # Wait for Termux bash to be available
    log "Waiting for Termux bash to be available"
    max_attempts=10
    attempt=0

    while [ $attempt -lt $max_attempts ]; do
        if /data/data/com.termux/files/usr/bin/bash --version >> "$LOG_FILE" 2>&1; then
            log "Termux bash is available (attempt $((attempt + 1)))"
            break
        fi
        log "Termux bash not ready, attempt $((attempt + 1))/$max_attempts"
        sleep 2
        attempt=$((attempt + 1))
    done

    if [ $attempt -ge $max_attempts ]; then
        log "ERROR: Termux bash not available after $max_attempts attempts"
        exit 1
    fi
    # Launch the chroot script
    if [ -f "$CHROOT_SCRIPT" ]; then
        log "Launching chroot script"
        export WORK_DIR="/data/ubuntu"
        export PATH="/data/data/com.termux/files/usr/bin:$PATH"
        export RESOLV_CONF="/data/data/com.termux/files/usr/etc/resolv.conf"
        /data/data/com.termux/files/usr/bin/bash "$CHROOT_SCRIPT" -v
        log "Chroot script exited with code $?"
    else
        log "ERROR: Chroot script not found at $CHROOT_SCRIPT"
    fi
) &