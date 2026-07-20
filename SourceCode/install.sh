#!/bin/bash
set -euo pipefail

PATH=/usr/bin:/bin:/usr/sbin:/sbin

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
BUILD_APP="$PROJECT_DIR/Build/AutoWiFi.app"
INSTALL_APP="/Applications/AutoWiFi.app"
LEGACY_APP="$PROJECT_DIR/AutoWiFi.app"
LEGACY_USER_SCRIPT="$PROJECT_DIR/auto_wifi_login.sh"
SYSTEM_ROOT="/Library/Application Support/AutoWiFi"
PROJECT_CONFIG="$PROJECT_DIR/Config.plist"
CONFIG_SOURCE=""
CONFIG_DEST="$SYSTEM_ROOT/Config.plist"
USER_SCRIPT_DEST="$SYSTEM_ROOT/auto_wifi_login.sh"
HELPER_DEST="/Library/PrivilegedHelperTools/com.kenny.autowifi-network"
DAEMON_DEST="/Library/LaunchDaemons/com.kenny.autowifi.network.plist"

config_value() {
    plutil -extract "$1" raw "$CONFIG_SOURCE" 2>/dev/null
}

profile_value() {
    config_value "Profiles.$1.$2"
}

profile_count() {
    local index=0
    while profile_value "$index" SSID >/dev/null 2>&1; do
        index=$((index + 1))
    done
    printf '%s' "$index"
}

load_config() {
    [ -r "$CONFIG_SOURCE" ] || {
        echo "找不到 $CONFIG_SOURCE；請先複製 Config.example.plist 並填入設定。" >&2
        return 78
    }
    plutil -lint "$CONFIG_SOURCE" >/dev/null || return 78

    DHCP_LOCATION=$(config_value DHCPLocation) || return 78
    WIFI_SERVICE=$(config_value WiFiService) || return 78
    config_value WiFiInterface >/dev/null || return 78
    PROFILE_COUNT=$(profile_count)
    local index previous ssid location previous_ssid previous_location key
    index=0
    while [ "$index" -lt "$PROFILE_COUNT" ]; do
        for key in SSID Location IPAddress SubnetMask Router DNSPrimary DNSSecondary; do
            profile_value "$index" "$key" >/dev/null || {
                echo "Profiles.$index 缺少 $key。" >&2
                return 78
            }
        done
        ssid=$(profile_value "$index" SSID)
        location=$(profile_value "$index" Location)
        [ -n "$ssid" ] && [ -n "$location" ] || return 78
        [ "$location" != "$DHCP_LOCATION" ] || {
            echo "固定 IP Profile 的 Location 不可與 DHCP Location 相同。" >&2
            return 78
        }
        previous=0
        while [ "$previous" -lt "$index" ]; do
            previous_ssid=$(profile_value "$previous" SSID)
            previous_location=$(profile_value "$previous" Location)
            if [ "$ssid" = "$previous_ssid" ] || [ "$location" = "$previous_location" ]; then
                echo "Profiles 不能有重複的 SSID 或 Location。" >&2
                return 78
            fi
            previous=$((previous + 1))
        done
        index=$((index + 1))
    done
}

require_root() {
    if [ "${EUID:-$(id -u)}" -ne 0 ]; then
        echo "請使用管理員權限執行：sudo '$0' $*" >&2
        exit 77
    fi
}

console_user() {
    stat -f '%Su' /dev/console
}

user_home() {
    local user="$1" home
    home=$(dscl . -read "/Users/$user" NFSHomeDirectory 2>/dev/null | awk '{print $2}')
    printf '%s' "${home:-/Users/$user}"
}

detect_wifi_interface() {
    networksetup -listallhardwareports 2>/dev/null \
        | awk '/Hardware Port: (Wi-Fi|AirPort)/ { getline; sub(/^Device: /, ""); print; exit }'
}

detect_wifi_service() {
    local interface="$1"
    networksetup -listnetworkserviceorder 2>/dev/null \
        | awk -v device="$interface" '
            /^\([0-9]+\) / { service=$0; sub(/^\([0-9]+\) /, "", service) }
            $0 ~ "Device: " device "[,)]" { print service; exit }
        '
}

generate_default_config() {
    local destination="$1" interface service
    interface=$(detect_wifi_interface)
    [ -n "$interface" ] || interface="en0"
    service=$(detect_wifi_service "$interface")
    [ -n "$service" ] || service="Wi-Fi"
    plutil -create xml1 "$destination"
    plutil -insert SetupCompleted -bool false "$destination"
    plutil -insert DHCPLocation -string Automatic "$destination"
    plutil -insert WiFiService -string "$service" "$destination"
    plutil -insert WiFiInterface -string "$interface" "$destination"
    plutil -insert Profiles -json '[]' "$destination"
}

location_exists() {
    networksetup -listlocations | grep -Fxq "$1"
}

backup_existing() {
    local backup_dir="$1"
    mkdir -p "$backup_dir"
    chmod 700 "$backup_dir"

    cp /Library/Preferences/SystemConfiguration/preferences.plist "$backup_dir/preferences.plist"
    chmod 600 "$backup_dir/preferences.plist"
    networksetup -getcurrentlocation > "$backup_dir/original-location.txt"
    networksetup -getinfo "$WIFI_SERVICE" > "$backup_dir/original-wifi-info.txt"
    networksetup -getdnsservers "$WIFI_SERVICE" > "$backup_dir/original-dns.txt"

    if [ -f "$CONFIG_DEST" ]; then
        cp "$CONFIG_DEST" "$backup_dir/Config.plist"
        chmod 600 "$backup_dir/Config.plist"
    fi

    if [ -f "$USER_SCRIPT_DEST" ]; then
        sed -E 's/^(USERNAME|PASSWORD)=.*/\1="<redacted>"/' \
            "$USER_SCRIPT_DEST" > "$backup_dir/auto_wifi_login.redacted.sh"
        chmod 600 "$backup_dir/auto_wifi_login.redacted.sh"
    fi
    if [ -f "$HOME/Library/LaunchAgents/com.user.autowifilogin.plist" ]; then
        cp "$HOME/Library/LaunchAgents/com.user.autowifilogin.plist" "$backup_dir/"
    fi
}

configure_locations() {
    local original_location="$1" index=0 location ip mask router dns_primary dns_secondary
    location_exists "$DHCP_LOCATION" || networksetup -createlocation "$DHCP_LOCATION" populate

    while [ "$index" -lt "$PROFILE_COUNT" ]; do
        location=$(profile_value "$index" Location)
        ip=$(profile_value "$index" IPAddress)
        mask=$(profile_value "$index" SubnetMask)
        router=$(profile_value "$index" Router)
        dns_primary=$(profile_value "$index" DNSPrimary)
        dns_secondary=$(profile_value "$index" DNSSecondary)
        location_exists "$location" || networksetup -createlocation "$location" populate
        networksetup -switchtolocation "$location"
        networksetup -setmanual "$WIFI_SERVICE" "$ip" "$mask" "$router"
        if [ -n "$dns_secondary" ]; then
            networksetup -setdnsservers "$WIFI_SERVICE" "$dns_primary" "$dns_secondary"
        else
            networksetup -setdnsservers "$WIFI_SERVICE" "$dns_primary"
        fi
        networksetup -setwebproxystate "$WIFI_SERVICE" off
        networksetup -setsecurewebproxystate "$WIFI_SERVICE" off
        networksetup -setsocksfirewallproxystate "$WIFI_SERVICE" off
        index=$((index + 1))
    done

    networksetup -switchtolocation "$DHCP_LOCATION"
    networksetup -setdhcp "$WIFI_SERVICE"
    networksetup -setdnsservers "$WIFI_SERVICE" Empty
    networksetup -setwebproxystate "$WIFI_SERVICE" off
    networksetup -setsecurewebproxystate "$WIFI_SERVICE" off
    networksetup -setsocksfirewallproxystate "$WIFI_SERVICE" off

    if location_exists "$original_location"; then
        networksetup -switchtolocation "$original_location"
    else
        networksetup -switchtolocation "$DHCP_LOCATION"
    fi
}

bootstrap_job() {
    local domain="$1" plist="$2" attempt
    for attempt in 1 2 3 4 5; do
        if launchctl bootstrap "$domain" "$plist"; then
            return 0
        fi
        sleep 2
    done
    echo "無法載入背景服務：$plist" >&2
    return 1
}

install_all() {
    require_root install
    [ -d "$BUILD_APP" ] || { echo "找不到 $BUILD_APP，請先執行 build_menu_app.sh" >&2; exit 66; }

    local user uid group home user_config timestamp backup_dir original_location
    user="${AUTOWIFI_USER:-$(console_user)}"
    [ "$user" != "root" ] || { echo "找不到登入中的一般使用者" >&2; exit 67; }
    uid=$(id -u "$user")
    group=$(id -gn "$user")
    home=$(user_home "$user")
    user_config="$home/Library/Application Support/AutoWiFi/Config.plist"
    mkdir -p "$home/Library/Application Support/AutoWiFi"
    if [ ! -f "$user_config" ]; then
        if [ -f "$PROJECT_CONFIG" ]; then
            install -o "$user" -g "$group" -m 600 "$PROJECT_CONFIG" "$user_config"
        else
            generate_default_config "$user_config"
            chown "$user:$group" "$user_config"
            chmod 600 "$user_config"
        fi
    fi
    CONFIG_SOURCE="$user_config"
    load_config
    timestamp=$(date '+%Y%m%d-%H%M%S')
    backup_dir="$SYSTEM_ROOT/Backups/$timestamp"
    original_location=$(networksetup -getcurrentlocation 2>/dev/null || echo "$DHCP_LOCATION")

    echo "[1/7] 備份現有 AutoWiFi 與網路設定"
    mkdir -p "$SYSTEM_ROOT/Backups" "$SYSTEM_ROOT/Requests" /Library/Logs/AutoWiFi
    chown root:wheel "$SYSTEM_ROOT" "$SYSTEM_ROOT/Backups" /Library/Logs/AutoWiFi
    chown root:admin "$SYSTEM_ROOT/Requests"
    chmod 755 "$SYSTEM_ROOT" "$SYSTEM_ROOT/Backups" /Library/Logs/AutoWiFi
    chmod 775 "$SYSTEM_ROOT/Requests"
    HOME="$home" backup_existing "$backup_dir"

    echo "[2/7] 停止舊版服務"
    launchctl bootout "gui/$uid/com.user.autowifilogin" 2>/dev/null || true
    launchctl bootout "gui/$uid/com.kenny.autowifi.login" 2>/dev/null || true
    launchctl bootout "gui/$uid/com.kenny.autowifi.menu" 2>/dev/null || true
    launchctl bootout system/com.kenny.autowifi.network 2>/dev/null || true
    pkill -x AutoWiFi 2>/dev/null || true

    mkdir -p "$home/Library/LaunchAgents" "$home/Library/Logs/AutoWiFi"
    if [ -f "$home/Library/LaunchAgents/com.user.autowifilogin.plist" ]; then
        mv "$home/Library/LaunchAgents/com.user.autowifilogin.plist" "$backup_dir/"
    fi

    echo "[3/7] 建立固定 IP Profiles 與 Automatic DHCP"
    configure_locations "$original_location"

    echo "[4/7] 安裝 root 網路切換元件"
    install -o root -g wheel -m 644 "$CONFIG_SOURCE" "$CONFIG_DEST"
    install -o root -g wheel -m 755 "$SCRIPT_DIR/autowifi-network" "$HELPER_DEST"
    install -o root -g wheel -m 644 "$SCRIPT_DIR/com.kenny.autowifi.network.plist" "$DAEMON_DEST"

    echo "[5/7] 安裝 AutoWiFi App 與使用者腳本"
    if [ -d "$INSTALL_APP" ]; then
        mv "$INSTALL_APP" "$backup_dir/AutoWiFi-previous.app"
    fi
    ditto "$BUILD_APP" "$INSTALL_APP"
    install -o root -g admin -m 755 "$SCRIPT_DIR/auto_wifi_login.sh" "$USER_SCRIPT_DEST"
    chown -R root:admin "$INSTALL_APP"
    chmod -R a+rX "$INSTALL_APP"

    echo "[6/7] 安裝並載入背景服務"
    install -o "$user" -g "$group" -m 644 "$SCRIPT_DIR/com.kenny.autowifi.login.plist" \
        "$home/Library/LaunchAgents/com.kenny.autowifi.login.plist"
    install -o "$user" -g "$group" -m 644 "$SCRIPT_DIR/com.kenny.autowifi.menu.plist" \
        "$home/Library/LaunchAgents/com.kenny.autowifi.menu.plist"
    chown -R "$user:$group" "$home/Library/Logs/AutoWiFi"

    bootstrap_job system "$DAEMON_DEST"
    bootstrap_job "gui/$uid" "$home/Library/LaunchAgents/com.kenny.autowifi.login.plist"
    bootstrap_job "gui/$uid" "$home/Library/LaunchAgents/com.kenny.autowifi.menu.plist"
    launchctl kickstart -k system/com.kenny.autowifi.network

    [ ! -d "$LEGACY_APP" ] || mv "$LEGACY_APP" "$backup_dir/AutoWiFi-project-runtime.app"
    [ ! -f "$LEGACY_USER_SCRIPT" ] || mv "$LEGACY_USER_SCRIPT" "$backup_dir/auto_wifi_login.project-runtime.sh"

    echo "[7/7] 驗證安裝"
    "$HELPER_DEST" status
    plutil -lint "$DAEMON_DEST" \
        "$home/Library/LaunchAgents/com.kenny.autowifi.login.plist" \
        "$home/Library/LaunchAgents/com.kenny.autowifi.menu.plist"

    echo
    echo "AutoWiFi 2.3.0 安裝完成。"
    echo "請從選單列 AutoWiFi →『設定／更新 Portal 帳密…』儲存更換後的新密碼。"
    echo "備份位置：$backup_dir"
}

uninstall_all() {
    require_root uninstall
    local user uid home
    user="${AUTOWIFI_USER:-$(console_user)}"
    uid=$(id -u "$user")
    home=$(user_home "$user")
    CONFIG_SOURCE="$home/Library/Application Support/AutoWiFi/Config.plist"
    load_config

    launchctl bootout "gui/$uid/com.kenny.autowifi.login" 2>/dev/null || true
    launchctl bootout "gui/$uid/com.kenny.autowifi.menu" 2>/dev/null || true
    launchctl bootout system/com.kenny.autowifi.network 2>/dev/null || true
    rm -f "$home/Library/LaunchAgents/com.kenny.autowifi.login.plist"
    rm -f "$home/Library/LaunchAgents/com.kenny.autowifi.menu.plist"
    rm -f "$DAEMON_DEST" "$HELPER_DEST"
    rm -rf "$INSTALL_APP"
    rm -f "$USER_SCRIPT_DEST"

    networksetup -switchtolocation "$DHCP_LOCATION"
    networksetup -setdhcp "$WIFI_SERVICE"
    networksetup -setdnsservers "$WIFI_SERVICE" Empty
    echo "AutoWiFi 2.0 已解除安裝；開發專案、Keychain 帳密與網路位置仍保留。"
}

case "${1:-}" in
    install) install_all ;;
    uninstall) uninstall_all ;;
    *) echo "Usage: $0 {install|uninstall}" >&2; exit 64 ;;
esac
