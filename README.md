# GPU Lantern

GPU Lantern 是一款原生 macOS 菜单栏远程 NVIDIA GPU 监控应用，基于开源 MIT 协议的 [NVBeacon v0.9.1](https://github.com/jaein4722/NVBeacon)（commit `4d4faf9984aae55701572b26bb31f920cecef55e`）重建，保留上游多服务器 SSH / `nvidia-smi` 监控、主机指标、进度读数、进程退出提醒与 GPU 空闲提醒等核心业务逻辑，同时重构菜单栏品牌资产、零间隙浮动面板与紧凑排版体验。

> 当前版本：**GPU Lantern 1.0.0 (build 1)** · 目标仓库：`JQBuilds/GPULantern` · Bundle ID：`com.jqbuilds.GPULantern`（QA 构建：`com.jqbuilds.GPULantern.qa`）· 架构：`arm64`

---

## 核心特性

- **紧凑高可读布局（`docs/CompactLayout.md`）**：
  - 概览与详情统一默认宽度 **372 pt**（可在 360–384 pt 间微调，窄屏自动夹紧）。
  - 保持 **13–14 pt** 正文与等宽数字读数；用单行紧凑摘要替代厚重摘要卡片；GPU 采用低高度分隔行（左侧 GPU 标识与空闲星标，右侧对齐的使用率/显存百分比与单条快速视觉进度条），点击行在同屏进入详情页查看完整长型号、双进度条、精确 MB 数值与完整计算进程列表。
  - 多台服务器与 4/8+ 张 GPU 在面板内平滑滚动，支持紧凑/标准行快速切换。
- **零间隙浮动面板与防漂移锚点**：
  - 使用无箭头的原生 borderless `NSPanel` 替代 `NSPopover`，窗口玻璃顶边与菜单栏底线 **0 pt 贴齐**（阴影落在 `panel.frame` 之外，不靠阴影或缝隙假装对齐）。
  - 使用真实菜单栏图标定位：右边有空间时从图标左缘向右下展开，空间不足则向左展开并让窗口右缘对齐图标右缘；在同屏切详情、返回、刷新、折展服务器、切换深浅模式、切换材质或状态栏锚点短暂丢失时保持 **0 pt 漂移**；显示器分辨率/排布真正变化时重新夹紧，兼容窄屏、非主屏与自动隐藏菜单栏。
- **原生 Liquid Glass / 毛玻璃可切换**：
  - 在 macOS 26+ 支持原生 `NSGlassEffectView`（Liquid Glass）与 `NSVisualEffectView`（毛玻璃）即时切换，并在系统开启“降低透明度”时优雅回退为语义不透明表面。
  - 玻璃与内容之间增加自适应稳定色调层（scrim），压低明亮窗口或浅色壁纸透出造成的发白与对比度波动，使面板在不同桌面背景前都保持稳定清晰。
- **应用内更新**：
  - 自动或手动检查官方 GitHub Releases 正式版本；发现新版本时弹出更新提示，并在“设置 → 通用 → 更新”中显示状态与操作。
  - 一键下载 macOS arm64 更新包，按发布页 `SHA256SUMS.txt` 校验 SHA-256，验证 Bundle ID、版本、arm64 可执行文件与代码签名后，替换应用并自动重新启动；下载、校验、解压、权限与安装失败都会给出明确原因与重试/手动下载指引。
- **主机与磁盘监控**：
  - 在主机信息中展示 CPU、内存/交换空间与网络速率；各挂载磁盘作为独立行常驻显示在主机信息下方，不随主机信息折叠而隐藏。
  - 每个磁盘行突出显示**可用空间**（如 `可用 0.4 TiB`），同时展示已用/总容量、使用百分比、进度条、设备与文件系统类型；容量按 MiB/GiB/TiB 自动选择单位。
  - 与 GPU 归属一致：当前 SSH 用户拥有的挂载点或包含其主目录的磁盘会以绿色“我的”标记高亮并始终展开；其他磁盘归入可折叠的“其他磁盘”分组，折叠状态按服务器记住。
- **统一几何黑白机架灯笼标志**：
  - 确定性矢量代码（`GPULanternBrandMark.swift` 与 `scripts/GenerateAppIcon.swift` 同源坐标）绘制原生 macOS 比例的极简圆角三层 GPU 机架轮廓，左侧以阶梯负载刻度条表现 GPU 负载、右侧以活跃/空闲圆点指示灯呼应 Lantern 意象；无文字、无渐变、无原 NVBeacon 图形。
  - `Resources/AppIcon.icns`、面板左上角标志与 16 pt 菜单栏模板图标（`isTemplate = true`）共用同一几何轮廓。
- **完整隔离与隐私安全**：
  - 独立 Bundle ID（`com.jqbuilds.GPULantern`）、独立 `UserDefaults` 键前缀（`gpulantern.*`）、独立钥匙串服务（`com.jqbuilds.GPULantern.ssh-password`）与独立历史目录，不读取或沿用原 NVBeacon 设置、钥匙串或 SSH 套接字。
  - 不在启动或离线演示中静默读取 `~/.ssh/config`；仅在用户主动点击设置中的载入按钮时读取。

---

## 环境要求

| 项目 | 要求 |
| --- | --- |
| 系统 | macOS 14 及以上（macOS 26+ 支持原生 Liquid Glass） |
| 架构 | Apple Silicon（`arm64`） |
| 工具链 | Apple Swift 6.2+（Command Line Tools 或 Xcode） |
| 外部依赖 | 无第三方运行时依赖（仅依赖本地 `Shared/NVBeaconCore` 与系统框架） |

---

## 构建、测试与离线演示

在仓库根目录执行：

```sh
# 1. Debug / Release 构建
./scripts/build.sh
./scripts/build.sh release

# 2. 运行全部单元测试与回归测试（含 Shared/NVBeaconCore 与 GPULanternTests）
./scripts/test.sh

# 3. 确定性重建几何黑白 AppIcon.icns
swift scripts/GenerateAppIcon.swift Resources/AppIcon.icns

# 4. 直接启动纯离线合成数据的独立真实 NSPanel 演示（不读取 SSH、钥匙串或网络）
./scripts/run_panel_demo.sh --interactive

# 5. 运行自动化真实 NSPanel 几何审计（记录 y/maxY、宽度、driftCount，并可选仅输出自身窗口 PNG）
./scripts/run_panel_demo.sh --scripted-audit \
  --width 372 --gpus 8 --language zh --appearance dark --material liquid \
  --metrics-json /tmp/gpulantern-audit.json \
  --capture-dir /tmp/gpulantern-captures
```

---

## Release 打包（macOS arm64）

```sh
./scripts/package.sh
```

可选参数：
- `./scripts/package.sh --regenerate-icon`：打包前先重建 `Resources/AppIcon.icns`。
- `./scripts/package.sh --qa`：以独立 QA Bundle ID（`com.jqbuilds.GPULantern.qa`）打包 QA 测试包。

打包产物输出在 `dist/`（已被 `.gitignore` 忽略）：

- `dist/GPULantern.app`
- `dist/GPULantern-1.0.0-macOS-arm64.dmg`
- `dist/GPULantern-1.0.0-macOS-arm64.zip`
- `dist/SHA256SUMS.txt`

验证 SHA-256 校验和：

```sh
(cd dist && shasum -a 256 -c SHA256SUMS.txt)
```

### 发布新版本

先更新 `CHANGELOG.md` 并提交所有改动，然后执行：

```sh
./scripts/release.sh 1.1.0 --notes-file /path/to/release-notes.md
```

脚本会校验工作区干净、当前在 `main` 分支且版本号大于当前版本，自动递增 `Resources/Info.plist` 的版本与构建号、重新打包并核对校验和、提交并创建 `v<version>` 标签，确认后推送 `main` 与标签，并通过 `gh release create` 上传 DMG、ZIP 与 `SHA256SUMS.txt`。已有应用内更新功能的用户随后即可检测并安装该版本；`1.0.0` 用户需要先手动安装一次带应用内更新功能的版本。

---

## 更新检查、应用内安装与未公证预览包说明（诚实声明）

- **仅检查官方 GitHub Releases**：更新检查仅请求白名单 HTTPS 域名（`api.github.com` / `github.com`）上的 `JQBuilds/GPULantern` 正式发布，自动跳过 draft 与 prerelease，并正确处理“尚未发布正式版本（HTTP 404）”与“发布不含可安装 macOS arm64 二进制包”的情况。
- **应用内更新校验流程**：下载前要求发布页包含 `SHA256SUMS.txt`；下载后校验 SHA-256、解压更新包、验证 Bundle ID / 版本 / arm64 架构 / 代码签名，再通过退出后运行的辅助脚本原子替换应用并重新打开。任一步骤失败都会保留当前版本、显示失败原因，并提供重试或前往 GitHub Releases 手动下载。
- **未签名/未公证预览包策略**：当前构建默认使用本机 **ad-hoc 签名（`-`）**，未持有 Apple Developer ID 证书，也未经 Apple 公证（Notarization）。
  - 应用内下载由应用自身通过 HTTPS 完成，不经过浏览器，因此通常不会附加 `com.apple.quarantine`；项目脚本与代码**不会**主动清除隔离属性，也**不会**关闭或绕过 macOS Gatekeeper。
  - 若 macOS 因未公证而阻止重新打开，或应用位于不可写/App Translocation 位置，应用会提示失败原因；请将 GPU Lantern 移到“应用程序”目录，或前往 GitHub Releases 手动下载并核对 `SHA256SUMS.txt`。其他 Mac 首次手动打开时触发 Gatekeeper 提示仍属于预期安全行为。

---

## 许可与上游署名

本项目保留上游 MIT 许可证（详见 [LICENSE](LICENSE)）：

- 上游项目：[jaein4722/NVBeacon](https://github.com/jaein4722/NVBeacon) `v0.9.1`（`4d4faf9984aae55701572b26bb31f920cecef55e`）
- 原作者版权：`Copyright (c) 2026 Lee Jaein`
- 衍生品牌与重建：`GPU Lantern`（`JQBuilds/GPULantern`）
