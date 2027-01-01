# Hello macOS 项目规则

每次完成代码、界面、资源、配置或构建流程修改后，必须：

1. 递增 `Packaging/Info.plist` 中的 `CFBundleShortVersionString` patch 版本和 `CFBundleVersion` Build 号；
2. 更新 `README.md` 与 `docs/说明文档.md` 的当前版本；
3. 在 `docs/CHANGELOG.md` 记录本次完整时间戳、版本、变更摘要和验证结果；时间格式统一为 `YYYY-MM-DD HH:mm:ss ±HH:mm`；
4. 执行相关测试、Release 构建和静态检查；
5. 交付说明中明确版本、Build、changelog 文件和验证结果。

版本号以 `Packaging/Info.plist` 为唯一发布来源，DMG 文件名必须从该文件读取。
