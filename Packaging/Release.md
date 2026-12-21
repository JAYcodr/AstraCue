# AstraCue macOS 发版

菜单栏右键可手动检查更新。默认启动 30 秒后检查，成功后间隔至少一天，失败后约半小时重试。自动检查只在菜单里提示，后台下载默认关闭。包暂存在内存中，安装前需要用户选择。跳过版本仅影响后台检查。只读位置或应用被系统隔离运行时提供 DMG 下载。

## 准备

在 Apple Silicon Mac 上准备 Xcode、Go、uv、Homebrew OpenSSL、gh 和 Wrangler。首次部署前确认 Cloudflare 子域为 hamelin-wj，Worker 名为 astracue-updates，GitHub 仓库为 JAYcodr/AstraCue。Worker 提供的安装包、内置数据、说明和清单均可公开读取。GitHub 沿用仓库可见性。

私钥固定在 `~/.config/astracue-release/ed25519.pem`，权限 600，须离线加密备份。客户端公钥在 `native/AstraCue/AppUpdate.swift`，与其他应用独立。丢失密钥后旧版无法验证新清单。应用使用 Ad Hoc 签名，未做 Apple 公证。

## 步骤

1. 在 `native/AstraCue/Info.plist` 同时递增显示版本与构建号。最低系统以主版本为单位。在 Packaging 下添加与显示版本同名的 .md 纯文本更新说明。
2. 从仓库根目录运行本地验收。可用 `--previous /路径/AstraCue.app` 指定旧版，脚本只操作副本。省略时会降低测试副本的构建号并重新签名。
3. 检查 dist 下的版本目录。脚本复用已有包，源码发生变化后务必先移走未发布的同版本目录再构建。已发布的版本不可覆盖。
4. 确认工作树干净、main 已推送、允许公开分发后，才执行带 --publish 的命令。

```sh
uv run --script Packaging/release.py
uv run --script Packaging/release.py --publish
```

脚本挂载 DMG 验证布局、链接和签名，从拖装副本生成 ZIP，两个文件各限 25 MiB。latest.json 包含 Base64 编码的原始 JSON 和对应 Ed25519 签名。客户端校验清单、包长、SHA-256、应用标识、版本、主程序和检测程序签名与架构，在同一卷交换应用目录。重启进程创建失败时尝试换回旧版。

发布先创建 GitHub 草稿并核对资产摘要，再部署静态 Worker，保留最近五个有清单的旧版。回读线上清单、ZIP 和 DMG 成功后才发布草稿。失败时保留原产物，核对草稿提交和摘要后重试。如需撤回，回滚 Worker 并发更高构建号的修复版，已安装客户端不会自动降级。首次启用在线升级前的版本需手动安装一次。
