#!/bin/bash

# DStack CVM Management Script
# Provides commands to check system requirements, create CVMs, and run CVMs

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
OS_IMAGE_NAME=dstack-nvidia-dev-0.5.4.1
OS_IMAGE_URL="http://zgo.kvin.wang:8080/images/$OS_IMAGE_NAME.tar.gz"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KEY_PROVIDER_DIR="$SCRIPT_DIR/key-provider"
SCRIPTS_DIR="$SCRIPT_DIR/scripts"
RUN_DIR="$SCRIPT_DIR/run"
VMS_DIR="$RUN_DIR/vms"
IMAGE_DIR="$RUN_DIR/images"
INIT_SCRIPT="$SCRIPTS_DIR/app/pre_launch_script.sh"

# Logging functions
log_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

log_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

log_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Function to check if command exists
command_exists() {
    command -v "$1" >/dev/null 2>&1
}

# Function to check if service is running
service_running() {
    systemctl is-active --quiet "$1" 2>/dev/null
}

# Function to check if docker container is running
container_running() {
    docker ps --format "table {{.Names}}" | grep -q "$1" 2>/dev/null
}

# Function to download and extract OS image
download_os_image() {
    local temp_file="/tmp/dstack-os-image-$$.tar.gz"
    
    # Check if images directory already exists and has content
    if [ -d "$IMAGE_DIR" ] && [ -n "$(find "$IMAGE_DIR/$OS_IMAGE_NAME/" -name "*.img" -o -name "metadata.json" 2>/dev/null)" ]; then
        log_info "OS image already exists in $IMAGE_DIR"
        return 0
    fi
    
    log_info "Downloading DStack OS image from $OS_IMAGE_URL"
    
    # Create images directory
    mkdir -p "$IMAGE_DIR"
    
    # Download the image
    if command_exists wget; then
        if wget -O "$temp_file" "$OS_IMAGE_URL"; then
            log_success "Downloaded OS image successfully"
        else
            log_error "Failed to download OS image with wget"
            return 1
        fi
    elif command_exists curl; then
        if curl -L -o "$temp_file" "$OS_IMAGE_URL"; then
            log_success "Downloaded OS image successfully"
        else
            log_error "Failed to download OS image with curl"
            return 1
        fi
    else
        log_error "Neither wget nor curl is available for downloading"
        return 1
    fi
    
    # Extract the image
    log_info "Extracting OS image to $IMAGE_DIR"
    if tar -xzf "$temp_file" -C "$IMAGE_DIR"; then
        log_success "OS image extracted successfully"
        rm -f "$temp_file"
    else
        log_error "Failed to extract OS image"
        rm -f "$temp_file"
        return 1
    fi
    
    return 0
}

# Check command - verify system requirements
check_requirements() {
    log_info "Checking system requirements for DStack CVM..."
    
    local all_good=true
    
    # Check Docker
    log_info "Checking Docker installation..."
    if command_exists docker; then
        log_success "Docker is installed: $(docker --version)"
        
        # Check if Docker daemon is running
        if docker info >/dev/null 2>&1; then
            log_success "Docker daemon is running"
        else
            log_error "Docker daemon is not running"
            all_good=false
        fi
        
        # Check Docker Compose
        if command_exists docker-compose || docker compose version >/dev/null 2>&1; then
            log_success "Docker Compose is available"
        else
            log_error "Docker Compose is not installed"
            all_good=false
        fi
    else
        log_error "Docker is not installed"
        all_good=false
    fi
    
    # Check QEMU
    log_info "Checking QEMU installation..."
    if command_exists qemu-system-x86_64; then
        log_success "QEMU is installed: $(qemu-system-x86_64 --version | head -n1)"
    else
        log_error "QEMU (qemu-system-x86_64) is not installed"
        all_good=false
    fi
    
    # Check KVM support
    log_info "Checking KVM support..."
    if [ -e /dev/kvm ]; then
        log_success "KVM device is available"
    else
        log_error "KVM device (/dev/kvm) is not available"
        all_good=false
    fi
    
    # Check Intel TDX support
    log_info "Checking Intel TDX support..."
    if grep -q "tdx" /proc/cpuinfo 2>/dev/null; then
        log_success "Intel TDX support detected in CPU"
    else
        log_warning "Intel TDX support not detected in CPU info"
    fi
    
    # Check SGX devices
    log_info "Checking SGX devices..."
    if [ -e /dev/sgx_enclave ] && [ -e /dev/sgx_provision ]; then
        log_success "SGX devices are available"
    else
        log_warning "SGX devices (/dev/sgx_enclave, /dev/sgx_provision) not found"
    fi
    
    # Check key-provider
    log_info "Checking key-provider status..."
    if [ -f "$KEY_PROVIDER_DIR/docker-compose.yaml" ]; then
        log_success "Key-provider configuration found"
        
        # Check if key-provider process is running
        if pgrep -f "gramine-sealing-key-provider" >/dev/null 2>&1; then
            log_success "Key-provider (gramine-sealing-key-provider) is running"
        else
            log_warning "Key-provider process not running. Use 'docker-compose up -d' in $KEY_PROVIDER_DIR"
        fi
    else
        log_error "Key-provider configuration not found at $KEY_PROVIDER_DIR"
        all_good=false
    fi
    
    # Check dstack-os-image
    log_info "Checking dstack-os-image..."
    if [ -d "$IMAGE_DIR" ] && [ -n "$(find "$IMAGE_DIR/$OS_IMAGE_NAME/" -name "*.img" -o -name "metadata.json" 2>/dev/null)" ]; then
        log_success "DStack OS images found in $IMAGE_DIR"
    else
        log_warning "DStack OS images not found in $IMAGE_DIR"
        log_info "You can download images or specify custom image path when creating CVMs"
    fi
    
    # Check Python dependencies
    log_info "Checking Python environment..."
    if command_exists python3; then
        log_success "Python3 is available"
        if [ -f "$SCRIPTS_DIR/dstack.py" ]; then
            log_success "DStack Python script found"
        else
            log_error "DStack Python script not found at $SCRIPTS_DIR/dstack.py"
            all_good=false
        fi
    else
        log_error "Python3 is not installed"
        all_good=false
    fi
    
    # Summary
    echo
    if [ "$all_good" = true ]; then
        log_success "All requirements are satisfied!"
    else
        log_error "Some requirements are missing. Please install missing components."
        return 1
    fi
}

# Create command - create new CVM using CLI arguments
new_cvm() {
    local cvm_name="$1"
    
    if [ -z "$cvm_name" ]; then
        echo "Usage: $0 new <cvm_name> [options]"
        echo "Options:"
        echo "  --vcpus <num>           Number of vCPUs (default: 4)"
        echo "  --memory <size>         Memory size, e.g. 4G, 8G (default: 4G)"
        echo "  --disk <size>           Disk size, e.g. 20G, 50G (default: 20G)"
        echo "  --gpu <devices>         GPU devices: 'all' or comma-separated list (default: none)"
        echo "  --port <mapping>        Port mapping: protocol:host_port:guest_port (can be used multiple times)"
        echo
        echo "Examples:"
        echo "  $0 new my-cvm --vcpus 8 --memory 16G --disk 50G"
        echo "  $0 new gpu-cvm --gpu all --vcpus 16 --memory 32G"
        echo "  $0 new web-cvm --port tcp:8080:80 --port tcp:8443:443"
        echo
        echo "Note: OS image will be automatically downloaded to $IMAGE_DIR if not present"
        return 1
    fi
    
    # Default values
    local vcpus="4"
    local memory="4G"
    local disk="20G"
    local gpu_args=""
    local port_args=""
    local image_path="$IMAGE_DIR/$OS_IMAGE_NAME"  # Path to specific OS image
    
    # Parse arguments
    shift
    while [[ $# -gt 0 ]]; do
        case $1 in
            --vcpus)
                vcpus="$2"
                shift 2
                ;;
            --memory)
                memory="$2"
                shift 2
                ;;
            --disk)
                disk="$2"
                shift 2
                ;;
            --gpu)
                local gpu_input="$2"
                if [ "$gpu_input" = "all" ]; then
                    gpu_args="--gpu all"
                else
                    # Parse comma-separated GPU list
                    IFS=',' read -ra GPUS <<< "$gpu_input"
                    for gpu in "${GPUS[@]}"; do
                        gpu_args="$gpu_args --gpu $(echo $gpu | xargs)"
                    done
                fi
                shift 2
                ;;
            --port)
                port_args="$port_args --port $2"
                shift 2
                ;;
            *)
                log_error "Unknown option: $1"
                return 1
                ;;
        esac
    done
    
    log_info "Creating new CVM: $cvm_name"
    
    # Check if CVM already exists
    if [ -d "$VMS_DIR/$cvm_name" ]; then
        log_error "CVM '$cvm_name' already exists at $VMS_DIR/$cvm_name"
        return 1
    fi
    
    # Download OS image if not present
    if ! download_os_image; then
        log_error "Failed to download OS image"
        return 1
    fi
    
    # Hardcoded values
    local compose_file="$SCRIPT_DIR/app/docker-compose.yml"
    local lkp_args="--local-key-provider"
    local numa_args=""  # pin_numa: false
    local hugepages_args=""  # hugepages: false
    
    # Validate required files/directories
    if [ ! -f "$compose_file" ]; then
        log_error "Docker Compose file not found: $compose_file"
        return 1
    fi
    
    # Display configuration
    log_info "Creating CVM with the following configuration:"
    echo "  Name: $cvm_name"
    echo "  Compose file: $compose_file"
    echo "  Image: $image_path"
    echo "  vCPUs: $vcpus"
    echo "  Memory: $memory"
    echo "  Disk: $disk"
    echo "  Local Key Provider: enabled"
    echo "  Pin NUMA: disabled"
    echo "  Hugepages: disabled"
    if [ -n "$gpu_args" ]; then
        echo "  GPU args: $gpu_args"
    fi
    if [ -n "$port_args" ]; then
        echo "  Port args: $port_args"
    fi
    echo
    
    # Ensure VMs directory exists
    mkdir -p "$VMS_DIR"
    
    # Build the command
    local cmd="python3 $SCRIPTS_DIR/dstack.py new '$compose_file' --init-script '$INIT_SCRIPT' --dir '$VMS_DIR/$cvm_name' --image '$image_path' --vcpus $vcpus --memory $memory --disk $disk $gpu_args $port_args $lkp_args $numa_args $hugepages_args"
    
    log_info "Executing: $cmd"
    
    # Execute the command
    if eval "$cmd"; then
        log_success "CVM '$cvm_name' created successfully at $VMS_DIR/$cvm_name"
    else
        log_error "Failed to create CVM '$cvm_name'"
        return 1
    fi
}

# Run command - run existing CVM
run_cvm() {
    local cvm_name="$1"
    local dry_run=""
    
    if [ -z "$cvm_name" ]; then
        echo "Usage: $0 run <cvm_name> [--dry-run]"
        return 1
    fi
    
    # Check for dry-run flag
    if [ "$2" = "--dry-run" ]; then
        dry_run="--dry-run"
        log_info "Running in dry-run mode"
    fi
    
    log_info "Running CVM: $cvm_name"
    
    # Check if CVM exists
    if [ ! -d "$VMS_DIR/$cvm_name" ]; then
        log_error "CVM '$cvm_name' not found at $VMS_DIR/$cvm_name"
        log_info "Available CVMs:"
        if [ -d "$VMS_DIR" ]; then
            ls -1 "$VMS_DIR" 2>/dev/null || echo "  No CVMs found"
        else
            echo "  No CVMs directory found"
        fi
        return 1
    fi
    
    # Check if manifest exists
    if [ ! -f "$VMS_DIR/$cvm_name/vm-manifest.json" ]; then
        log_error "VM manifest not found for CVM '$cvm_name'"
        return 1
    fi
    
    # Start key-provider if not running
    log_info "Ensuring key-provider is running..."
    if ! pgrep -f "gramine-sealing-key-provider" >/dev/null 2>&1; then
        log_info "Starting key-provider..."
        cd "$KEY_PROVIDER_DIR"
        docker-compose up -d
        sleep 3
        
        # Verify it started
        if pgrep -f "gramine-sealing-key-provider" >/dev/null 2>&1; then
            log_success "Key-provider started successfully"
        else
            log_warning "Key-provider may not have started properly"
        fi
    else
        log_success "Key-provider is already running"
    fi
    
    # Run the CVM
    log_info "Starting CVM '$cvm_name'..."
    cmd="python3 $SCRIPTS_DIR/dstack.py run '$VMS_DIR/$cvm_name' $dry_run"
    
    log_info "Executing: $cmd"
    
    if eval "$cmd"; then
        if [ -z "$dry_run" ]; then
            log_success "CVM '$cvm_name' started successfully"
        else
            log_success "Dry-run completed for CVM '$cvm_name'"
        fi
    else
        log_error "Failed to run CVM '$cvm_name'"
        return 1
    fi
}

# List available GPUs
list_gpus() {
    log_info "Available GPUs:"
    python3 "$SCRIPTS_DIR/dstack.py" lsgpu
}

# List available CVMs
list_cvms() {
    log_info "Available CVMs:"
    if [ -d "$VMS_DIR" ]; then
        for cvm_dir in "$VMS_DIR"/*; do
            if [ -d "$cvm_dir" ]; then
                cvm_name=$(basename "$cvm_dir")
                if [ -f "$cvm_dir/vm-manifest.json" ]; then
                    echo "  $cvm_name (configured)"
                else
                    echo "  $cvm_name (incomplete)"
                fi
            fi
        done
    else
        echo "  No CVMs directory found"
    fi
}

# Show help
show_help() {
    echo "DStack CVM Management Script"
    echo
    echo "Usage: $0 <command> [arguments]"
    echo
    echo "Commands:"
    echo "  check                     Check if required software is installed"
    echo "  download                  Download and extract the OS image"
    echo "  new <name> [options]      Create a new CVM with CLI options"
    echo "  run <name> [--dry-run]    Run the specified CVM"
    echo "  list                      List available CVMs"
    echo "  lsgpu                     List available GPUs"
    echo "  help                      Show this help message"
    echo
    echo "Create Options:"
    echo "  --vcpus <num>            Number of vCPUs (default: 4)"
    echo "  --memory <size>          Memory size, e.g. 4G, 8G (default: 4G)"
    echo "  --disk <size>            Disk size, e.g. 20G, 50G (default: 20G)"
    echo "  --gpu <devices>          GPU devices: 'all' or comma-separated list"
    echo "  --port <mapping>         Port mapping: protocol:host_port:guest_port"
    echo
    echo "Examples:"
    echo "  $0 check"
    echo "  $0 download"
    echo "  $0 new my-cvm"
    echo "  $0 new my-cvm --vcpus 8 --memory 16G --disk 50G"
    echo "  $0 new gpu-cvm --gpu all --vcpus 16 --memory 32G"
    echo "  $0 new web-cvm --port tcp:8080:80 --port tcp:8443:443"
    echo "  $0 run my-cvm"
    echo "  $0 run my-cvm --dry-run"
    echo "  $0 list"
    echo "  $0 lsgpu"
}

# Main script logic
case "$1" in
    "check")
        check_requirements
        ;;
    "download")
        log_info "Downloading OS image..."
        if download_os_image; then
            log_success "OS image download completed successfully"
        else
            log_error "Failed to download OS image"
            exit 1
        fi
        ;;
    "new")
        shift
        new_cvm "$@"
        ;;
    "run")
        run_cvm "$2" "$3"
        ;;
    "list")
        list_cvms
        ;;
    "lsgpu")
        list_gpus
        ;;
    "help"|"-h"|"--help")
        show_help
        ;;
    "")
        show_help
        ;;
    *)
        log_error "Unknown command: $1"
        echo
        show_help
        exit 1
        ;;
esac
