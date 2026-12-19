# AstraCue · macOS 菜单栏指纹测试

打开 AstraCue.app，点击「从 magpie 导入」，勾选本轮要测试的 Codex 账号，然后点击「开始测试」。导入只读取本机 magpie 的账号清单。按钮旁的数字表示将测试的账号数。

- 每次启动首次导入时默认勾选已启用、列出 GPT-6.3 Astra 的账号。点整行或复选框改变选择。「全选」包含已停用且列出 Astra 的账号，点「仅选停用」可快速复测这一组。黄色暂停图标表示 magpie 清单中的停用状态。清单未列出目标模型的账号会显示「未列出 Astra」。
- 刷新保留仍然有效的勾选。新增或开关状态变化的账号需要重新勾选。每题发出前再核对一次账号和状态，若检测到变化会停止该账号本轮测试。查询和发送并非原子操作。改开关前可点「停止测试」，已发出的请求仍可能计费。
- 每个账号顺序请求 3 道题，最多等待每题 90 秒。程序不会自行重试，magpie 本身的路由、重试、日志和冷却策略仍然生效。测试会消耗上游额度。收起窗口不会取消测试。使用右上角图钉固定面板，眼睛隐藏账号名。点击菜单栏指纹图标切换显隐，右键可以切换贴顶快览或退出。
- 顶部汇总只统计本轮，行内显示最近一次结果和时间。匹配代表回答指纹与 GPT-6.3 Astra 的参考样本相符。不匹配时下方显示最接近的候选。待确认包括 529、超时、回答不完整和评分证据不足。指纹无法单独证明后端身份、能力或风控是否解除。请自行在 magpie 管理账户。
- 本工具不写入 magpie 账号或路由配置，不运行隔离和定时任务。选择与结果保留到退出。工具只连接当前用户的本机 HTTP 网关，读取 ~/.config/magpie/gateway.json 中的监听端口，文件不存在时使用 3425。需 magpie 支持本机默认授权和按账号指定请求，且上游允许该账号使用目标模型。

## 构建和检查

在仓库根目录运行。提供已校验的指纹库目录，其中样本文件 samples.jsonl 只供测试使用。也可用 internal/fingerprint/update-detector.sh 取得固定版本。构建使用 Apple Silicon、Xcode 26 或更新版本及项目指定 Go 工具链，产物为本机临时签名，未做 Apple 公证。

```sh
bank="$PWD/../delivery-phase2/bank/pinned"
app="$PWD/../AstraCue.app"
native/AstraCue/build.sh "$bank" "$app"
native/AstraCue/tests/verify.sh "$bank" "$app"
export GOPATH="$(go env GOPATH)" GOMODCACHE="$(go env GOMODCACHE)" GOCACHE="$(go env GOCACHE)"
export HOME="$(mktemp -d)"
go test -race ./cmd/astra-check ./internal/fingerprint -args -quality-data="$bank"
go test -race ./internal/gateway -run '^TestAccountPinnedOffLogin$'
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

本仓库仅包含 `AstraCue` 客户端界面源码（`native/AstraCue/`）与配套 Go 辅助命令源码（`cmd/astra-check/`）。不包含任何账号凭据或第三方参考指纹库数据（`unified_bank.json` / `shared_detector.bin` / `samples.jsonl`），完整编译 Go 端需搭配原 `magpie` 仓库与本地指纹库目录。
