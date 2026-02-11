#!/system/bin/sh

LOG_FILE="/data/local/tmp/adb-network-setup.log"
ADB_PORT=5555

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S'): $*" >> "$LOG_FILE"
}

(
    log "Starting ADB network setup"
    
    # Wait for boot completion
    while [ "$(getprop sys.boot_completed)" != "1" ]; do
        sleep 1
    done
    log "Boot completed"
    
    # Wait for adbd to be running
    timeout=30
    count=0
    while [ $count -lt $timeout ]; do
        if getprop init.svc.adbd | grep -q running; then
            log "adbd service is running"
            break
        fi
        sleep 1
        count=$((count + 1))
    done
    
    if [ $count -ge $timeout ]; then
        log "ERROR: adbd service not running after ${timeout}s"
        exit 1
    fi
    
    # Set ADB to listen on TCP port
    log "Setting ADB to listen on port $ADB_PORT"
    setprop service.adb.tcp.port "$ADB_PORT"
    
    # Restart adbd to apply changes
    log "Restarting adbd service"
    stop adbd
    start adbd
    
    # Wait for adbd to come back up
    sleep 2
    
    # Verify it's listening
    if netstat -tuln 2>/dev/null | grep -q ":$ADB_PORT"; then
        log "SUCCESS: ADB is now listening on port $ADB_PORT"
        log "Network interfaces:"
        ip addr show >> "$LOG_FILE" 2>&1
    elif ss -tuln 2>/dev/null | grep -q ":$ADB_PORT"; then
        log "SUCCESS: ADB is now listening on port $ADB_PORT"
        log "Network interfaces:"
        ip addr show >> "$LOG_FILE" 2>&1
    else
        log "WARNING: Could not verify ADB is listening (netstat/ss unavailable or port not open)"
    fi
    
    log "ADB network setup completed"
) &