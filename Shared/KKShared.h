// KeyKit 共享定义：动作清单、默认设置（插件和设置页共用）
#pragma once
#import <Foundation/Foundation.h>
#import <fcntl.h>
#import <unistd.h>
#import <sys/stat.h>
#import <roothide.h>

#define KKDOMAIN_NS @"com.hark.keykit"
#define KKDOMAIN CFSTR("com.hark.keykit")
#define KKNOTIFY "com.hark.keykit/prefs"
#define KKMIRROR @"/Library/KeyKit/prefs.plist"   // jbroot 下的镜像，沙盒 App 读它（0644，不含密钥）
#define KKTHEMEDIR @"/Library/KeyKit/themes"   // jbroot 下：内置图片主题
#define KKBGFILE @"/Library/KeyKit/bg.jpg"        // jbroot 下：自定义背景图（设置页写，App 读）
#define KKSECRETS @"/Library/KeyKit/secrets.plist" // AIKey / Script 单独存（0600），只在用到时读

// 不进公共镜像的键
static inline NSArray<NSString *> *KKSecretKeys(void) { return @[@"AIKey", @"Script"]; }

// 把 cfprefsd 里的完整设置写成两份文件：公共镜像（去掉密钥，0644）+ 密钥文件（0600，原子替换）
static inline void KKWriteMirrors(NSDictionary *all) {
    NSMutableDictionary *pub = [(all ?: @{}) mutableCopy];
    NSMutableDictionary *sec = [NSMutableDictionary dictionary];
    for (NSString *k in KKSecretKeys()) { if (pub[k]) sec[k] = pub[k]; [pub removeObjectForKey:k]; }
    NSString *path = jbroot(KKMIRROR);
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions: @0777} error:nil];
    [pub writeToFile:path atomically:YES];
    [fm setAttributes:@{NSFilePosixPermissions: @0644} ofItemAtPath:path error:nil];
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:sec format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (!data) return;
    NSString *spath = jbroot(KKSECRETS);
    NSString *tmp = [spath stringByAppendingString:@".tmp"];
    unlink(tmp.fileSystemRepresentation);
    int fd = open(tmp.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0600);
    if (fd < 0) return;
    BOOL ok = write(fd, data.bytes, data.length) == (ssize_t)data.length;
    fchmod(fd, 0600);
    close(fd);
    if (ok) rename(tmp.fileSystemRepresentation, spath.fileSystemRepresentation); else unlink(tmp.fileSystemRepresentation);
}

// @[id, 标题, SF Symbol]
static inline NSArray<NSArray<NSString *> *> *KKAllActions(void) {
    static NSArray *a;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        a = @[
            // 选择
            @[@"selectWord", @"选词", @"textformat.abc"],
            @[@"selectLine", @"选行", @"text.alignleft"],
            @[@"selectSentence", @"选句", @"text.quote"],
            @[@"selectParagraph", @"选段", @"text.justify"],
            @[@"selectAll", @"全选", @"selection.pin.in.out"],
            @[@"selectToStart", @"选到开头", @"arrow.up.to.line.compact"],
            @[@"selectToEnd", @"选到结尾", @"arrow.down.to.line.compact"],
            @[@"extendLeft", @"选区左扩", @"chevron.left.2"],
            @[@"extendRight", @"选区右扩", @"chevron.right.2"],
            // 剪贴板
            @[@"copy", @"复制", @"doc.on.doc"],
            @[@"cut", @"剪切", @"scissors"],
            @[@"paste", @"粘贴", @"doc.on.clipboard"],
            @[@"smartCopy", @"智能复制", @"doc.on.doc.fill"],
            @[@"smartCut", @"智能剪切", @"scissors.circle"],
            @[@"selectAllPaste", @"全选并粘贴", @"arrow.triangle.2.circlepath"],
            // 编辑
            @[@"undo", @"撤销", @"arrow.uturn.backward"],
            @[@"redo", @"重做", @"arrow.uturn.forward"],
            @[@"clearAll", @"清空", @"trash"],
            @[@"restoreInput", @"恢复输入", @"arrow.counterclockwise.circle"],
            @[@"deleteForward", @"向后删除", @"delete.right"],
            @[@"deleteWord", @"删除单词", @"delete.left.fill"],
            @[@"deleteToLineStart", @"删到行首", @"delete.left"],
            @[@"newline", @"换行", @"return"],
            @[@"send", @"发送", @"paperplane"],
            // 光标
            @[@"cursorLeft", @"光标左移", @"arrow.left"],
            @[@"cursorRight", @"光标右移", @"arrow.right"],
            @[@"cursorUp", @"光标上移", @"arrow.up"],
            @[@"cursorDown", @"光标下移", @"arrow.down"],
            @[@"prevWord", @"上一个词", @"backward"],
            @[@"nextWord", @"下一个词", @"forward"],
            @[@"lineStart", @"行首", @"arrow.left.to.line"],
            @[@"lineEnd", @"行尾", @"arrow.right.to.line"],
            @[@"docStart", @"文首", @"arrow.up.to.line"],
            @[@"docEnd", @"文末", @"arrow.down.to.line"],
            // 文字变换
            @[@"uppercase", @"转大写", @"textformat.size.larger"],
            @[@"lowercase", @"转小写", @"textformat.size.smaller"],
            @[@"capitalize", @"首字母大写", @"textformat"],
            @[@"toTraditional", @"简转繁", @"t.circle"],
            @[@"toSimplified", @"繁转简", @"s.circle"],
            @[@"bold", @"粗体", @"bold"],
            @[@"italic", @"斜体", @"italic"],
            @[@"underline", @"下划线", @"underline"],
            // 插入
            @[@"insertDate", @"插入日期", @"calendar"],
            @[@"insertTime", @"插入时间", @"clock"],
            @[@"text1", @"自定义文本1", @"1.circle"],
            @[@"text2", @"自定义文本2", @"2.circle"],
            @[@"text3", @"自定义文本3", @"3.circle"],
            @[@"text4", @"自定义文本4", @"4.circle"],
            @[@"text5", @"自定义文本5", @"5.circle"],
            // 工具
            @[@"calculator", @"计算", @"plus.forwardslash.minus"],
            @[@"translate", @"翻译", @"character.bubble"],
            @[@"ai", @"AI 处理", @"sparkles"],
            @[@"ai2", @"AI 回复", @"bubble.left.and.bubble.right"],
            @[@"script", @"JS 脚本", @"curlybraces"],
            @[@"define", @"查词典", @"book"],
            @[@"menu", @"动作菜单", @"ellipsis.circle"],
            // 键盘
            @[@"dismiss", @"收起键盘", @"keyboard.chevron.compact.down"],
            @[@"nextKeyboard", @"下一个键盘", @"globe"],
            @[@"prevKeyboard", @"上一个键盘", @"globe.asia.australia"],
            @[@"dictation", @"听写", @"mic"],
            @[@"numpad", @"数字键盘切换", @"number"],
            @[@"autocorrect", @"自动纠错开关", @"textformat.abc.dottedunderline"],
            @[@"autocap", @"自动大写开关", @"textformat.alt"],
            @[@"toggleToolbar", @"显示/隐藏工具栏", @"rectangle.topthird.inset"],
            // ShellKit 联动（需装 ShellKit 1.4.61+）
            @[@"sk_area", @"区域截图", @"crop"],
            @[@"sk_long", @"长截图", @"rectangle.expand.vertical"],
            @[@"sk_translate", @"全屏翻译", @"rectangle.and.text.magnifyingglass"],
            @[@"sk_ocr", @"全屏识字", @"text.viewfinder"],
            @[@"sk_scan", @"全屏扫码", @"qrcode.viewfinder"],
            @[@"sk_mark", @"全屏标记", @"pencil.tip.crop.circle"],
            @[@"sk_full", @"套壳截图", @"iphone"],
            @[@"sk_ai", @"整屏答题", @"lightbulb"],
            @[@"sk_aiauto", @"自动答题开关", @"lightbulb.fill"],
        ];
    });
    return a;
}

static inline NSDictionary<NSString *, NSArray<NSString *> *> *KKActionMap(void) {
    static NSDictionary *m;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        for (NSArray *it in KKAllActions()) d[it[0]] = it;
        m = d;
    });
    return m;
}

static inline NSString *KKActionTitle(NSString *aid) {
    NSArray *it = KKActionMap()[aid];
    return it ? it[1] : (aid.length ? aid : @"无");
}

// 按键：@[key, 显示名]
static inline NSArray<NSArray<NSString *> *> *KKAllKeys(void) {
    static NSArray *a;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *m = [NSMutableArray array];
        for (NSString *k in [@"q w e r t y u i o p a s d f g h j k l z x c v b n m" componentsSeparatedByString:@" "])
            [m addObject:@[k, k.uppercaseString]];
        for (NSString *k in [@"1 2 3 4 5 6 7 8 9 0" componentsSeparatedByString:@" "])
            [m addObject:@[k, k]];
        [m addObjectsFromArray:@[
            @[@"space", @"空格"], @[@"delete", @"删除键"], @[@"shift", @"Shift"],
            @[@"return", @"回车"], @[@"more", @"123 / ABC 切换键"], @[@"globe", @"地球键"],
            @[@"emoji", @"表情键"], @[@"dictation", @"麦克风键"],
            @[@",", @"，逗号"], @[@".", @"。句号"],
        ]];
        a = m;
    });
    return a;
}

static inline NSArray<NSString *> *KKDirections(void) { return @[@"up", @"down", @"left", @"right", @"long"]; }
static inline NSString *KKDirTitle(NSString *d) {
    return @{@"up": @"上滑", @"down": @"下滑", @"left": @"左滑", @"right": @"右滑", @"long": @"长按"}[d] ?: d;
}

// 图片主题：@[值, 名称, 文件名(themes/*.jpg), 深色图(白字)]；200 = 自定义背景图（深浅按图片亮度判断）
static inline NSArray *KKPicThemes(void) {
    return @[@[@101, @"星空", @"stars", @YES], @[@102, @"樱花", @"sakura", @NO], @[@103, @"海浪", @"waves", @NO],
             @[@104, @"极光", @"aurora", @YES], @[@105, @"森林", @"forest", @YES], @[@106, @"晚霞", @"sunset", @NO],
             // 2.9.79：淡蓝奶油 + 偏男生 + 极简
             @[@107, @"淡蓝奶油", @"bluecream", @NO], @[@108, @"石板灰蓝", @"slate", @YES], @[@109, @"石墨等高线", @"topo", @YES],
             @[@110, @"星月海军蓝", @"starnavy", @YES], @[@111, @"抹茶青海波", @"seigaiha", @YES], @[@112, @"深海", @"ocean", @YES],
             @[@113, @"极简白", @"plainlight", @NO], @[@114, @"极简黑", @"plaindark", @YES]];
}
static inline NSDictionary *KKDefaults(void) {
    static NSDictionary *d;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        d = @{
            @"Enabled": @YES,
            @"Haptics": @YES,
            @"Debug": @NO,
            @"SafeMode": @NO,              // 安全模式：不接管长按/滑键触摸、不改按键渲染（排查用）
            @"Sound": @NO,
            @"ButtonAnim": @YES,
            // 外观
            @"Glass": @YES,
            @"KeyRound": @YES,
            @"GlassMenu": @YES,
            @"TextureKeys": @NO,
            @"ColorsEnabled": @NO,
            @"ColorPreset": @0,            // 2.9.79：配色方案 0 自定义 1~8 内置（覆盖下面的自定义颜色）
            @"ToolColorIcons": @NO,        // 2.9.79：工具栏 / 底栏图标彩色
            @"Theme": @0,                  // 0 默认（iOS 26 风格无图）101~114 图片主题 200 自定义背景图；旧版纯色主题 1~10 一律当 0
            @"FuncKeyColor": @0,           // 功能键颜色 0 与字母键相同（iOS 26） 1 灰色（旧样式）
            @"Style26Blur": @YES,          // iOS 26 风格：键盘底用毛玻璃（降低透明度 / 安全模式时自动不透明）
            @"BgOpacity": @100,            // 背景图不透明度（%）
            @"BgBlur": @0,                 // 背景图模糊（pt）
            @"BgStamp": @0,                // 自定义背景图更新时间（换图后让键盘重画）
            @"ShadowMode": @0,
            @"ShadowH": @0.5,
            @"StrokeW": @0,
            @"TintL": @0.5,
            @"TintD": @0.45,
            // 工具栏（SquidExtender）
            @"ToolbarEnabled": @YES,
            @"ToolbarRows": @1,
            @"ToolbarLabels": @NO,
            @"ToolbarHeight": @0,          // 工具栏行高 0 紧凑 1 标准 2 宽松
            @"ToolbarBtnSize": @0,         // 工具栏按钮 0 小 1 中 2 大
            @"DockOffset": @0,             // 底栏位置：整个键盘下移（pt，0~20，0 = 原位；2.9.8 起靠缩短系统底部留白实现）
            @"ToolbarPos": @0,             // 0 和候选栏共用 2 候选栏下方 1 键盘上方（附件栏）
            @"ToolbarInWeb": @NO,
            @"HideWebBar": @YES,
            @"CandAutoHide": @YES,
            @"Style26": @YES,              // iOS 26 风格：全宽、顶部大圆角、浅灰底白键（功能键同色）、蓝色回车、无阴影（默认开）
            @"GlassTopRound": @NO,         // 玻璃键盘顶部圆角（非 iOS 26 风格时）
            @"CandFont": @1,               // 候选词字体 0 系统 1 苹方中粗 2 苹方细 3 宋体 4 苹方粗
            @"CandSize": @0,               // 0 = 系统默认大小
            @"ToolbarStyle": @0,            // 0 胶囊 1 平铺
            @"ToolbarItems": @[@"selectAll", @"smartCopy", @"paste", @"smartCut", @"undo", @"redo", @"clearAll", @"restoreInput",
                               @"cursorLeft", @"cursorRight", @"lineStart", @"lineEnd", @"selectWord", @"translate", @"ai",
                               @"calculator", @"toTraditional", @"toSimplified", @"insertDate", @"text1", @"script", @"menu", @"dismiss"],
            // 底部 Dock（DockX）
            @"DockEnabled": @YES,
            @"DockStyle": @0,               // 0 图标 1 文本
            @"DockPerPage": @6,
            @"DockPaging": @YES,
            @"DockSysMode": @3,             // 0 都隐藏 1 仅地球 2 仅听写 3 都保留
            @"DockLandscape": @NO,
            @"DockLong": @{@"copy": @"smartCopy", @"paste": @"selectAllPaste", @"selectAll": @"selectWord", @"nextKeyboard": @"prevKeyboard"},
            @"DockItems": @[@"selectAll", @"copy", @"paste", @"cut", @"undo", @"redo"],
            // 滑动手势（SwipeExtenderX）
            @"SwipeEnabled": @YES,
            @"SwipeHints": @YES,
            @"SwipeThreshold": @22,
            @"LongPressDelay": @0.45,
            @"SwipeMap": @{
                @"a": @{@"up": @"selectAll"},
                @"c": @{@"up": @"copy"},
                @"x": @{@"up": @"cut"},
                @"v": @{@"up": @"paste"},
                @"z": @{@"up": @"undo", @"down": @"redo"},
                @"s": @{@"up": @"selectWord"},
                @"d": @{@"up": @"insertDate"},
                @"t": @{@"up": @"translate"},
                @"q": @{@"up": @"text1"},
                @"h": @{@"left": @"lineStart", @"right": @"lineEnd"},
                @"delete": @{@"left": @"deleteWord", @"up": @"clearAll"},
                @"return": @{@"up": @"newline"},
                @"space": @{@"up": @"menu"},
            },
            // 菜单
            @"MenuItems": @[@"selectAll", @"copy", @"paste", @"cut", @"clearAll", @"translate", @"ai", @"ai2", @"calculator",
                            @"toTraditional", @"toSimplified", @"uppercase", @"lowercase", @"insertDate", @"script", @"define"],
            // 文本
            @"Text1": @"", @"Text2": @"", @"Text3": @"", @"Text4": @"", @"Text5": @"",
            @"DateFormat": @"yyyy-MM-dd",
            @"TimeFormat": @"HH:mm",
            // AI / 翻译
            @"AIBaseURL": @"https://api.openai.com/v1",
            @"AIKey": @"",
            @"AIModel": @"gpt-4o-mini",
            @"AIPrompt": @"润色下面的文字，保持原意和语言，只输出结果。",
            @"AI2Prompt": @"根据下面的消息写一条自然、得体的回复，只输出回复内容。",
            @"AIOutput": @0,                // 0 替换 1 追加
            @"TranslateTarget": @"auto",
            @"TranslateEngine": @0,         // 0 自动(有 Key 用 AI，否则 Google) 1 AI 2 Google
            // 脚本
            @"Script": @"// text 是选中的文字（没选就是全部），返回值会替换它\nfunction main(text) {\n  return text.split('\\n').map(s => s.trim()).join('\\n');\n}",
        };
    });
    return d;
}

// 滑键预设：@[名称, 说明, 映射]
static inline NSArray *KKSwipePresets(void) {
    NSMutableDictionary *sym = [NSMutableDictionary dictionary];
    NSArray *r1 = [@"q w e r t y u i o p" componentsSeparatedByString:@" "], *n1 = [@"1 2 3 4 5 6 7 8 9 0" componentsSeparatedByString:@" "];
    for (NSUInteger i = 0; i < r1.count; i++) sym[r1[i]] = @{@"down": [@"txt:" stringByAppendingString:n1[i]]};
    NSArray *r2 = [@"a s d f g h j k l" componentsSeparatedByString:@" "], *n2 = @[@"-", @"/", @"：", @"；", @"（", @"）", @"¥", @"@", @"“"];
    for (NSUInteger i = 0; i < r2.count; i++) sym[r2[i]] = @{@"down": [@"txt:" stringByAppendingString:n2[i]]};
    NSArray *r3 = [@"z x c v b n m" componentsSeparatedByString:@" "], *n3 = @[@"。", @"，", @"、", @"？", @"！", @"…", @"~"];
    for (NSUInteger i = 0; i < r3.count; i++) sym[r3[i]] = @{@"down": [@"txt:" stringByAppendingString:n3[i]]};
    return @[
        @[@"常用编辑（默认）", @"上滑全选/复制/剪切/粘贴/撤销等", KKDefaults()[@"SwipeMap"]],
        @[@"数字符号", @"字母键下滑输入数字和中文标点", sym],
        @[@"光标控制", @"空格左右滑移动光标，删除键左滑删词", @{
            @"space": @{@"left": @"cursorLeft", @"right": @"cursorRight", @"up": @"menu"},
            @"delete": @{@"left": @"deleteWord", @"up": @"clearAll", @"right": @"deleteForward"},
            @"h": @{@"left": @"lineStart", @"right": @"lineEnd"},
            @"a": @{@"up": @"selectAll"}, @"c": @{@"up": @"copy"}, @"v": @{@"up": @"paste"}, @"x": @{@"up": @"cut"}, @"z": @{@"up": @"undo", @"down": @"redo"},
        }],
    ];
}
