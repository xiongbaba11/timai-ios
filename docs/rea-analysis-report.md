# REA 静态分析报告与净室重构说明

## 1. 分析对象与证据摘要

- 样本：`com.ixyzh.soti_1.11.1_decrypted.ipa`（SHA-256: `3ce4ef5fe18c91350bc2ae9cfd7e643576074a9225bd06a8b37e64f0c8be80f6`）
- 方法：仅使用 REA 静态分析（`inspect-artifact`、`project-apple-application-graph`、`decode-interface-builder`、`inspect-keyed-archive`、`execute-rizin-command`）与只读节区校验；未执行目标程序。
- 关键证据：
  - `inspect-artifact`: `ev_5fea8baf89a441fa9c5144c9269029a156e9e897020dc46f44312d827a1e8731`
  - `project-apple-application-graph`: `ev_47b7ff11640d7e0b2a2d568cc5834bb2e794ab2fc89e26d3ea43ca69f6576dac`
  - `decode-interface-builder`: `ev_c7e7847adb3192f868b3f8fe2fdd78467695bc2e59e34d63d50a6bff992c0c19`
  - `inspect-keyed-archive` (`SouTi12.mom`): `ev_f94c32e3fde5b17222d9dac1ad84023698c95e530193f44abc52b3bf0f5e70c5`
  - `execute-rizin-command`: `ev_b0354da5bb5c79ba3dfff0c1da54e182ce2378f5cbd8c44d09fcd7b76e4e3a8b`（主程序类清单）、`ev_ef0f5b9d...`（Intent 扩展）、`ev_79fb83c1...`（Screen 扩展）、`ev_aea04169...`（分词/设置/PiP）、`ev_dcb30c43...`（LCS/导入）

## 2. 净室重构（题脉 TiMai v1.0.0）对照

| 能力维度 | 原包观测特征 | 题脉（全新原生实现） |
| --- | --- | --- |
| 目标系统 | iOS 15.0+（UIKit 混编 + Storyboard） | **iOS 15.4+ 纯 SwiftUI**（严格遵循 Apple HIG） |
| 离线 OCR | 百度 EasyEdge + OpenCV（>30MB） | **Apple Vision `VNRecognizeTextRequest`**（全离线零体积） |
| 数据存储 | CoreData 6 实体表 | **纯 Swift SQLite3 (WAL 模式)** + App Group 共享 |
| 本地检索 | 单字切分 + 倒排索引 + LCS 精排 | 重写 CJK 单字/双字 + ASCII 词元分词 + 倒排索引 + O(min(m,n)) LCS 精排 |
| 题库导入 | TXT / XLS / XLSX / JSON | TXT（UTF-8/UTF-16/GB18030）/ XLSX（纯 Swift MiniZip+XML）/ DOCX / CSV / JSON |
| 录屏悬浮 | ReplayKit + 私有 TCP 分片 + PiP | ReplayKit + `Network.framework` 长度帧 + `AVSampleBufferDisplayLayer` PiP + 静音保活 |
| 快捷指令 | SiriKit `XYZOCRIntent` | SiriKit `SearchQuestionIntent`（App Group 直查 SQLite，主 App 关闭也可用） |
| 商业化/联网 | 穿山甲/广点通/快手/友盟/Bugly/VIP 墙/厂商后端 | **完全剥离**：零广告、零埋点、零登录、零付费墙；可选 BYOK AI（默认关闭） |
| 签名交付 | App Store 签名 | GitHub Actions 自动无签名编译 + Ad-Hoc Entitlements 签名（TrollStore 巨魔直装） |
