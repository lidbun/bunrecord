# bunrecord 0.6 beta · by lidbun

[English](README.md) · [简体中文](README.zh-CN.md)

Photoshop 2025 / macOS 本地绘画延时录制工具。只保留定时采样 Interval，优先保证绘画体验，不追求精准时间点或每笔一帧。作者已经在 Photoshop 26.5.0 上确认既有 Bridge 的 0.6 升级可运行；其他电脑和首次安装尚未验证。

## 采样行为

- Interval（秒）是目标采样间隔。默认 60 秒；不是固定时间点强制截图。
- 自动采样仅在 Photoshop 位于前台且最近约 2 秒没有检测到鼠标/数位笔按压、拖动、滚轮或键盘操作时开始。开始录制后的基准帧也等待该条件。
- 如果正在画画、正在使用工具或已有采样处理，则推迟，只有一项待处理采样；不在忙完之后批量补帧。如果请求发出后检测到重新操作或切换应用，则取消尚未完成的交换请求。短有效期以及 Bridge 的短 modal 等待进一步减少迟来的采样。
- Auto-pause after 10s 开启时，仅累计绘画活动及随后短暂的活动窗口；超过约 10 秒无操作自动暂停，继续绘画自动恢复。需要时在停笔后采集最后一帧。关闭此选项时仍保留停笔保护，不保证持续绘画时按固定周期采样。
- 保留深色磨砂界面、英文/简体中文、Long edge、FPS、Capture frame、项目续录、MP4 导出。
- UXP Imaging API 直接读取合成画布；不复制、关闭、保存或修改 PSD，不合并图层，不采用旧版会切换窗口的脚本采集方法。JPEG 编码和写盘在独立 App 后台执行。

## 首次安装（开发者源码预览）

1. 如未安装 Apple Command Line Tools，运行 `xcode-select --install`。
2. 在仓库目录执行 `bash Build.command`，脚本会本地编译并自测，生成 `dist/bunrecord.app` 与专用 Bridge 目录，不安装 Photoshop 插件，不覆盖已有 App。
3. 使用 Adobe 官方 UXP Developer Tool 加载 `plugin/manifest.json`，或按[官方 CCX 打包指南](https://developer.adobe.com/photoshop/uxp/guides/distribution/packaging-your-plugin/)创建分发包。首次安装/开发工具可能需要 Adobe 软件或账户；本地录制无 Creative Cloud 网络依赖。不要绕过安装与许可检查。
4. 在 Photoshop 的 Plugins → bunrecord Bridge → Connect to bunrecord 中选择 `~/Library/Application Support/bunrecord/bridge-v1`。
5. 打开 `dist/bunrecord.app`，选择测试 PSD 和项目文件夹，先点击 Capture frame。不要同时加载开发版和旧的已安装 Bridge。

目前还没有经过实机验证的全新一键安装包，此流程是开发者源码预览。

## 安装（已有 bunrecord 0.4 或 0.5）

1. 保存 Photoshop 文件，使用 Command-Q 完全退出 Photoshop 和 bunrecord。
2. 解压 ZIP 到 Downloads，在 Terminal 运行：
   ```bash
   bash ~/Downloads/bunrecord-0.6/Install.command
   ```
3. 安装器验证 Bridge 源码版本，先本机编译、自测并签名，再备份旧 App 和 Bridge 源码并升级。已录制项目不变。**不启动或安装 Creative Cloud，不使用 UPIA，不重新注册插件。** 不更改软件授权或系统安全设置。
4. 打开 Photoshop 2025 与 bunrecord。已有 bridge-v1 文件夹的授权保留；若未连接，才在 Plugins → bunrecord Bridge → Connect to bunrecord 选择：
   ```
   ~/Library/Application Support/bunrecord/bridge-v1
   ```

## 测试

先打开一张测试 PSD/PSB，选择空项目目录，点击 Capture frame 检查帧数与画面。建议先使用 Interval 30 或 60 秒、Long edge 1280 px、FPS 24、开启 Auto-pause after 10s。测试连续画线、停笔两秒、继续绘画、停笔十秒和恢复；帧数可能少于固定时间采样，但绘画优先。若仍卡顿，请发来具体操作、采集尺寸及 Connection status；不要在重要画稿上首次测试。

## 限制

- Adobe Photoshop 26.5 的 getPixels 在实际插件调用中要求 modal scope。已缩短进入 scope 的等待，并尽可能在无操作时采集，但无法保证一旦已开始的读取能马上中断，也不能保证完全零卡顿。大型分层 PSD 或特殊驱动可能仍有延迟。
- 只使用系统聚合输入时间和鼠标按钮状态，不安装全局事件监听器，不读取坐标、笔压力或键盘内容。数位笔驱动是否完整暴露这些状态，需要真机验证。指针悬停移动本身不算绘画输入。
- 此开发环境没有 macOS/Photoshop。Bridge 的 Node 模拟测试已通过，包括过期请求、延迟进入 modal、错误文档和无文件 I/O 的 modal；Swift App 会在用户 Mac 本地编译并执行自测，尚未实际验证新版在 Photoshop 的性能。
- 保持原有本地授权，使用 bridge-v1 交换文件；不发送网络请求。原始 JPEG 帧及导出 MP4 保存在用户指定的位置。
- 回退：退出两程序，旧 App 保存在 ~/Applications/bunrecord-backup-*.app，旧 Bridge 源码保存在 ~/Library/Application Support/bunrecord/plugin-backups/。不需要删除或移动项目。


## 项目状态

源码位于 source/ 与 plugin/，模拟测试位于 tests/，字标位于 assets/。旧 Bridge 保留原插件 ID 与版本，以维持此前的授权；仓库发行版本是 App 的版本。非 Adobe 官方产品。

## 开源许可

本项目采用 [MIT License](LICENSE)。字标使用 Space Grotesk Regular，字体许可见 [assets/TYPEFACE-LICENSE.txt](assets/TYPEFACE-LICENSE.txt)。
