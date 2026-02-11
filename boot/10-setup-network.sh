#!/system/bin/sh

LOG_FILE="/data/local/tmp/network-setup.log"
HOSTNAME="pixel8"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S'): $*" >> "$LOG_FILE"
}

(
    log "Starting network setup"
    hostname $HOSTNAME
    resetprop -p net.hostname $HOSTNAME
    setprop net.hostname $HOSTNAME

    # Wait for boot completion
    while [ "$(getprop sys.boot_completed)" != "1" ]; do
        sleep 1
    done
    log "Boot completed"
    
    # Find all network interfaces (excluding loopback)
    interfaces=$(ip link show | grep -E '^[0-9]+:' | awk -F': ' '{print $2}' | grep -v '^lo$')
    
    if [ -z "$interfaces" ]; then
        log "ERROR: No network interfaces found"
        exit 1
    fi
    
    log "Found interfaces: $interfaces"
    
    # Bring up each interface and start DHCP
    for iface in $interfaces; do
        log "Configuring interface: $iface"
        
        # Bring interface up
        if ip link set "$iface" up; then
            log "Interface $iface brought up"
        else
            log "WARNING: Failed to bring up $iface"
            continue
        fi
        
        # Start DHCP client (using dhcpcd if available, fallback to dhclient)
        if command -v dhcpcd >/dev/null 2>&1; then
            dhcpcd "$iface" >> "$LOG_FILE" 2>&1 && log "DHCP started on $iface (dhcpcd)" || log "WARNING: DHCP failed on $iface"
        elif command -v dhclient >/dev/null 2>&1; then
            dhclient "$iface" >> "$LOG_FILE" 2>&1 && log "DHCP started on $iface (dhclient)" || log "WARNING: DHCP failed on $iface"
        else
            log "WARNING: No DHCP client found (dhcpcd/dhclient)"
        fi
    done
    
    # Wait for default route (check all routing tables)
    log "Waiting for default route..."
    timeout=60
    count=0
    while [ $count -lt $timeout ]; do
        if ip route show table all | grep -q default; then
            log "Network ready - default route found"
            ip route show table all >> "$LOG_FILE"
            exit 0
        fi
        sleep 1
        count=$((count + 1))
    done
    
    log "WARNING: No default route after ${timeout}s timeout"
    exit 1
) &