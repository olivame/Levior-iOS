<div align="center">

# 悬锚 · Levior for iOS

**开源、免费、国内直连的现代 iOS 虚拟定位与轨迹巡航工具（iOS 16 – 26）**

[![License: AGPL-3.0-only](https://img.shields.io/badge/License-AGPL--3.0--only-2563EB)](./LICENSE)
[![Build TrollStore IPA](https://github.com/olivame/Levior-iOS/actions/workflows/build-ipa.yml/badge.svg)](https://github.com/olivame/Levior-iOS/actions/workflows/build-ipa.yml)
[![Platform](https://img.shields.io/badge/iOS-16.0%2B-0F172A)](#)

Android 版仓库：[olivame/Levior](https://github.com/olivame/Levior)

</div>

---

## 核心特性

- **双模式 `LocationInjector` 注入架构**：
  - **模式 A（巨魔 / 越狱直通，已就绪）**：动态桥接系统 `CLSimulationManager` 并内置 `com.apple.locationd.simulation` 等权限签名（`ldid`），无需电脑、无需 VPN 与配对文件，适用于 **TrollStore（≤ iOS 17.0）** 及 **Dopamine 越狱 + TrollStore Lite（≤ iOS 17.3.1）**。
  - **模式 B（iOS 17.4 ~ 26.x 免越狱本地隧道，Phase 2 接入中）**：预留配对文件导入与 `jkcoxson/idevice` + `LocalDevVPN` 隧道注入接口。
- **高透毛玻璃全屏工作台（适配 4.7 寸 SE3 与全面屏）**：
  - 针对 `375 × 667 pt` 小屏（iPhone SE2 / SE3）与现代全面屏分别优化控件密度，可折叠悬浮微摇杆绝不遮挡半屏视野。
- **4 套国内免代理直连底图 + 零偏移坐标桥接**：
  - 内置高德标准中文（`@2x` 高清栅格）、高德卫星影像+路网注记、极简浅色、腾讯暗夜深炭底图，以及可选天地图源；
  - 底层统一采用标准 **WGS-84** 坐标注入 `locationd`，并在渲染、长按、准星及国内搜索/路径规划层自动完成 **GCJ-02 ↔ WGS-84 ↔ BD-09** 双向无损纠偏。
- **免密搜索 + 先预览再落点 + 剪贴板短链识别**：
  - 开箱免密直接调用系统高德数据源（自动修正中国区 GCJ-02 偏移），也可在设置中填入个人免费高德 Web 服务 Key；
  - 支持识别高德、百度、腾讯、Apple 地图分享链接自动弹窗预览。
- **多途经点路线巡航、地图连续打点、真实海拔与 GPX 1.1**：
  - 支持 `起点 → 多途经点 → 终点` 道路规划（步行 / 骑行 / 驾车 / 自由折线）、地图连续打点、Open-Meteo DEM 真实地形高程跟随、标准 `.gpx` 轨迹导入导出与路线收藏库。
- **后台静音音频保活**：
  - 内存合成零振幅静音 PCM 循环并开启 `.mixWithOthers`，后台巡航不断联且不打断音乐或通话。

---

## 安装说明（TrollStore / 越狱设备）

1. 前往 [Releases](https://github.com/olivame/Levior-iOS/releases) 或 [GitHub Actions Artifacts](https://github.com/olivame/Levior-iOS/actions) 下载最新 `Levior-iOS-v*-TrollStore.ipa`。
2. 在 iPhone 上使用 **TrollStore** 或 **TrollStore Lite（Dopamine 越狱）** 打开并安装 `.ipa`。
3. 打开「悬锚」，在「设置 → 定位注入引擎」中可看到绿色的 **`CLSimulationManager 直通已就绪`** 状态。

---

## 云端自动构建（Windows 无 Mac 开发流）

本项目使用 [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`project.yml`）管理工程结构，无需在本地提交庞大的 `.pbxproj`：
- 推送 `main` 分支自动在 GitHub Actions (`macos-latest`) 编译 Release 包并使用 `ldid -SConfig/Levior.entitlements` 注入权限产物；
- 推送 `v*` 标签（如 `git tag v0.1.0 && git push origin v0.1.0`）自动创建 GitHub Release 并挂载 `.ipa` 安装包（支持应用内一键巨魔 URL Scheme 更新）。

---

## 开源许可

本项目采用 **GNU Affero General Public License v3.0 only (`AGPL-3.0-only`)** 协议开源，详见 [LICENSE](./LICENSE)、[CLA.md](./CLA.md) 与 [TRADEMARK.md](./TRADEMARK.md)。
