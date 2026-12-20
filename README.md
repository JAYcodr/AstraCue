# AstraCue · macOS 菜单栏指纹测试

打开 AstraCue.app，点击「从 magpie 导入」，勾选本轮要测试的 Codex 账号，然后点击「开始测试」。导入只读取本机 magpie 的账号清单。按钮旁的数字表示将测试的账号数。

- 每次启动首次导入时默认勾选已启用、列出 GPT-6.3 Astra 的账号。点整行或复选框改变选择。「全选」包含已停用且列出 Astra 的账号，点「仅选停用」可快速复测这一组。黄色暂停图标表示 magpie 清单中的停用状态。清单未列出目标模型的账号会显示「未列出 Astra」。
- 刷新保留仍然有效的勾选。新增或开关状态变化的账号需要重新勾选。每题发出前再核对一次账号和状态，若检测到变化会停止该账号本轮测试。查询和发送并非原子操作。改开关前可点「停止测试」，已发出的请求仍可能计费。
- 每个账号顺序请求 3 道题，最多等待每题 90 秒。程序不会自行重试，magpie 本身的路由、重试、日志和冷却策略仍然生效。测试会消耗上游额度。收起窗口不会取消测试。使用右上角图钉固定面板，眼睛隐藏账号名。点击菜单栏指纹图标切换显隐，右键可以切换贴顶快览或退出。
- 顶部汇总只统计本轮，行内显示最近一次结果和时间。匹配代表回答指纹与 GPT-6.3 Astra 的参考样本相符。不匹配时下方显示最接近的候选。待确认包括 529、超时、回答不完整和评分证据不足。指纹无法单独证明后端身份、能力或风控是否解除。请自行在 magpie 管理账户。
- 本工具不写入 magpie 账号或路由配置，不运行隔离和定时任务。选择与结果保留到退出。工具只连接当前用户的本机 HTTP 网关，读取 ~/.config/magpie/gateway.json 中的监听端口，文件不存在时使用 3425。需 magpie 支持本机默认授权和按账号指定请求，且上游允许该账号使用目标模型。

## 构建和检查

仓库包含独立 Go 模块和 vendor/ 中的依赖源码。安装 Go 1.26.2 后可在仓库根目录离线编译，无需 Magpie 源码或指纹数据。

```sh
GOPROXY=off go build -o /tmp/astra-check ./cmd/astra-check
go test ./...
```

完整应用需要 Apple Silicon 和 Xcode 26 或更新版本。构建和验证默认读取 [仓库内的 Dubias 数据](data/README.md)，生成仓库根目录下的 AstraCue.app。应用使用本机临时签名，未做 Apple 公证。两个脚本仍可依次指定指纹库目录和应用路径。

```sh
native/AstraCue/build.sh
native/AstraCue/tests/verify.sh
go test ./cmd/astra-check -args -quality-data="$PWD/data"
```

## 来源

界面使用 [TodoCue](https://github.com/NanmiCoder/TodoCue/tree/5ddfb11b6bb377fb93c59c9640fa4c07d6b21265/apps/macos) 的 DialKit 组件和动效，按 MIT 许可改编，见 TodoCue-LICENSE。Michroma 字体许可见 OFL.txt。评分使用项目已有的 Dubias Go v0.3.0 和固定的本地参考库。相关许可随应用一起放在 Contents/Resources 中。


## Dot 子代理指纹测试（新增）

点击界面右上角 `✨` 图标可切换到 **Dot 子代理测试** 模式：

- 默认预设 **`全测 9×2`**：一键复制全部 3 批（18 题，每批 6 个独立子代理）提示词，支持 `旗舰` / `中坚` / `对照` 单批选项。
- 将 Dot 汇总回复原样粘贴并点击 **「粘贴并解析」**，自动按 `=== Q编号 | 模型名 ===` 分段解析，读取 App 内置的 `unified_bank.json` 做离线 Log-Likelihood 匹配与相对权重计算。
- 自动识别 `Agent errored:` 报错，并自动排除规律废题（`mod 355` 相邻差值 >70% 相同的递增、递减或等差序列）。
- 支持一键复制解析报告。

## 仓库说明

本仓库包含 `AstraCue` 客户端界面源码（`native/AstraCue/`）与配套 Go 辅助命令源码（`cmd/astra-check/`）。包含参考指纹库和测试样本，不包含账号凭据。实际账号测试需要本机运行 Magpie 网关。

## Windows 桌面版

使用 Go 1.26.2 和 .NET 10 SDK，在仓库根目录用 PowerShell 运行 `./native/Windows/build.ps1`。脚本执行 Go 测试、编译并用本机模拟网关验证导入。复制整个 `build/Windows` 目录到安装了 .NET 10 Desktop Runtime 的 Windows 电脑，双击 AstraCue.exe。

启动本机 magpie 后点击「从 magpie 导入」。网关配置位于 `%USERPROFILE%\.config\magpie\gateway.json`，缺省端口为 3425。将匹配版本的 unified_bank.json 和 shared_detector.bin 放入程序旁的 Resources/bank 文件夹，测试前会校验哈希。最小化收进托盘，点击托盘图标恢复，关闭窗口会退出并中止检测。Windows 版暂未包含 Dot 子代理解析。


## Windows Tauri 版

在安装 WebView2、Rust MSVC、Visual Studio C++ 构建工具及 Go 1.26.2 的 Windows 上运行 `./native/Tauri/build.ps1`。解压 `build/AstraCue-Tauri.zip` 后打开 AstraCue.exe，保留同目录的 bin 和 Resources。构建时复制并核验 data 中的指纹库。启动后手动导入，点击开始测试才会发出模型请求。关闭窗口会隐藏到托盘，右键托盘图标退出。此版本提供 magpie 流程，未包含 Dot 解析。

Tauri 版检测过程中遇到临时断连、请求超时、上游过载（如 HTTP 529）或限流时，暂停队列 5 分钟，若服务端的 Retry-After 更长则延长等待。每题最多重试一次，保留已完成的答案，重发前重新核对账号。倒计时期间可立即重试或停止。超时请求可能已被上游处理，重试可能额外计费。导入列表失败仍由用户手动刷新。
