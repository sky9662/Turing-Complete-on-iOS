# Turing Complete on iOS / iPadOS

讓自己擁有的 **Turing Complete** 在 iPhone、iPad 上執行的非官方實驗性移植，**不需要啟用 JIT**。

## 如何執行？

以 ARM64 macOS 版遊戲為基礎，透過 macOS 相容層提供系統介面，並使用 Mesa／Metal 顯示畫面。電路運算產生的 ARM64 指令由 **VIXL 直譯器**處理，因此不需要 JIT。另提供可編輯的虛擬鍵盤／滑鼠按鈕、觸控板及 Steam Cloud 存檔同步。

## 如何取得遊戲？

本專案的公開下載**不包含遊戲檔案**，需要使用自己已購買 Turing Complete 的 Steam 帳號。

1. 從 [Releases](https://github.com/sky9662/macos-on-ios-build/releases) 下載並安裝小容量的 `TuringComplete-Setup.ipa`。
2. 在 App 內輸入自己的 Steam 帳號、密碼，依提示完成 Steam Guard 驗證，再從 Steam 下載遊戲。
3. App 在裝置內轉換遊戲並產出 IPA，再用自己的手機簽署工具安裝。

提供已測試版本 **2.1.334** 與最新版選項；最新版不保證相容。包含遊戲的 IPA 是使用者自行下載、在本機產生的檔案，不會隨本專案公開發布。

## Steam 帳號與隱私

**Steam 登入資料只在你的裝置與 Steam 官方服務之間傳輸，不經本專案或其他第三方登入代理伺服器。** 密碼不會儲存或寫入紀錄；保留登入所需的權杖存於本機 iOS Keychain。遊戲由 Steam 授權的內容伺服器下載，轉換也在裝置內完成。

## 目前狀態

已在 iPhone 實機驗證手機端轉換、遊戲啟動、兩個 Odd 關卡通關及關卡切換。仍為實驗版本：完整的新安裝流程、部分裝置的畫面方向、更多關卡、大型電路與跨裝置同步仍需測試，尚不保證所有裝置／版本完整相容。

## 原始碼與致謝

[安裝流程](interpreter/bootstrap/README.md) · [執行核心](interpreter/runtime/README.md) · [操作設定](interpreter/controls/README.md) · [Steam 整合](interpreter/controls/steam/README.md)

Includes work from BCD by thebcd69 (https://github.com/thebcd69/bcd-games).
觸控操作與 Steam 整合包含 BCD／Madeira 的開源成果，並使用 [macos-on-ios-public](https://github.com/zorrobyte/macos-on-ios-public)、Mesa 與 VIXL。各元件沿用其原授權與聲明；請參閱 [licenses](licenses/)、[控制元件授權](interpreter/controls/LICENSE-BCD.md) 與 [Steam 授權說明](interpreter/controls/steam/README.md)。
