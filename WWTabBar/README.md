# WWTabBar 企业微信底栏插件

- 包名 com.hark.wwtabbar，版本 0.1.129，适配企业微信 5.0.16，arm64e，roothide，iOS 15+
- 功能：底栏加 审批 / 收藏 / 微盘 快捷标签（页面嵌在标签里，底栏不隐藏）；长按底栏打开管理（审批预加载开关、显示/隐藏标签、审批页隐藏或恢复「我审批的」「模板」、路径设置、恢复原版底栏）
- 收藏：内置路径 我的→收藏；微盘：内置路径 工作台→微盘（Flutter）
- 安全：两次快速启动闪退进入安全模式；预加载或 Flutter 嵌入导致闪退会自动关闭对应功能；失败时诊断复制到剪贴板

## 构建
THEOS=/workspace/theos THEOS_PACKAGE_SCHEME=roothide make package FINALPACKAGE=1
依赖：make、clang-21（/workspace/theos/clang21/ios-clang 包装）、xz-utils、libplist-utils
