#!/usr/bin/env bash
set -euo pipefail

# Configuration
RELEASE="noble"

# Auto-detect architecture
DETECTED_ARCH=$(uname -m)
if [[ "$DETECTED_ARCH" == "x86_64" ]]; then
    ARCH="amd64"
elif [[ "$DETECTED_ARCH" == "aarch64" || "$DETECTED_ARCH" == "arm64" ]]; then
    ARCH="arm64"
else
    ARCH="arm64" # Default fallback
fi

IMAGE_FILE="${RELEASE}-server-cloudimg-${ARCH}.img"
IMAGE_SIZE="50G"
MOUNT_POINT="root"
VERBOSE=false

info() {
    $VERBOSE && echo "$@" || true
}

error() {
    echo "ERROR: $*" >&2
}

usage() {
    cat <<'EOF'
Usage: mount_ubuntu.sh [OPTIONS]

Options:
    -r, --release RELEASE    Ubuntu release (noble, jammy) [default: noble]
    -a, --arch ARCH          Architecture (amd64, arm64) [default: arm64]
    -i, --image IMAGE        Image file name [default: {release}-server-cloudimg-{arch}.img]
    -s, --size SIZE          Image size to resize to [default: 50G]
    -u, --unmount           Unmount the image
    -v, --verbose           Verbose output
    -h, --help              Show this help

Examples:
    mount_ubuntu.sh -r jammy -a arm64
    mount_ubuntu.sh -i custom.img -s 100G
    mount_ubuntu.sh -u
EOF
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        error "This script must be run as root (use sudo)"
        exit 1
    fi
}

check_dependencies() {
    local deps=("curl" "tar" "losetup" "mount" "mountpoint" "truncate" "resize2fs" "e2fsck")
    local missing_deps=()
    
    for dep in "${deps[@]}"; do
        if ! command -v "$dep" &>/dev/null; then
            missing_deps+=("$dep")
        fi
    done
    
    if [[ ${#missing_deps[@]} -gt 0 ]]; then
        error "Missing dependencies: ${missing_deps[*]}"
        exit 1
    fi
}

parse_args() {
    # Handle empty arguments
    if [[ $# -eq 0 ]]; then
        return 0
    fi
    
    local short_opts="r:a:i:s:uvh"
    local long_opts="release:,arch:,image:,size:,unmount,verbose,help"
    
    local getopt_out
    if ! getopt_out=$(getopt -n "${0##*/}" -o "$short_opts" -l "$long_opts" -- "$@" 2>&1); then
        echo "getopt failed with: $getopt_out" >&2
        usage >&2
        exit 1
    fi
    
    eval set -- "$getopt_out"
    
    local unmount=false
    
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -r|--release) RELEASE="$2"; shift 2 ;;
            -a|--arch) ARCH="$2"; shift 2 ;;
            -i|--image) IMAGE_FILE="$2"; shift 2 ;;
            -s|--size) IMAGE_SIZE="$2"; shift 2 ;;
            -u|--unmount) unmount=true; shift ;;
            -v|--verbose) VERBOSE=true; shift ;;
            -h|--help) usage; exit 0 ;;
            --) shift; break ;;
            *) error "Unknown option: $1"; exit 1 ;;
        esac
    done
    
    if [[ ! "$RELEASE" =~ ^(noble|jammy)$ ]]; then
        error "Invalid release: $RELEASE (must be noble or jammy)"
        exit 1
    fi
    
    if [[ ! "$ARCH" =~ ^(amd64|arm64)$ ]]; then
        error "Invalid architecture: $ARCH (must be amd64 or arm64)"
        exit 1
    fi
    
    # Set default image name if not specified
    if [[ -z "$IMAGE_FILE" ]]; then
        IMAGE_FILE="${RELEASE}-server-cloudimg-${ARCH}.img"
    fi
    
    if [[ "$unmount" == true ]]; then
        unmount_image
        exit 0
    fi
}

download_and_extract_image() {
    if [[ -f "$IMAGE_FILE" ]]; then
        info "Image file already exists: $IMAGE_FILE"
        chown root:root "$IMAGE_FILE"
        return 0
    fi
    
    local archive_file="${RELEASE}-server-cloudimg-${ARCH}.tar.gz"
    local url="https://cloud-images.ubuntu.com/${RELEASE}/current/${archive_file}"
    local default_img_name="${RELEASE}-server-cloudimg-${ARCH}.img"
    
    # Download if archive doesn't exist
    if [[ ! -f "$archive_file" ]]; then
        info "Downloading $url..."
        curl -fSL -o "$archive_file" "$url"
        info "Download complete: $archive_file"
    else
        info "Archive already exists: $archive_file"
    fi
    
    # Extract the default image name from archive
    info "Extracting image from $archive_file..."
    tar -xzf "$archive_file" "$default_img_name"
    
    # If user specified a different name, rename it
    if [[ "$IMAGE_FILE" != "$default_img_name" ]]; then
        mv "$default_img_name" "$IMAGE_FILE"
        info "Renamed to $IMAGE_FILE"
    fi
    
    # Ensure image is owned by root
    chown root:root "$IMAGE_FILE"
    
    info "Extraction complete: $IMAGE_FILE"
}

resize_image() {
    # Get current image size in bytes
    local current_size
    current_size=$(stat -c %s "$IMAGE_FILE" 2>/dev/null || stat -f %z "$IMAGE_FILE" 2>/dev/null)
    
    # Convert IMAGE_SIZE to bytes for comparison
    local target_size
    target_size=$(numfmt --from=iec "${IMAGE_SIZE}" 2>/dev/null || echo "53687091200") # 50G fallback
    
    if [[ "$current_size" -ge "$target_size" ]]; then
        info "Image already at or above target size"
        return 0
    fi
    
    info "Resizing image to $IMAGE_SIZE..."
    truncate -s "$IMAGE_SIZE" "$IMAGE_FILE"
    
    info "Running e2fsck on $IMAGE_FILE..."
    e2fsck -f -y "$IMAGE_FILE"
    
    info "Running resize2fs on $IMAGE_FILE..."
    resize2fs "$IMAGE_FILE"
    
    # Ensure image is owned by root after resize
    chown root:root "$IMAGE_FILE"
    
    info "Image resized successfully"
}

mount_image() {
    mkdir -p "$MOUNT_POINT"
    
    if mountpoint -q "$MOUNT_POINT"; then
        info "Image already mounted at $MOUNT_POINT"
        return 0
    fi
    
    info "Setting up loop device for $IMAGE_FILE..."
    local loop_dev
    loop_dev=$(losetup -f --show "$IMAGE_FILE")
    info "Loop device created: $loop_dev"
    
    info "Mounting $loop_dev to $MOUNT_POINT..."
    mount "$loop_dev" "$MOUNT_POINT"
    info "Image mounted at $MOUNT_POINT"
}

unmount_image() {
    info "Unmounting image..."
    
    if mountpoint -q "$MOUNT_POINT" 2>/dev/null; then
        info "Unmounting $MOUNT_POINT..."
        umount "$MOUNT_POINT"
        
        # Find and detach loop devices associated with our specific image
        info "Detaching loop devices..."
        local abs_image
        abs_image=$(realpath "$IMAGE_FILE")
        losetup -a | grep -F "($abs_image)" | cut -d: -f1 | while read -r loop_dev; do
            info "Detaching $loop_dev..."
            losetup -d "$loop_dev"
        done
    else
        info "Nothing mounted at $MOUNT_POINT"
    fi
    
    info "Unmount complete"
}

main() {
    check_root
    check_dependencies
    parse_args "$@"
    
    # Set default image name if not specified
    if [[ -z "$IMAGE_FILE" ]]; then
        IMAGE_FILE="${RELEASE}-server-cloudimg-${ARCH}.img"
    fi
    
    download_and_extract_image
    resize_image
    mount_image
    
    info "Setup complete!"
    info "Ubuntu image mounted at: $MOUNT_POINT"
}

main "$@"