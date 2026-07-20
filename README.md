# AutoWiFi 2.3.0

> macOS Wi-Fi 固定 IP／DHCP 自動切換工具<br>
> A macOS utility for automatic static-IP and DHCP switching

AutoWiFi 是一個 macOS 選單列工具，能將指定的 Wi-Fi SSID 對應至固定 IP 網路位置，其他 SSID 則自動使用 Automatic DHCP。程式透過 CoreWLAN 的 SSID／link 事件即時切換，而非定時輪詢；也能使用儲存在 macOS Keychain 的帳密登入 Aruba Captive Portal。

AutoWiFi is a macOS menu bar utility that maps configured Wi-Fi SSIDs to static-IP network locations and sends every other SSID to Automatic DHCP. It reacts to CoreWLAN SSID and link events instead of polling, and can sign in to an Aruba captive portal using credentials stored in macOS Keychain.

目前版本定位為 Developer Preview。<br>
The current release is considered a Developer Preview.

## 功能 / Features

- 多組 SSID／固定 IP Profiles<br>
  Multiple SSID-to-static-IP profiles
- 未設定的 SSID 自動切換至 Automatic DHCP<br>
  Automatic DHCP for unconfigured SSIDs
- CoreWLAN 事件驅動，不使用固定週期輪詢<br>
  Event-driven CoreWLAN monitoring without periodic polling
- 選單列直接新增、編輯及刪除固定 IP 設定<br>
  Add, edit, and delete static-IP profiles from the menu bar
- 使用 root helper 安全套用網路設定<br>
  Root helper with validated, allow-listed network operations
- Portal 帳密只儲存在 macOS Keychain<br>
  Portal credentials stored only in macOS Keychain

## 系統需求 / Requirements

- macOS，並提供 `networksetup` 命令<br>
  macOS with the `networksetup` command
- 安裝 root helper 與 LaunchDaemon 所需的管理員權限<br>
  Administrator access for installing the root helper and LaunchDaemon
- 只有自行編譯時才需要 Swift 工具鏈<br>
  A Swift toolchain is required only when building from source

## 設定 / Configuration

安裝程式會自動偵測 Mac 的 Wi-Fi hardware interface 與 network service。若沒有既有設定，安裝程式會建立預設設定檔，AutoWiFi 並會在首次啟動時開啟固定 IP 設定視窗。

The installer automatically detects the Mac's Wi-Fi hardware interface and network service. If no user configuration exists, it creates a default configuration and AutoWiFi opens the fixed-IP setup window on first launch.

執行時設定位於：

Runtime configuration is stored at:

```text
~/Library/Application Support/AutoWiFi/Config.plist
```

原始碼專案可選擇保留私人 `Config.plist` 以移轉開發者設定；該檔案會被 Git 忽略。Portal 帳號與密碼不應寫入 plist，請於安裝後從 AutoWiFi 選單輸入，帳密只會存入目前使用者的 macOS Keychain。

A source checkout may optionally contain a private `Config.plist` to migrate developer settings; Git intentionally ignores this file. Portal usernames and passwords must not be written to the plist. Enter them from the AutoWiFi menu after installation so they remain in the current user's macOS Keychain.

每個固定 IP Profile 包含 `SSID`、`Location`、`IPAddress`、`SubnetMask`、`Router`、`DNSPrimary`、`DNSSecondary`，以及可留空的 `PortalControllerURL`。未列入 Profiles 的 SSID 一律使用 `DHCPLocation`。

Each fixed-IP profile contains `SSID`, `Location`, `IPAddress`, `SubnetMask`, `Router`, `DNSPrimary`, `DNSSecondary`, and an optional `PortalControllerURL`. SSIDs not listed under `Profiles` always use `DHCPLocation`.

安裝後可從「固定 IP 設定…」新增、編輯或刪除 Profiles，不需要手動修改 plist。新 Profile 會取得 `AutoWiFi - <SSID>` 受管理網路位置；刪除時只會移除 AutoWiFi 建立的位置，不會自動刪除原本存在的自訂網路位置。

After installation, choose “固定 IP 設定…” to add, edit, or delete profiles without editing the plist manually. New profiles receive an `AutoWiFi - <SSID>` managed location. Deleting a profile removes only locations created by AutoWiFi; pre-existing custom locations are never deleted automatically.

## 從原始碼建置 / Build from Source

```bash
chmod +x SourceCode/*.sh SourceCode/autowifi-network
SourceCode/build_menu_app.sh
```

Build 成品與 Swift ModuleCache 會保留在本機 `Build/`，並由 Git 排除。

Build products and the Swift ModuleCache remain under the local `Build/` directory and are excluded from Git.

## 建立 Release / Create a Release Archive

建立不要求使用者具備 Swift 工具鏈的預先編譯 GitHub Release：

Create a prebuilt GitHub Release archive that does not require the recipient to have a Swift toolchain:

```bash
SourceCode/create_release.sh
```

產生的 `Release/AutoWiFi-<version>.zip` 包含編譯完成的 App、安裝器、原始碼、範例設定、README 與 License，不包含私人 `Config.plist` 或 ModuleCache。

The generated `Release/AutoWiFi-<version>.zip` contains the compiled app, installer, source, example configuration, README, and license, but never the private `Config.plist` or ModuleCache.

## 安裝 / Installation

原始碼專案可放在任意位置。安裝程式會將正式 App 部署至 `/Applications/AutoWiFi.app`，並保留開發原始碼與 Build 目錄。

The source checkout can live anywhere. The installer deploys the runtime app to `/Applications/AutoWiFi.app` while preserving the development source and Build directory.

```bash
sudo SourceCode/install.sh install
```

安裝後可從選單列選擇「設定／更新 Portal 帳密…」。<br>
After installation, choose “設定／更新 Portal 帳密…” from the menu bar.

## 指令 / Commands

```bash
'/Library/Application Support/AutoWiFi/auto_wifi_login.sh' status
'/Library/Application Support/AutoWiFi/auto_wifi_login.sh' connect
'/Library/Application Support/AutoWiFi/auto_wifi_login.sh' dhcp
'/Library/Application Support/AutoWiFi/auto_wifi_login.sh' login
'/Library/Application Support/AutoWiFi/auto_wifi_login.sh' diagnose
```

常駐使用者 watcher 監聽 CoreWLAN SSID／link 事件，經過 1.5 秒 debounce 後要求 root helper 重新判斷目前 SSID。root helper 只讀取安裝於系統位置的設定，且只接受 `reconcile`、`company`、`dhcp` 與 `status`。一般使用者可直接執行唯讀的 `status`，網路變更則由 root LaunchDaemon 處理。

The persistent user watcher listens for CoreWLAN SSID and link events, applies a 1.5-second debounce, and asks the root helper to reconcile the current SSID. The helper reads only the system-installed configuration and accepts only `reconcile`, `company`, `dhcp`, and `status`. Regular users may invoke the read-only `status` command directly; the root LaunchDaemon handles network changes.

## 安全與發行狀態 / Security and Distribution Status

- 公開原始碼與 Release 不包含私人網路設定或 Portal 帳密。<br>
  Public source and Release archives exclude private network settings and Portal credentials.
- 目前 App 使用 ad-hoc 簽章，尚未完成 Developer ID 與 Apple notarization。<br>
  The app currently uses an ad-hoc signature and is not yet Developer ID signed or Apple-notarized.
- root helper 目前使用傳統 LaunchDaemon；未來預計改用 `SMAppService` 與正式 IPC。<br>
  The root helper currently uses a legacy LaunchDaemon; migration to `SMAppService` and formal IPC is planned.

## 授權 / License

MIT
