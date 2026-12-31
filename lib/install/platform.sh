#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# lib/install/platform.sh
# PURPOSE: Platform and OS detection (macOS and Linux).
# SOURCED BY: install.sh — do not run directly.
# GLOBALS READ: (none)
# GLOBALS SET: PLATFORM, LINUX_DISTRO
# REQUIRES: uname
# -----------------------------------------------------------------------------

# Guard: this module must be sourced by install.sh, not run directly.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    echo "ERROR: This is a library module. Run install.sh instead." >&2
    exit 1
fi

# --- Platform Detection ---

detect_platform() {
    case "$(uname -s)" in
        Darwin) echo "macos" ;;
        Linux) echo "linux" ;;
        *) echo "Unsupported operating system. Use macOS or Linux." >&2; return 1 ;;
    esac
}

detect_linux_distro() {
    if [[ -f /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        echo "$ID"  # ubuntu, debian, fedora, centos, rhel, arch, etc.
    elif [[ -f /etc/redhat-release ]]; then
        echo "rhel"
    elif [[ -f /etc/debian_version ]]; then
        echo "debian"
    else
        echo "unknown"
    fi
}

# Stop before installing dependencies or changing a user profile.
PLATFORM=$(detect_platform) || exit 1
export LINUX_DISTRO=""
if [[ "$PLATFORM" == "linux" ]]; then
    LINUX_DISTRO=$(detect_linux_distro)
fi
