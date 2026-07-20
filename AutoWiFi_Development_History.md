# AutoWiFi 2.0 開發紀錄

## 2.3.0

- 開發專案與正式 App 解耦；原始碼可放在任意位置，正式 App 固定安裝至 `/Applications/AutoWiFi.app`。
- 使用者設定移至 `~/Library/Application Support/AutoWiFi/Config.plist`，不再依賴開發專案路徑。
- 安裝時自動偵測 Wi-Fi hardware interface 與 network service；新使用者首次啟動會開啟 Profiles 設定。
- 新增 GitHub Release 封裝工具，產生包含預先建置 App、安裝器與原始碼且不含私人設定／ModuleCache 的 ZIP。

## 2.2.0

- 選單列加入「固定 IP 設定…」，可直接新增、編輯及刪除 SSID Profiles。
- App 在儲存前驗證 IPv4、重複 SSID 與 Portal URL；root helper 會再次驗證後才套用。
- 新增 Profile 自動使用 `AutoWiFi - <SSID>` 受管理網路位置；刪除時只清理由 AutoWiFi 建立的位置。

## 2.1.0

- `Config.plist` 改為多組 `Profiles`，每個 SSID 可設定獨立的固定 IP、網路位置、Router、DNS 與選用 Portal。
- 新增常駐 CoreWLAN watcher，在 SSID 或 Wi-Fi link 改變時立即要求 root helper 重新判斷。
- 移除 LaunchDaemon 每 10 秒輪詢；未列入 Profiles 的 SSID 一律切回 Automatic DHCP。

## 2.0.1 維護更新

- 開發專案與正式安裝位置整併為 `/Applications/自製應用程式/AutoWifi-2.0`，保留原始碼、安裝程式、README、Build 成品與編譯快取。
- 公司網路參數移至不納入 Git 的 `Config.plist`，並加入安全的公開設定範例、MIT License 與 Git 忽略規則。

## 2.0.1

- 狀態列選單改為立即展開，網路狀態改在背景執行並每 15 秒快取更新。
- 避免 `system_profiler` 阻塞主執行緒造成約 5 秒的點擊延遲。

## 2.0 變更

- 依 SSID 在公司固定 IP 與 `Automatic` 網路位置間自動切換。
- 修復 `Automatic` 誤設為固定 IP 的問題，改用 DHCP 與自動 DNS。
- 新增 root-owned、白名單式網路 helper 與 LaunchDaemon。
- Portal 帳密移至 macOS Keychain，原始碼與日誌不再保存明文。
- Portal 登入改為單例鎖與六次有界退避，錯誤日誌不保存完整伺服器回應。
- 選單列新增 SSID、位置、IP、Portal 狀態、DHCP、帳密管理與診斷。
- 日誌移至 `~/Library/Logs/AutoWiFi`，1 MB 自動輪替並保留三份。
- 安裝器會備份網路設定、封存舊日誌並提供可回復的解除安裝流程。
