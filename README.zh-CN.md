<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/bunrecord-light.svg">
  <img src="assets/bunrecord-dark.svg" width="310" alt="bunrecord">
</picture>

<h1><img src="assets/readme/zh-headline.svg" alt="一个为 Photoshop 做的绘画过程录制工具"></h1>

[English](README.md) · [简体中文](README.zh-CN.md)

我平时用 Photoshop 画画，想把一张图从草稿到完成的过程记录下来，但不太想把整个桌面也录进去。有时候录屏还会影响画画的流畅度，所以就做了这个小工具。

bunrecord 只记录画布。它会在画画的间隙保存一张图片，最后把这些图片导出成延时视频。如果正好还在落笔，就等一等再采集，不用为了凑帧数打断画画。

**1.0** · macOS · [MIT 开源协议](LICENSE)

**[下载 bunrecord 1.0 macOS 首次安装测试包（ZIP）](https://raw.githubusercontent.com/lidbun/bunrecord/main/downloads/bunrecord-1.0-macOS-test.zip)**

现在可以下载试用了。录制程序已经在我自己的 Mac 和 Photoshop 2025 上跑通，但这一整套首次安装流程还没有在另一台 Mac 上测试过。

<h2><img src="assets/readme/zh-features.svg" alt="功能"></h2>

- 只记录画布，不录制 Photoshop 工具栏、桌面和光标；缩放画布也不会改变录制画面。
- 可以自行设置采样间隔，尽量在停笔时采集。
- 10 秒无操作自动暂停，继续画画时自动恢复。
- 图片以 JPEG 保存在本地，可以导出为 MP4。
- 支持英文和简体中文界面。

<h2><img src="assets/readme/zh-requirements.svg" alt="安装前请先确认"></h2>

- **目前只支持 macOS。** 软件使用 Swift、AppKit 及 macOS 专用接口，最低构建目标为 macOS 12。
- 我在自己的 Mac 上使用 Photoshop 2025（26.5.0）和已安装的 Bridge 测试过，其他电脑和 Photoshop 版本还没有验证。
- **暂不支持 Windows 和 Linux。** 这两个平台的用户如果希望运行它，需要自行移植 macOS 专用代码，并在兼容的 Photoshop 环境下编译；当前源码不能直接在 Windows 或 Linux 上编译运行。

<h2><img src="assets/readme/zh-installation.svg" alt="安装方法"></h2>

### 首次安装测试包（下载 ZIP）

下载上面的测试包，解压到任意位置。保存文件，完全退出 Photoshop 和 bunrecord。

1. 打开终端（Terminal），输入 `bash` 并加一个空格，先不要按回车。
2. 从 Finder 的解压文件夹里，把 `Install.command` 拖进终端，系统会自动填入完整路径。
3. 按回车开始安装。

例如，如果你解压到了 Downloads，也可以直接输入：

```bash
bash ~/Downloads/bunrecord-1.0/Install.command
```

Downloads 只是示例，不限制解压位置。请保持解压文件夹内的文件结构不变。不管解压到哪里，软件都会安装到 `~/Applications/bunrecord.app`。

脚本会在你的 Mac 上本地编译，并在需要时通过 Adobe 官方 UPIA 安装包内的 CCX 候选插件。如果缺少 Apple Command Line Tools，请先运行 `xcode-select --install`。首次安装时 Adobe 可能需要自己的安装工具或账号验证，请按照官方流程处理，不要绕过安全检查。目前尚未在一台全新的 Mac 上验证该安装器和 CCX。完整步骤（包括首次 Bridge 连接）见 ZIP 内的中英双语说明。

### 备选方法：从仓库源码编译

如果你希望自己编译软件，并通过 Adobe 的开发工具加载 Bridge，可以按以下步骤操作。

1. 在仓库页面选择 Code → Download ZIP，解压后在终端进入项目目录。如果还没有 Apple Command Line Tools，先运行：

   ```bash
   xcode-select --install
   ```

2. 编译软件：

   ```bash
   bash Build.command
   ```

   编译和自测成功后，软件会出现在 `dist/bunrecord.app`。这一步不会安装或替换 Photoshop 插件。

3. 使用 Adobe UXP Developer Tool 加载 `plugin/manifest.json`。如需将插件打包为 CCX，可以参考 [Adobe 官方打包说明](https://developer.adobe.com/photoshop/uxp/guides/distribution/packaging-your-plugin/)。首次安装时可能需要 Adobe 的开发工具或账户，但 bunrecord 本身不会把录制内容上传到 Creative Cloud。
4. 在 Photoshop 打开已经保存在本地的 PSD 或 PSB，找到 **Plugins → bunrecord Bridge → Connect to bunrecord**。弹出文件夹窗口后按 Command-Shift-G，输入：

   ```text
   ~/Library/Application Support/bunrecord/bridge-v1
   ```

5. 打开 `dist/bunrecord.app`，选择一个录制项目文件夹，先点击 **Capture frame（立即采样）**，确认图片能够正常保存。

### 之前已安装兼容的 bunrecord Bridge

完全退出 Photoshop 和 bunrecord，在项目目录运行：

```bash
bash Install.command
```

这是旧安装的升级脚本，会检查 Bridge、重新编译并备份旧版本。第一次安装请不要用这个脚本，也不要同时加载两个 Bridge。

<h2><img src="assets/readme/zh-usage.svg" alt="开始录制"></h2>

建议先拿一张不重要的 PSD 试一下。我会从以下设置开始：

| 设置 | 建议值 |
| --- | --- |
| Interval（采样间隔） | 30–60 秒 |
| Long edge（图片长边） | 1280 px |
| FPS（视频帧率） | 24 |
| Auto-pause after 10s（自动暂停） | 开启 |

每张画最好使用单独的项目文件夹。点击开始录制后，切回 Photoshop 正常画画就好。画完暂停录制，导出 MP4，原始 JPEG 图片也会保留。

采样间隔不代表到了那个时间就一定要截图。软件会等待约两秒的操作间隙，如果你又开始画了，有可能跳过这次采集。对我来说，少拍几张比笔刷卡一下更值得。

<h2><img src="assets/readme/zh-privacy.svg" alt="性能和隐私"></h2>

插件通过 Photoshop 的 Imaging API 读取画布像素，不需要复制、关闭或保存 PSD，也不合并图层或切换文档窗口。图片编码和写入文件由独立的软件在后台完成。

不过读取像素还是要占用 Photoshop 的一些资源。我没法保证所有画布都完全不卡，尤其是图层很多的大文件，或者不同的数位板驱动。

软件只查看系统的操作时间和鼠标按键状态，用来判断是否正在画画。不记录键盘内容、光标坐标或笔压，也不会发送网络请求。

如果你在其他配置上试用了 bunrecord，欢迎到 [Issues](https://github.com/lidbun/bunrecord/issues) 告诉我你的 macOS、Photoshop 版本和遇到的问题。请不要上传自己的私密画稿或个人文件路径。

<h2><img src="assets/readme/zh-license.svg" alt="开源许可"></h2>

本项目使用 [MIT 开源协议](LICENSE)，字标使用 Space Grotesk Regular（[字体许可](assets/TYPEFACE-LICENSE.txt)）。

[更新记录](CHANGELOG.md) · [软件源码](source/) · [插件源码](plugin/)

由 [lidbun](https://github.com/lidbun) 独立制作，非 Adobe 官方产品。
