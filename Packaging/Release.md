# AstraCue macOS 发版

菜单栏右键可手动检查更新。默认启动 30 秒后检查，成功后间隔至少一天，失败后约半小时重试。自动检查只在菜单里提示，后台下载默认关闭。包暂存在内存中，安装前需要用户选择。跳过版本仅影响后台检查。只读位置或应用被系统隔离运行时提供 DMG 下载。

## 准备

在 Apple Silicon Mac 上准备 Xcode、Go、uv、Homebrew OpenSSL、gh 和 Wrangler。首次部署前确认 Cloudflare 子域为 hamelin-wj，Worker 名为 astracue-updates，GitHub 仓库为 JAYcodr/AstraCue。Worker 提供的安装包、内置数据、说明和清单均可公开读取。GitHub 沿用仓库可见性。

私钥固定在 `~/.config/astracue-release/ed25519.pem`，权限 600，须离线加密备份。客户端公钥在 `native/AstraCue/AppUpdate.swift`，与其他应用独立。丢失密钥后旧版无法验证新清单。应用使用 Ad Hoc 签名，未做 Apple 公证。

## 固定入口

在根目录执行。下面的版本号仅为格式示例，实际版本取自 status 和本次发布目标。

| 命令 | 用途 |
| --- | --- |
| `./astracue-release status --online` | 只读检查工作区、版本、远端 main、正式版、草稿与 Worker 清单声明。省略 --online 只检查本地。 |
| `./astracue-release package` | 测试当前源码，在 build/test-版本-随机串 中生成 DMG、ZIP 和 SHA256SUMS.txt。无需更新私钥。 |
| `./astracue-release prepare 0.10.2 '标题' '更新说明'` | 在 main 更新 Info.plist、README、Packaging/版本.md，将构建号加一并连同已暂存内容提交。配置 origin 时先检查线上版本对齐。 |
| `./astracue-release candidate 0.10.2` | 在干净 main 生成或复验 dist/版本，签署清单并测试升级，不写远端。 |
| `./astracue-release push` | 只推送干净 main 的准确提交并回读。 |
| `./astracue-release ship 0.10.2` | 检查远端、执行候选验收、按需推送、创建或复用草稿、部署 Worker、下载验证、公开草稿并再次核对。 |
| `./astracue-release verify 0.10.2` | 使用对应 dist/版本 的四件产物核对远端 main、标签、最新正式版、四个 GitHub 摘要，并用客户端代码验签和下载 ZIP、DMG。 |

prepare 前核对暂存范围，不能有未暂存或未跟踪的非忽略文件。标题一行，说明可用带引号的多行纯文本。版本使用两段或三段数字。检查提交后再执行 ship。candidate 和 ship 支持 `--previous /绝对路径/AstraCue.app`，只操作其副本。省略时降低测试副本构建号并重签。只有 push 和 ship 会写远端。

## 产物与验收

以 0.10.1 为品牌基准。guard.py 固定图标绘制源码和 Michroma 字体摘要，dmg.py 核对生成的 ICNS 与正式包一致。背景固定为 #eaf3f8，窗口 660×420，图标 120，位置 (165,206) 和 (495,206)。没有需要随版本修改的背景图。资产变更需单独审阅授权。

打包会编译 ARM64，检查签名、只读挂载、卷图标、坐标、背景色及 Applications 链接，复制安装后复验。运行 DotScorer 和临时 HOME 下的模拟网关原生验收，从拖装副本生成 ZIP。DMG 和 ZIP 各限 25 MiB。正式候选另跑损坏包、错误签名、版本保护、原子交换和本机 HTTP 下载。latest.json 包含 Base64 编码的原始 JSON 和 Ed25519 签名。Worker 保留最近五个有清单的历史版本。

## 中断恢复

1. 先运行 status --online。若 prepare 的提交钩子失败，检查索引和 HEAD，只完成原提交。已提交则沿用原版本，禁止重复升版。
2. dist/版本/source.json 只在本机保存，绑定 HEAD 和校验文件摘要。缺失、摘要不符、来源变化或清单冲突时停止，保留产物查明原因。旧正式包可直接 verify。测试包不可移入 dist 冒充候选。
3. 用原 ship 命令重试。草稿提交和四个附件必须一致，缺件或冲突需人工核对。Worker 同版本清单一致则跳过部署。已正式发布仅验收。远端分歧先核对分支，不强推。若需撤回，回滚 Worker 并发布更高构建号修复版，已安装客户端不会自动降级。
4. 流程测试用 `python3 -B Packaging/test_flow.py`。端到端演练在无远端的独立 Git 副本执行 prepare 和 candidate，不调用 push 或 ship。
