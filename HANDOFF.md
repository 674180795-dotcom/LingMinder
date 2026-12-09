# LingMinder 0.4.1 交接

2026-12-09，macOS 15.8.3、Apple silicon，固定 macOS 15.5 SDK。

- 浮窗默认跨普通桌面和全屏 Space 显示，保持菜单栏下缘的拖动边界。升级时一次性关闭全屏隐藏，之后可在设置中重新启用。
- 灵提醒以普通应用身份运行，同时保留菜单栏图标。已安装在 `/Applications/灵提醒.app`，运行时能在程序坞找到。
- Agent CLI 位于应用包的 `Contents/MacOS/lingminder-cli`。命令、输出和错误码见 README。
- `./Scripts/build.sh` 构建应用，`./Scripts/package.sh` 校验签名并打包。测试范围及待实测项目见 VERIFICATION.md。
- GitHub 仓库为 `674180795-dotcom/LingMinder`。源码目录的 Git 检出与安装应用分开。
