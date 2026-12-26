# CrossDrop（跨 App 拖放）

RootHide 越狱插件（iOS 15，arm64e），包名 `com.hark.dragtowechat`，当前版本 0.1.92。

在一个 App 里拖起图片、文字、文件或聊天消息，屏幕下方浮出一排 App 图标；拖到图标上停一下就切过去，再悬停聊天打开会话，松手放进去。

- 来源：相册、备忘录、Safari、文件、信息、Filza、微信、企业微信（含收藏列表）、QQ
- 目标：微信、企业微信、企微收藏、企微微盘、QQ、文件、Filza、备忘录、相册、信息、Sileo（松手把 .deb 交给 Sileo 打开安装页）
- 文字只粘贴进输入框；图片停在微信自己的发送确认；文件弹「发送」确认
- 拖到列表上下边缘自动滚动；松手轻震
- 设置 → CrossDrop：总开关、在哪些 App 里弹出、图标栏显示哪些、拖动排序、悬停时间、滚动速度、震动、注销

## 构建
```
export THEOS=/path/to/theos
make package FINALPACKAGE=1   # Makefile 里 THEOS_PACKAGE_SCHEME = roothide
```
`prefs/` 是设置页 bundle；`DTWCfg.h` 在根目录和 `prefs/` 各一份，改动要同步。
