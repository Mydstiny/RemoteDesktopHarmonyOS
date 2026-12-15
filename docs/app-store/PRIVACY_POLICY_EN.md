# RemoteDesktop Privacy Policy

Last updated: 2026-12-13
Effective version: 1.3.4 open-source free edition.

This Privacy Policy applies to the open-source free edition of the HarmonyOS NEXT application "RemoteDesktop". RemoteDesktop establishes RDP, RustDesk, SSH, VNC, and Moonlight connections between your device and the remote hosts you configure, and provides host management, HUAWEI ID cloud sync, Key Vault, TOTP authenticator, and local security protection. It offers no in-app purchases and contains no AI features.

## 1. Information We Collect and Process

RemoteDesktop processes data only to the extent strictly necessary to provide its features:

1. **Account Information**: HUAWEI ID UnionID, nickname, and avatar, used for account sign-in and cross-device sync.
2. **Host Configurations**: Host name, IP address or domain, port, protocol type, group, display configuration, RustDesk relay configuration, SSH proxy and jump host settings, and Wake-on-LAN settings.
3. **Sensitive Credentials**: Remote host passwords, SSH private keys, TOTP secrets, and RustDesk relay account passwords.
4. **App Preferences**: Theme, accent color, wallpaper, terminal font size, and RDP/RustDesk quality and control mode settings.
5. **Permission-Related Data**: Live camera frames are used solely to scan TOTP QR codes and are never saved as photos or videos. Biometric authentication is handled by the system; the app only receives pass/fail results.

The app does not automatically upload remote desktop screens, SSH session contents, or command history to developer servers. When you actively capture screenshots, save files, or share diagnostics, the app processes the chosen content according to your action and asks for confirmation before sending. The app does not access contacts, SMS, call logs, installed app lists, IMEI, or device serial numbers, and never asks for payment passwords or bank card details.

## 2. How We Use Data

1. **Establish Remote Connections**: Initiate RDP, RustDesk, SSH, VNC, or Moonlight connections using your saved host configurations.
2. **Cloud Sync**: When signed in to HUAWEI ID with Cloud Sync enabled, sync core host configs, credentials you choose to sync, keys, TOTP items, RustDesk relays, VNC records, and shared settings via Huawei Cloud across devices on the same HUAWEI ID. Device-specific preferences (display, input, quality, control mode) are stored and prioritized locally; compatibility snapshots may remain in cloud records for legacy versions (1.0.7 / 1.0.8) without overwriting local active settings.
3. **Security Protection**: Protect sensitive data against unauthorized access using a Master Password, AES-256-GCM encryption, biometric verification, and TOTP privacy lock.
4. **Personalization**: Adapt the interface according to your theme, wallpaper, window size, and control preferences.

## 3. Permissions Explained

1. `ohos.permission.INTERNET`: Connect to your configured remote hosts, RustDesk relays, HUAWEI ID, and Huawei Cloud services.
2. `ohos.permission.GET_NETWORK_INFO`: Detect network availability and display connection/sync network status.
3. `ohos.permission.KEEP_BACKGROUND_RUNNING`: Maintain active data transfer, audio playback, or microphone capture (only while your enabled mic is actively streaming to a remote host) for sessions you start.
4. `ohos.permission.FILE_ACCESS_PERSIST`: Retain access authorization for SFTP local files/folders and RDP shared folders you explicitly pick via the system file picker across app or device restarts.
5. `ohos.permission.DISTRIBUTED_DATASYNC`: Never requested by the app. If you granted it earlier in system settings, Cloud Sync reads the system distributed account identifier to strengthen account binding checks.
6. `ohos.permission.CAMERA`: Requested only when you scan a TOTP QR code; no photos or videos are saved.
7. `ohos.permission.ACCESS_BIOMETRIC`: Used for system authentication only when you enable host lock or TOTP privacy protection; biometric templates never leave the system.
8. `ohos.permission.DETECT_GESTURE`: Used for Smart Grip detection and one-handed UI adaptation.
9. `ohos.permission.READ_PASTEBOARD`: Used for remote clipboard sync and explicit paste actions you enable.
10. `ohos.permission.GET_WIFI_INFO`: Used for LAN discovery/connection, Wake-on-LAN, and Wi-Fi status checks.
11. `ohos.permission.MICROPHONE`: Used for sending local microphone audio to your connected remote host (RDP microphone redirection / RustDesk Voice Intercom) when enabled; audio is streamed only to that remote host, never saved locally, and can be muted at any time.
12. `ohos.permission.VIBRATE`: Used for haptic feedback.

Denying camera, microphone, or biometric permissions does not affect core remote access.

## 4. Data Storage and Protection

When End-to-End Encryption is enabled and unlocked, protected sensitive fields (passwords, private keys, TOTP secrets) are encrypted using AES-256-GCM with a Data Encryption Key derived from your Master Password. The Master Password is never stored in plaintext, and the Data Encryption Key stays in memory only while unlocked (or hardware-wrapped locally if biometric unlock is enabled, never uploaded). If you forget your Master Password, we cannot recover encrypted data.

Cloud sync data is transmitted and stored via Huawei Cloud. When End-to-End Encryption is enabled, protected fields are encrypted locally before syncing; if disabled, credentials you explicitly choose to save and sync (including VNC credentials) may be stored and synced unencrypted after your explicit risk confirmation. Remote desktop video, audio, input, and session text travel between your device and your selected host, relay, or proxy and never pass through developer servers.

## 5. Third-Party Sharing

RemoteDesktop integrates no advertising SDKs, performs no ad profiling, and never sells personal information. Data is shared only as needed to deliver account, sync, or sharing features you choose:

- Official Huawei Kits and Huawei Cloud services (account, Cloud Sync, biometrics, encryption, asset storage).
- RustDesk relays, SSH proxies, and jump hosts configured by you, under their providers' own rules.

## 6. Your Rights

You can view, modify, or delete hosts, keys, TOTP entries, and relay configurations inside the app at any time. You can sign out of HUAWEI ID to stop Cloud Sync, disable or reset encryption in Settings (resetting clears encrypted fields — use with caution), and revoke camera, microphone, biometric, or distributed data permissions in HarmonyOS System Settings.

## 7. Minors' Protection

RemoteDesktop is not directed at minors. If a minor uses the app, it should be with the consent and supervision of a parent or legal guardian.

## 8. Policy Updates

We will notify you inside the app or in release notes if material changes occur to this Privacy Policy. Any data processing requiring authorization will be clearly explained with consent requested beforehand.

## 9. Contact Us

For privacy questions, feedback, or complaints, please contact:

Email: lijiong1219@petalmail.com
