# Dubias 指纹库

三个文件原样取自 [Ikaleio/dubias](https://github.com/Ikaleio/dubias/tree/99c77bca4a9e07c9d17b9f3e44fd0c274e3356b7) 的提交 `99c77bca4a9e07c9d17b9f3e44fd0c274e3356b7`，按 [MIT 许可证](LICENSE) 分发。Copyright (c) 2026 xqy2006.

| 上游路径 | 用途 |
| --- | --- |
| `data/unified_bank.json` | 运行时参考指纹库 |
| `data/shared_detector.bin` | 运行时检测器 |
| `holdout/samples.jsonl` | 仅用于测试，不打包进应用 |

在仓库根目录运行 `(cd data && shasum -a 256 -c SHA256SUMS)` 可核对文件完整性。
