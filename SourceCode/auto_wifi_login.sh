#!/bin/bash
set -u

PATH=/usr/bin:/bin:/usr/sbin:/sbin

APP_PATH="/Applications/AutoWiFi.app"
CONFIG_FILE="${AUTOWIFI_CONFIG:-$HOME/Library/Application Support/AutoWiFi/Config.plist}"
APP_BIN="$APP_PATH/Contents/MacOS/AutoWiFi"
NETWORK_HELPER="/Library/PrivilegedHelperTools/com.kenny.autowifi-network"
REQUEST_DIR="/Library/Application Support/AutoWiFi/Requests"
REQUEST_FILE="$REQUEST_DIR/action"
LOG_DIR="$HOME/Library/Logs/AutoWiFi"
LOG_FILE="$LOG_DIR/AutoWiFi.log"

config_value() {
    /usr/bin/plutil -extract "$1" raw "$CONFIG_FILE" 2>/dev/null
}

if [ ! -r "$CONFIG_FILE" ]; then
    /bin/echo "Missing AutoWiFi configuration: $CONFIG_FILE" >&2
    exit 78
fi

COMPANY_SSID=$(config_value Profiles.0.SSID) || COMPANY_SSID=""
WIFI_INTERFACE=$(config_value WiFiInterface) || exit 78
WIFI_SERVICE=$(config_value WiFiService) || exit 78
PORTAL_CONTROLLER_URL=$(config_value Profiles.0.PortalControllerURL) || PORTAL_CONTROLLER_URL=""

mkdir -p "$LOG_DIR"

rotate_log() {
    local size=0
    [ -f "$LOG_FILE" ] || return 0
    size=$(/usr/bin/stat -f '%z' "$LOG_FILE" 2>/dev/null || echo 0)
    [ "$size" -lt 1048576 ] && return 0
    [ -f "$LOG_FILE.2" ] && mv -f "$LOG_FILE.2" "$LOG_FILE.3"
    [ -f "$LOG_FILE.1" ] && mv -f "$LOG_FILE.1" "$LOG_FILE.2"
    mv -f "$LOG_FILE" "$LOG_FILE.1"
}

log() {
    rotate_log
    /usr/bin/printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG_FILE"
}

notify() {
    local message="$1"
    /usr/bin/osascript -e "display notification \"${message//\"/\\\"}\" with title \"AutoWiFi\"" >/dev/null 2>&1 || true
}

request_network_mode() {
    local mode="$1"
    case "$mode" in company|dhcp) ;; *) return 64 ;; esac
    [ -d "$REQUEST_DIR" ] || {
        log "Network request directory is unavailable"
        return 69
    }
    /usr/bin/printf '%s\n' "$mode" > "$REQUEST_FILE"
    log "Requested network mode: $mode"
}

connect_company() {
    [ -n "$COMPANY_SSID" ] || {
        notify "尚未設定固定 IP Wi-Fi"
        return 78
    }
    log "Connecting to company Wi-Fi: $COMPANY_SSID"
    /usr/sbin/networksetup -setairportnetwork "$WIFI_INTERFACE" "$COMPANY_SSID" >/dev/null 2>&1 || {
        log "Unable to associate with $COMPANY_SSID"
        notify "無法連接公司 Wi‑Fi"
        return 1
    }
    request_network_mode company
    notify "已連接公司 Wi‑Fi，正在套用固定 IP"
}

diagnose() {
    /bin/echo "AutoWiFi diagnosis"
    /bin/echo "=================="
    if [ -x "$NETWORK_HELPER" ]; then
        "$NETWORK_HELPER" status
    else
        /bin/echo "network_helper=missing"
    fi
    /bin/echo "dns_servers=$(/usr/sbin/networksetup -getdnsservers "$WIFI_SERVICE" 2>/dev/null | /usr/bin/paste -sd ',' -)"
    if /usr/bin/curl -s --connect-timeout 3 http://captive.apple.com/hotspot-detect.html | /usr/bin/grep -qi Success; then
        /bin/echo "internet=reachable"
    else
        /bin/echo "internet=unreachable_or_captive"
    fi
    if [ -n "$PORTAL_CONTROLLER_URL" ] && /usr/bin/curl -k -s --connect-timeout 3 -o /dev/null "$PORTAL_CONTROLLER_URL"; then
        /bin/echo "controller=reachable"
    else
        /bin/echo "controller=unreachable"
    fi
}

case "${1:-connect}" in
    connect) connect_company ;;
    company) request_network_mode company ;;
    dhcp) request_network_mode dhcp; notify "正在切換為 DHCP" ;;
    auto) "$APP_BIN" --auto ;;
    login|fill) "$APP_BIN" --login ;;
    credentials) /usr/bin/open -n "$APP_PATH" --args --credentials ;;
    diagnose) diagnose ;;
    status) "$NETWORK_HELPER" status ;;
    *)
        /bin/echo "Usage: $0 {connect|company|dhcp|auto|login|credentials|diagnose|status}" >&2
        exit 64
        ;;
esac
