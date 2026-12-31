# 题脉 TiMai (iOS 15.4+ TrollStore)

基于 REA 静态分析后的全新净室重构原生 SwiftUI 离线搜题与刷题应用，严格遵循 Apple Human Interface Guidelines，适配 **iOS 15.4+**，可通过 GitHub Actions 云端无签名编译并导出 **巨魔（TrollStore）可直接安装** 的 `.ipa`。

## 核心特性
- **纯原生离线**：零广告、零埋点、无需登录、无任何会员付费墙
- **四种搜题方式**：文字检索 / 相机框选实时扫描 / 相册截图 OCR / 录屏画中画悬浮窗 + Siri 快捷指令
- **Apple Vision 离线 OCR**：无需内置体积庞大的第三方模型
- **SQLite3 (WAL) + App Group 共享**：主 App、ReplayKit 录屏扩展与 SiriKit 快捷指令共享同一套本地题库
- **多格式导入**：`TXT`（自动识别 UTF-8 / UTF-16 / GB18030）/ `XLSX` / `CSV` / `JSON` / `DOCX` / `.timaibak` 备份恢复
- **完整刷题系统**：顺序练习 / 乱序 / 题型专项 / 模拟考试（计时 + 答题卡 + 交卷结算）/ 错题本 / 收藏夹 / 背题模式 / 题目纠错
- **可选 BYOK AI 增强（默认关闭）**：在设置中自填 OpenAI 兼容 API Key（存 Keychain）后可启用 AI 解析与 AI 文档转题库

## 构建方式
本项目通过 `XcodeGen` (`project.yml`) + GitHub Actions (`macos-latest`) 自动运行单元测试、无签名编译 `Release` `arm64` 包，并使用 `codesign --force --sign - --entitlements` 完成 Inside-Out 签名与 App Group 权限注入，输出 `TiMai-1.0.0-iOS15.4-TrollStore.ipa`。
