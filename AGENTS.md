# AstraCue 仓库约定

## 打包、推送和发布

先读 [发布手册](Packaging/Release.md)，从仓库根目录执行 `./astracue-release`。保留用户已有修改。默认不推送、不部署、不发布。

- “打个测试包”直接运行 `./astracue-release package`，交付本次输出的 DMG 路径。允许带本地修改，不升版，不写 dist，不提交。
- “发布新版本”先运行 `./astracue-release status --online`，核对 GitHub 正式版、草稿、Worker、远端 main 和本地差异。已升版或中断时沿用原版本执行 ship，禁止再次 prepare。
- 有授权且需要升版时，只暂存本次确认的文件，检查 `git diff --cached`。按实际改动撰写中文标题与说明，执行 `./astracue-release prepare 版本 标题 说明`，它会连同暂存内容创建本地提交。不得盲目 git add -A、清空索引或丢弃其他修改。
- 只验正式候选用 `./astracue-release candidate 版本`。仅推送用 `./astracue-release push`。用户授权正式双渠道发布后用 `./astracue-release ship 版本`，其内含推送、GitHub、Worker 和验收。独立回读用 `./astracue-release verify 版本`。报告版本、构建号、提交、两端状态、下载链接、摘要及未验证项。草稿或单端成功不能报完成。
- 保持 Icon.swift、Michroma 字体、生成图标、纯色背景和布局原样。禁止手改 SHA-256 基准绕过检查、临时重绘、换打包工具、覆盖同版本产物、强推或跳过验收。不得打印、复制或提交私钥和账号数据。
- uv 缓存、Git 写入、挂载、GUI、回环端口或网络被沙箱拦截时，申请原命令所需权限后重跑。失败保留现场，记录阶段和续跑命令。修改工具后运行 `python3 -B Packaging/test_flow.py`，远端写入只能在明确授权范围内执行。
