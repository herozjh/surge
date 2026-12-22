#define KKVERSION @"2.10.100"
// KeyKit — 原生键盘增强：工具栏（SquidExtender 式）+ 按键滑动/长按（SwipeExtenderX 式）+ 底部 Dock（DockX 式）
// iOS 15 · roothide
#import <UIKit/UIKit.h>
#import <JavaScriptCore/JavaScriptCore.h>
#import <AudioToolbox/AudioToolbox.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#import <dlfcn.h>
#import <roothide.h>
#import <CoreImage/CoreImage.h>
#import "Shared/KKShared.h"

#pragma mark - 私有类声明

@interface UIKeyboardImpl : UIView
+ (instancetype)activeInstance;
+ (instancetype)sharedInstance;
- (void)insertText:(NSString *)text;
- (void)deleteBackward;
- (void)dismissKeyboard;
@end

@interface UIKBTree : NSObject
- (NSString *)name;
- (NSString *)representedString;
- (NSString *)displayString;
- (CGRect)frame;
- (NSArray *)keys;
- (int)displayType;
- (int)interactionType;
@end
@interface UIKBKeyplaneView : UIView
@end
@interface UIKBKeyView : UIView
@end

@interface UIKeyboardLayout : UIView
@end
@interface UIKeyboardLayoutStar : UIKeyboardLayout
- (UIKBTree *)keyHitTest:(CGPoint)p;
- (UIKBTree *)keyplane;
@end

@interface UIKeyboardDockView : UIView
@end

@interface UIKBTextStyle : NSObject
@property (nonatomic, retain) NSString *textColor;
@property (nonatomic) double textOpacity;
@end
@interface UIKBGradient : NSObject
+ (id)gradientWithFlatColor:(NSString *)c;
- (CGGradientRef)CGGradient;
- (double)opacity;
- (void)setOpacity:(double)o;
- (NSString *)flatColorName;
- (BOOL)horizontal;
- (void)setHorizontal:(BOOL)h;
@end
@interface UIKBColorGradient : UIKBGradient
+ (id)gradientWithUIColor:(UIColor *)c;
- (id)initWithUIColor:(UIColor *)c;
@end
@interface UIKBShadowEffect : NSObject
+ (id)effectWithColor:(NSString *)c offset:(CGSize)o insets:(UIEdgeInsets)i weight:(double)w;
@end
@interface UIKBEdgeEffect : NSObject
+ (id)effectWithColor:(NSString *)c edges:(unsigned long long)e inset:(double)i weight:(double)w;
@end
@interface UIKBRenderGeometry : NSObject
@property (nonatomic) double roundRectRadius;
@property (nonatomic) int popupBias;
@property (nonatomic) unsigned long long concaveCorner;
@property (nonatomic) BOOL tallPopup;
@property (nonatomic) CGRect frame;
@end
@interface UIKBRenderTraits : NSObject
@property (nonatomic, retain) UIKBGradient *backgroundGradient;
@property (nonatomic, retain) UIKBGradient *layeredBackgroundGradient;
@property (nonatomic, retain) UIKBRenderTraits *variantTraits;
@property (nonatomic, retain) UIKBRenderTraits *highlightedVariantTraits;
@property (nonatomic, retain) UIKBTextStyle *symbolStyle;
@property (nonatomic, retain) UIKBTextStyle *fallbackSymbolStyle;
@property (nonatomic, retain) NSArray *secondarySymbolStyles;
@property (nonatomic, retain) NSString *hashString;
@property (nonatomic, readonly) NSArray *renderEffects;
@property (nonatomic, retain) NSArray *variantGeometries;
- (id)geometry;
- (void)removeAllRenderEffects;
- (void)addRenderEffect:(id)e;
@end
@interface UIKBRenderConfig : NSObject
@property (nonatomic) BOOL lightKeyboard;
@end
@interface UIKBRenderer : NSObject
@end
@interface UIKBRenderFactory : NSObject
- (UIKBRenderConfig *)renderConfig;
@end
@interface UIKeyboardCache : NSObject
+ (instancetype)sharedInstance;
- (void)purge;
@end
@interface UISystemInputAssistantViewController : UIViewController
- (double)preferredHeightForTraitCollection:(id)tc;
- (double)kk_prefH:(double)h;
@end
@interface TUISystemInputAssistantView : UIView
@end
@interface UIInputViewSet : NSObject
@end
@interface UIKBInputBackdropView : UIView
@end

@interface TIPreferencesController : NSObject
+ (instancetype)sharedPreferencesController;
- (id)valueForPreferenceKey:(NSString *)k;
- (void)setValue:(id)v forPreferenceKey:(NSString *)k;
@end

@interface UIInputSwitcherView : UIView
+ (instancetype)sharedInstance;
- (void)selectNextInputMode;
- (void)selectPreviousInputMode;
@end

#pragma mark - 设置

static NSDictionary *gPrefs;
static BOOL gSB;
static BOOL gUnsandboxed;   // SpringBoard、设置：能直接读 cfprefsd
static BOOL gPrefsFileOK;
static NSTimeInterval gPrefsMTime;
static BOOL gToolbarHidden;   // 用户临时隐藏工具栏
static CGFloat gKeyCellH, gKeyVisH, gKeyGapY = -1, gKeyVisTop;   // 2.9.29：键盘最上一排键的整格高 / 看得见的键高（工具栏、底栏按钮跟它一样高）
static NSInteger gPrefsGen;   // 设置变化计数，用于缓存失效（每次 KKLoadPrefs 加一）
// 由设置算出来的常用值（KKLoadPrefs 里算一次，热路径直接读）
static BOOL gDebug, gOn, gStyle26, gCandFontOn;
static NSInteger gPicTheme;   // 图片主题 101~106 / 200 自定义背景图；0 = 无图（旧版纯色主题值也当 0）
static BOOL gPicDark;          // 图片偏暗：按键用深色玻璃 + 白字
static int gKBLight = -1;      // 键盘渲染看到的浅/深色外观（1 浅 0 深 -1 未知）：图片主题下候选栏被强制深色，工具栏/底栏取用户字色时按这个判断
static BOOL gPicCustomDark;    // 自定义背景图算出来的深浅
static NSObject *gPicLock;
static unsigned long long KKHash64(NSString *str);
static NSArray<NSString *> *KKSingleKeyNames(void);
static NSString *KKSingleKeyName(NSString *kid) {   // 按键 id → 设置里的键名（字母大写）；不支持的键返回 nil
    if (!kid.length) return nil;
    if ([kid isEqualToString:@"emoji"]) kid = @"globe";
    NSString *K = kid.length == 1 ? kid.uppercaseString : kid;
    return [KKSingleKeyNames() containsObject:K] ? K : nil;
}
// 2.10.74：逐个自定义的单键：26 字母 + 数字 0-9（设置键名 Let<键> / 图片 LetImg<键>）
static NSArray<NSString *> *KKSingleKeyNames(void) {
    static NSArray *a; static dispatch_once_t o;
    dispatch_once(&o, ^{ NSMutableArray *m = [NSMutableArray array];
        for (char ch = 'A'; ch <= 'Z'; ch++) [m addObject:[NSString stringWithFormat:@"%c", ch]];
        for (char ch = '0'; ch <= '9'; ch++) [m addObject:[NSString stringWithFormat:@"%c", ch]];
        [m addObjectsFromArray:@[@"shift", @"delete", @"more", @"globe", @"dictation", @"space", @"return"]];   // 2.10.75 功能键
        a = m; });
    return a;
}
static void KKFD(NSString *k);
static void KKFDGrid(UIView *v);
static void KKFDRedump(void);
static BOOL KKPicLoad(void);
static BOOL gFuncGrey;         // 功能键颜色：灰色（旧样式）；默认与字母键相同
static BOOL gSafeMode;   // 安全模式：不接管长按/滑键触摸、不改按键渲染（排查用）
static NSArray *gToolbarItems, *gDockItems;
static NSMutableDictionary *gKeyStyleCache;   // 按键颜色（每代设置算一次）
static NSObject *gTraitLock;   // 按键渲染可能不在主线程：颜色缓存 / 类型缓存都在这把锁里读写
static NSMutableDictionary *gCandFontCache;   // 候选词字体（按字号）

static NSString *KKPrefsFile(void) { return jbroot(KKMIRROR); }

static NSDictionary *KKReadCFPrefs(void) {
    CFPreferencesAppSynchronize(KKDOMAIN);
    CFArrayRef keys = CFPreferencesCopyKeyList(KKDOMAIN, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (!keys) return @{};
    CFDictionaryRef d = CFPreferencesCopyMultiple(keys, KKDOMAIN, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFRelease(keys);
    return d ? CFBridgingRelease(d) : @{};
}

static NSArray *KKValidActions(id v) {
    NSMutableArray *a = [NSMutableArray array];
    if ([v isKindOfClass:NSArray.class]) for (id o in v) if ([o isKindOfClass:NSString.class] && KKActionMap()[o]) [a addObject:o];
    return a;
}

static int gDiagUpgraded, gDiagColored, gDiagDetect;   // 2.9.9 诊断计数
static NSString *gLookSig = @"";   // 外观设置指纹，用于让键盘缓存失效
static void KKLoadPrefs(void) {
    NSDictionary *d = nil;
    if (gUnsandboxed) {
        // SpringBoard / 设置 直接读 cfprefsd（镜像只由设置页写，SpringBoard 只在启动时补一次）
        d = KKReadCFPrefs();
    } else {
        d = [NSDictionary dictionaryWithContentsOfFile:KKPrefsFile()];
        gPrefsFileOK = d != nil;
        if (!d.count) d = KKReadCFPrefs();
    }
    NSDictionary *attr = [[NSFileManager defaultManager] attributesOfItemAtPath:KKPrefsFile() error:nil];
    gPrefsMTime = [attr.fileModificationDate timeIntervalSince1970];
    NSMutableDictionary *m = [KKDefaults() mutableCopy];
    [m addEntriesFromDictionary:d ?: @{}];
    // 密钥不放在常驻设置里：沙盒 App 用到时再单独读（KKSecret）
    if (!gUnsandboxed) for (NSString *k in KKSecretKeys()) [m removeObjectForKey:k];
    // 2.9.79：配色方案：浅色 / 深色各一套 键盘底 / 字符键底 / 字色 / 功能键底
    NSInteger cp = [m[@"ColorPreset"] integerValue];
    if (cp >= 1 && cp <= 8) {
        NSArray *P = @[
            @[@"D1D4DB", @"FFFFFF", @"111111", @"ABB0BA", @"1C1C1E", @"4A4A4C", @"F2F2F7", @"2E2E30"],   // 经典
            @[@"2C2C2E", @"48484A", @"F2F2F7", @"3A3A3C", @"2C2C2E", @"48484A", @"F2F2F7", @"3A3A3C"],   // 午夜
            @[@"E8DCCB", @"FBF6EE", @"5B4636", @"D9C8B0", @"2E2620", @"4A3E34", @"F1E6D8", @"3A3029"],   // 奶茶
            @[@"CFE8DF", @"F4FBF8", @"1F5C4A", @"A9D3C4", @"1C2B26", @"2F443C", @"DDEBD9", @"25362F"],   // 薄荷
            @[@"F4D9DF", @"FFF5F7", @"8A3B52", @"E8BCC6", @"2E2025", @"4A3239", @"F6E3E8", @"3A282E"],   // 樱花
            @[@"1E2A44", @"2E3D5E", @"E6ECF7", @"263452", @"1E2A44", @"2E3D5E", @"E6ECF7", @"263452"],   // 海军蓝
            @[@"23302A", @"34463C", @"DDEBD9", @"2B3A32", @"23302A", @"34463C", @"DDEBD9", @"2B3A32"],   // 抹茶
            @[@"2A2238", @"3E3352", @"EDE5FA", @"342A45", @"2A2238", @"3E3352", @"EDE5FA", @"342A45"]];  // 暮紫
        NSArray *c = P[cp - 1];
        m[@"ColorsEnabled"] = @YES;
        // 2.9.88：方案只填用户没自己设的颜色；用户在下面单独选了颜色（如字色）就以用户为准
        NSDictionary *ud = d ?: @{};
        void (^put)(NSString *, NSString *) = ^(NSString *k, NSString *v) {
            id u = ud[k];
            if ([u isKindOfClass:NSString.class] && [(NSString *)u length]) return;
            m[k] = v;
        };
        put(@"KbBgL", c[0]); put(@"CharBgL", c[1]); put(@"CharFgL", c[2]); put(@"FuncBgL", c[1]);   /* 2.9.97：功能键底色同字符键（用户要求） */ put(@"FuncFgL", c[2]);
        // 2.9.98：前往 / 搜索 / 发送（系统蓝回车）跟方案走的强调色（浅 / 深）
        NSArray *AC = @[@[@"007AFF", @"0A84FF"], @[@"5E5CE6", @"5E5CE6"], @[@"A0785A", @"8C6A50"], @[@"2E8B6E", @"3FA383"],
                        @[@"D9667B", @"C2566B"], @[@"3D6FD8", @"3D6FD8"], @[@"5E8C4A", @"5E8C4A"], @[@"8C6AD9", @"8C6AD9"]];
        m[@"AccentL"] = AC[cp - 1][0]; m[@"AccentD"] = AC[cp - 1][1];
        put(@"KbBgD", c[4]); put(@"CharBgD", c[5]); put(@"CharFgD", c[6]); put(@"FuncBgD", c[5]); put(@"FuncFgD", c[6]);
    }
    { NSInteger ls = [m[@"LetterScheme"] integerValue]; if (ls >= 1 && ls <= 6) m[@"LetterScheme"] = @0; }   // 2.10.96：原来的 6 套纯色多彩方案已删，旧存值按关闭
    gPrefs = m;
    NSMutableString *sig = [NSMutableString string];
    for (NSString *k in @[@"ColorPreset", @"ToolColorIcons", @"Enabled", @"SafeMode", @"Style26", @"Glass", @"Theme", @"FuncKeyColor", @"KeyTranslucent", @"Style26Blur", @"BgOpacity", @"BgBlur", @"BgStamp", @"KeyRound", @"TextureKeys", @"ColorsEnabled", @"CharBgL", @"CharBgD", @"CharFgL", @"CharFgD", @"FuncBgL", @"FuncBgD", @"FuncFgL", @"FuncFgD",
                          @"ShadowMode", @"ShadowColL", @"ShadowColD", @"ShadowH", @"StrokeW", @"StrokeColL", @"StrokeColD", @"KbBgL", @"KbBgD", @"LetterScheme", @"GlassKeys", @"VariantColor"])
        [sig appendFormat:@"%@;", m[k] ?: @""];
    for (NSString *ch in KKSingleKeyNames()) [sig appendFormat:@"%@;%@;%@;", m[[@"Let" stringByAppendingString:ch]] ?: @"", m[[@"LetImg" stringByAppendingString:ch]] ?: @"", m[[@"LetFg" stringByAppendingString:ch]] ?: @""];   // 2.10.58 逐个字母颜色；2.10.74 数字键 + 单键图片
    // 2.10.15：带上版本号（换绘制方式后系统磁盘键盘缓存里还是旧灰图，2.10.14 诊断：我们已自己填色但画面不变），
    // 并用 FNV 代替 -hash（长字符串的 -hash 只看头中尾各一段，中间的设置变了可能不失效）
    [sig appendString:KKVERSION];
    gLookSig = [NSString stringWithFormat:@"kk%llx", KKHash64(sig)];
    gDebug = NO;   // 2.9.7：设置页去掉「调试提示」，旧存值一律忽略
    gOn = [m[@"Enabled"] boolValue];
    gStyle26 = gOn;   // 2.10.25：用户要所有主题都是 iOS 26 风格，不再看开关
    gSafeMode = NO;   // 2.9.7：设置页去掉「安全模式」，旧存值一律忽略（不会卡在安全模式）
    gFuncGrey = NO;   // 2.10.31：iOS 26 功能键同字母键，设置已删
    {
        NSInteger th = [m[@"Theme"] integerValue];
        gPicTheme = 0; gPicDark = NO;
        if (gOn && !gSafeMode) {
            if (th == 200) gPicTheme = 200;
            else for (NSArray *e in KKPicThemes()) if ([e[0] integerValue] == th) { gPicTheme = th; gPicDark = [e[3] boolValue]; }
        }
    }
    gCandFontOn = gOn && ([m[@"CandFont"] integerValue] != 0 || [m[@"CandSize"] doubleValue] >= 10);
    gToolbarItems = KKValidActions(m[@"ToolbarItems"]);
    gDockItems = KKValidActions(m[@"DockItems"]);
    if (!gTraitLock) gTraitLock = [NSObject new];
    if (!gPicLock) gPicLock = [NSObject new];
    @synchronized (gTraitLock) { gKeyStyleCache = [NSMutableDictionary dictionary]; }
    gCandFontCache = [NSMutableDictionary dictionary];
    if (gPicTheme == 200) { KKPicLoad(); gPicDark = gPicCustomDark; }
    gPrefsGen++;
}

static id KKP(NSString *k) { if (!gPrefs) KKLoadPrefs(); return gPrefs[k]; }
static BOOL KKB(NSString *k) { return [KKP(k) boolValue]; }
static double KKD(NSString *k) { return [KKP(k) doubleValue]; }
static NSString *KKS(NSString *k) { id v = KKP(k); return [v isKindOfClass:NSString.class] ? v : @""; }
static NSArray *KKA(NSString *k) { id v = KKP(k); return [v isKindOfClass:NSArray.class] ? v : @[]; }
static BOOL KKOn(void) { if (!gPrefs) KKLoadPrefs(); return gOn; }
// AIKey / Script：不在公共镜像里。SpringBoard/设置直接读；App 里先试 cfprefsd，读不到再读 0600 的密钥文件
static NSString *KKSecret(NSString *k) {
    id v = nil;
    if (gUnsandboxed) v = KKP(k);
    else {
        v = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)k, KKDOMAIN));
        if (![v isKindOfClass:NSString.class]) v = [NSDictionary dictionaryWithContentsOfFile:jbroot(KKSECRETS)][k];
    }
    if (![v isKindOfClass:NSString.class]) v = KKDefaults()[k];
    return [v isKindOfClass:NSString.class] ? v : @"";
}
static CGFloat KKBtnIcon(void);
static CGFloat KKBtnH(void);
static NSInteger KKRowCount(void);

#pragma mark - 小工具

static UIImpactFeedbackGenerator *gHapticGen;
static UIImpactFeedbackGenerator *KKHapticGen(void) {
    if (!gHapticGen) gHapticGen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    return gHapticGen;
}
static void KKHapticPrepare(void) { if (KKB(@"Haptics")) [KKHapticGen() prepare]; }
static void KKHaptic(void) {
    if (!KKB(@"Haptics")) return;
    [KKHapticGen() impactOccurred];
}

static UIImage *KKSymbol(NSString *name, CGFloat size, UIImageSymbolWeight w) {
    static NSCache *c; if (!c) c = [NSCache new];
    NSString *k = [NSString stringWithFormat:@"%@|%.1f|%ld", name, size, (long)w];
    UIImage *img = [c objectForKey:k];
    if (!img) {
        img = [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size weight:w]];
        if (img) [c setObject:img forKey:k];
    }
    return img;
}
// iOS 26 风格图标：一律线条（去掉 .fill），同一深灰色（和底栏地球键一样）
static UIImage *KKOutlineSymbol(NSString *sym, CGFloat size, UIImageSymbolWeight w) {
    if (!sym.length) return nil;
    NSString *s = sym;
    if ([s hasSuffix:@".fill"]) s = [s substringToIndex:s.length - 5];
    s = [s stringByReplacingOccurrencesOfString:@".fill." withString:@"."];
    // 个别线条版本本身带实心块：换成更轻的写法（系统没有就退回原名）
    static NSDictionary *alt; static dispatch_once_t once;
    dispatch_once(&once, ^{ alt = @{@"doc.on.clipboard": @[@"clipboard", @"doc.on.clipboard"], @"delete.left": @[@"delete.left"]}; });
    for (NSString *n in (alt[s] ?: @[s])) { UIImage *i = KKSymbol(n, size, w); if (i) return i; }
    return KKSymbol(sym, size, w);
}
static int KKPicGlyphTone(BOOL dock);   // 2.9.9：1 = 该处背景亮 → 深色图标，0 = 暗 → 白图标，-1 = 不适用
static BOOL KKExtKB(void);
// 2.9.11：图片主题下图标一律白色 + 深色阴影（KKPicGlyphShadow），任何位置的图片上都看得清；亮度取色实测不可靠
static UIColor *KKPicGlyphFor(BOOL dock) {
    (void)dock;
    if (!gPicTheme) return nil;
    return [UIColor colorWithWhite:0.98 alpha:1];
}
static void KKPicGlyphShadow(UIView *b) {
    BOOL on = gPicTheme && !KKExtKB();
    UIView *iv = [b isKindOfClass:UIButton.class] ? (UIView *)((UIButton *)b).imageView : b;
    if (!iv) return;
    iv.layer.shadowColor = UIColor.blackColor.CGColor;
    iv.layer.shadowOpacity = on ? 0.55 : 0;
    iv.layer.shadowRadius = on ? 1.5 : 0;
    iv.layer.shadowOffset = CGSizeMake(0, on ? 0.5 : 0);
}
static UIColor *KKGlyphColor(void) {
    static UIColor *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        // 2.9.9：图片主题按工具栏那一块图片的实际亮度选深 / 白图标（以前只看整张图的深浅标志）；第三方键盘不画图，走系统色
        if (gPicTheme && !KKExtKB()) { UIColor *pc = KKPicGlyphFor(NO); if (pc) return pc; return gPicDark ? [UIColor colorWithWhite:0.96 alpha:1] : [UIColor colorWithRed:0.11 green:0.11 blue:0.12 alpha:1]; }
        if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) return [UIColor colorWithWhite:0.90 alpha:1];
        return gStyle26 ? [UIColor colorWithRed:0.16 green:0.17 blue:0.19 alpha:1] : [UIColor colorWithRed:0.36 green:0.37 blue:0.40 alpha:1];   // iOS 26：深色线条图标
    }]; });
    return c;
}
static UIColor *KKHexColor(NSString *h) {
    if (![h isKindOfClass:NSString.class] || !h.length) return nil;
    NSString *x = [h stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"# "]];
    unsigned long long v = 0;
    if (![[NSScanner scannerWithString:x] scanHexLongLong:&v]) return nil;
    if (x.length == 6) v = (v << 8) | 0xFF;
    else if (x.length != 8) return nil;
    return [UIColor colorWithRed:((v >> 24) & 255) / 255.0 green:((v >> 16) & 255) / 255.0 blue:((v >> 8) & 255) / 255.0 alpha:(v & 255) / 255.0];
}
// 图片主题下键盘当前是不是深色外观：以按键渲染看到的为准（候选栏可能被强制深色），没有就看屏幕
static BOOL KKPicAppearanceDark(UITraitCollection *tc) {
    if (gKBLight >= 0) return gKBLight == 0;
    UITraitCollection *st = UIScreen.mainScreen.traitCollection;
    return (st ?: tc).userInterfaceStyle == UIUserInterfaceStyleDark;
}
// 图片主题 + 键盘配色：用户给当前外观设置的「功能键」字色（2.9.7：工具栏/底栏图标用）；没设置返回 nil
static UIColor *KKPicUserFuncFg(UITraitCollection *tc) {
    if (!gPicTheme || !KKB(@"ColorsEnabled")) return nil;
    return KKHexColor(KKS(KKPicAppearanceDark(tc) ? @"FuncFgD" : @"FuncFgL"));
}
// 键盘渲染用的颜色字符串（与 UIKit 自己的 styleString 格式一致）
static NSString *KKKBColorString(NSString *hex) {
    UIColor *c = KKHexColor(hex);
    if (!c) return nil;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return [NSString stringWithFormat:@"rgba(%d,%d,%d,%f)", (int)lround(r * 255), (int)lround(g * 255), (int)lround(b * 255), a];
}
static __weak id gCapturedFR;
@interface UIResponder (KeyKit)
- (void)kk_captureFirstResponder:(id)sender;
@end
@implementation UIResponder (KeyKit)
- (void)kk_captureFirstResponder:(id)sender { gCapturedFR = self; }
@end

static UIResponder *KKFirstResponder(void) {
    gCapturedFR = nil;
    [[UIApplication sharedApplication] sendAction:@selector(kk_captureFirstResponder:) to:nil from:nil forEvent:nil];
    return gCapturedFR;
}

static id<UITextInput> KKTextInput(void) {
    UIResponder *r = KKFirstResponder();
    if (r && [r conformsToProtocol:@protocol(UITextInput)]) return (id<UITextInput>)r;
    return nil;
}

static UIWindow *KKWindow(void) {
    UIResponder *r = KKFirstResponder();
    if ([r isKindOfClass:UIView.class] && ((UIView *)r).window) return ((UIView *)r).window;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) if (w.isKeyWindow) return w;
    }
    return nil;
}

static UIViewController *KKTopVC(void) {
    UIResponder *r = KKFirstResponder();
    UIWindow *w = nil;
    if ([r isKindOfClass:UIView.class]) w = ((UIView *)r).window;
    // 键盘窗口不能弹控制器，找 App 自己的窗口
    if (!w || [NSStringFromClass(w.class) containsString:@"Keyboard"] || [NSStringFromClass(w.class) containsString:@"TextEffects"]) {
        w = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if (![s isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *x in ((UIWindowScene *)s).windows) {
                NSString *cn = NSStringFromClass(x.class);
                if ([cn containsString:@"Keyboard"] || [cn containsString:@"TextEffects"]) continue;
                if (x.isKeyWindow || !w) w = x;
            }
        }
    }
    UIViewController *vc = w.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc;
}

static void KKDiag(NSString *msg) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *w = KKWindow();
        if (!w) return;
        UILabel *l = [UILabel new];
        l.text = msg;
        l.font = [UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];
        l.textColor = UIColor.whiteColor;
        l.backgroundColor = [UIColor colorWithWhite:0 alpha:0.85];
        l.numberOfLines = 0;
        l.layer.cornerRadius = 8; l.clipsToBounds = YES;
        CGSize sz = [l sizeThatFits:CGSizeMake(w.bounds.size.width - 20, 600)];
        l.frame = CGRectMake(10, w.safeAreaInsets.top + 4, w.bounds.size.width - 20, sz.height + 8);
        [w addSubview:l];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [l removeFromSuperview]; });
    });
}
static void KKToast(NSString *msg) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *w = KKWindow();
        if (!w) return;
        UILabel *l = [UILabel new];
        l.text = [NSString stringWithFormat:@"  %@  ", msg];
        l.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
        l.textColor = UIColor.whiteColor;
        l.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
        l.numberOfLines = 3;
        l.textAlignment = NSTextAlignmentCenter;
        l.layer.cornerRadius = 10;
        l.clipsToBounds = YES;
        CGSize s = [l sizeThatFits:CGSizeMake(w.bounds.size.width - 60, 200)];
        l.frame = CGRectMake((w.bounds.size.width - s.width - 16) / 2, w.safeAreaInsets.top + 60, s.width + 16, s.height + 14);
        l.alpha = 0;
        [w addSubview:l];
        [UIView animateWithDuration:0.2 animations:^{ l.alpha = 1; }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.25 animations:^{ l.alpha = 0; } completion:^(BOOL f) { [l removeFromSuperview]; }];
        });
    });
}

#pragma mark - 文本操作

static UITextRange *KKSel(id<UITextInput> ti) { return ti.selectedTextRange; }
static UITextRange *KKAllRange(id<UITextInput> ti) {
    return [ti textRangeFromPosition:ti.beginningOfDocument toPosition:ti.endOfDocument];
}
static NSString *KKText(id<UITextInput> ti, UITextRange *r) { return r ? ([ti textInRange:r] ?: @"") : @""; }
static NSString *KKSelectedText(id<UITextInput> ti) { UITextRange *r = KKSel(ti); return (r && !r.isEmpty) ? KKText(ti, r) : @""; }
static NSString *KKAllText(id<UITextInput> ti) { return KKText(ti, KKAllRange(ti)); }

static void KKSetSel(id<UITextInput> ti, UITextPosition *a, UITextPosition *b) {
    if (!a || !b) return;
    UITextRange *r = [ti textRangeFromPosition:a toPosition:b];
    if (r) ti.selectedTextRange = r;
}
static void KKCaret(id<UITextInput> ti, UITextPosition *p) { KKSetSel(ti, p, p); }

static void KKInsert(NSString *s) {
    if (!s.length) return;
    UIKeyboardImpl *impl = [%c(UIKeyboardImpl) activeInstance];
    if (impl && [impl respondsToSelector:@selector(insertText:)]) { [impl insertText:s]; return; }
    id<UITextInput> ti = KKTextInput();
    if (ti) [ti insertText:s];
}

static void KKReplace(id<UITextInput> ti, UITextRange *r, NSString *s) {
    if (!ti || !r) return;
    [ti replaceRange:r withText:s ?: @""];
}

static BOOL KKSend(SEL sel) {
    return [[UIApplication sharedApplication] sendAction:sel to:nil from:nil forEvent:nil];
}

// 选中文字（没选就全部）替换为 f(text)
static void KKTransform(NSString *(^f)(NSString *)) {
    id<UITextInput> ti = KKTextInput();
    if (!ti) return;
    UITextRange *r = KKSel(ti);
    if (!r || r.isEmpty) r = KKAllRange(ti);
    NSString *t = KKText(ti, r);
    if (!t.length) return;
    NSString *o = f(t);
    if (o && ![o isEqualToString:t]) KKReplace(ti, r, o);
}

static UITextRange *KKTargetRange(id<UITextInput> ti) {
    UITextRange *r = KKSel(ti);
    return (!r || r.isEmpty) ? KKAllRange(ti) : r;
}

static void KKMove(UITextLayoutDirection dir, BOOL extend) {
    id<UITextInput> ti = KKTextInput();
    UITextRange *r = KKSel(ti);
    if (!r) return;
    if (extend) {
        UITextPosition *s = r.start, *e = r.end;
        if (dir == UITextLayoutDirectionLeft) s = [ti positionFromPosition:s inDirection:dir offset:1] ?: s;
        else e = [ti positionFromPosition:e inDirection:dir offset:1] ?: e;
        KKSetSel(ti, s, e);
        return;
    }
    UITextPosition *from = (dir == UITextLayoutDirectionLeft || dir == UITextLayoutDirectionUp) ? r.start : r.end;
    UITextPosition *p = r.isEmpty ? [ti positionFromPosition:from inDirection:dir offset:1] : from;
    if (p) KKCaret(ti, p);
}

static void KKSelectGranularity(UITextGranularity g) {
    id<UITextInput> ti = KKTextInput();
    UITextRange *r = KKSel(ti);
    if (!r) return;
    id<UITextInputTokenizer> tk = ti.tokenizer;
    UITextRange *w = [tk rangeEnclosingPosition:r.start withGranularity:g inDirection:UITextStorageDirectionBackward];
    if (!w) w = [tk rangeEnclosingPosition:r.start withGranularity:g inDirection:UITextStorageDirectionForward];
    if (!w && g == UITextGranularityWord) {
        // 光标在词尾 / 中文：向前取一个词
        UITextPosition *b = [tk positionFromPosition:r.start toBoundary:UITextGranularityWord inDirection:UITextStorageDirectionBackward];
        if (b) w = [ti textRangeFromPosition:b toPosition:r.start];
    }
    if (w) ti.selectedTextRange = w;
}

static UITextPosition *KKBoundary(id<UITextInput> ti, UITextPosition *p, UITextGranularity g, UITextStorageDirection d) {
    UITextPosition *q = [ti.tokenizer positionFromPosition:p toBoundary:g inDirection:d];
    return q ?: p;
}

static NSString *gLastCleared;
static NSString *gLastBeforeAI;

static NSString *KKCalc(NSString *src) {
    static NSRegularExpression *re; static NSNumberFormatter *f; static NSCharacterSet *ok;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        re = [NSRegularExpression regularExpressionWithPattern:@"(?<![\\d.])(\\d+)(?![\\d.])" options:0 error:nil];
        f = [NSNumberFormatter new];
        f.numberStyle = NSNumberFormatterDecimalStyle;
        f.usesGroupingSeparator = NO;
        f.maximumFractionDigits = 10;
        ok = [NSCharacterSet characterSetWithCharactersInString:@"0123456789.+-*/()% "];
    });
    NSString *s = [src stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([s hasSuffix:@"="]) s = [s substringToIndex:s.length - 1];
    NSDictionary *rep = @{@"×": @"*", @"x": @"*", @"X": @"*", @"÷": @"/", @"（": @"(", @"）": @")", @"，": @"", @",": @"", @"−": @"-", @"＋": @"+", @"－": @"-"};
    for (NSString *k in rep) s = [s stringByReplacingOccurrencesOfString:k withString:rep[k]];
    if (!s.length || [s rangeOfCharacterFromSet:ok.invertedSet].location != NSNotFound) return nil;
    // 百分号 → /100；整数补 .0 避免整除
    s = [s stringByReplacingOccurrencesOfString:@"%" withString:@"/100"];
    s = [re stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:@"$1.0"];
    @try {
        NSExpression *e = [NSExpression expressionWithFormat:s];
        id v = [e expressionValueWithObject:nil context:nil];
        if (![v isKindOfClass:NSNumber.class]) return nil;
        double d = [v doubleValue];
        if (isnan(d) || isinf(d)) return nil;
        return [f stringFromNumber:@(d)];
    } @catch (NSException *ex) {
        return nil;
    }
}

static BOOL KKHasCJK(NSString *s) {
    return [s rangeOfString:@"\\p{Han}" options:NSRegularExpressionSearch].location != NSNotFound;
}

#pragma mark - 网络（AI / 翻译）

static void KKChat(NSString *system, NSString *user, void (^done)(NSString *out, NSString *err)) {
    NSString *key = KKSecret(@"AIKey");
    if (!key.length) { done(nil, @"请先在设置里填 AI 的 API Key"); return; }
    NSString *base = KKS(@"AIBaseURL");
    if (!base.length) base = @"https://api.openai.com/v1";
    while ([base hasSuffix:@"/"]) base = [base substringToIndex:base.length - 1];
    NSString *urlS = [base hasSuffix:@"/chat/completions"] ? base : [base stringByAppendingString:@"/chat/completions"];
    NSURL *url = [NSURL URLWithString:urlS];
    if (!url) { done(nil, @"AI 接口地址不对"); return; }
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"POST";
    req.timeoutInterval = 60;
    [req setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [req setValue:[@"Bearer " stringByAppendingString:key] forHTTPHeaderField:@"Authorization"];
    NSMutableArray *msgs = [NSMutableArray array];
    if (system.length) [msgs addObject:@{@"role": @"system", @"content": system}];
    [msgs addObject:@{@"role": @"user", @"content": user}];
    NSString *model = KKS(@"AIModel");
    req.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{@"model": model.length ? model : @"gpt-4o-mini", @"messages": msgs, @"temperature": @0.3} options:0 error:nil];
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        NSString *out = nil, *err = nil;
        if (error) err = error.localizedDescription;
        else {
            id j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            if ([j isKindOfClass:NSDictionary.class]) {
                NSArray *ch = j[@"choices"];
                if ([ch isKindOfClass:NSArray.class] && ch.count) out = ch[0][@"message"][@"content"];
                if (![out isKindOfClass:NSString.class]) {
                    out = nil;
                    id e = j[@"error"];
                    err = [e isKindOfClass:NSDictionary.class] ? e[@"message"] : ([e isKindOfClass:NSString.class] ? e : @"AI 返回为空");
                }
            } else err = [NSString stringWithFormat:@"AI 返回无法解析（HTTP %ld）", (long)((NSHTTPURLResponse *)resp).statusCode];
        }
        out = [out stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        dispatch_async(dispatch_get_main_queue(), ^{ done(out, err); });
    }] resume];
}

static void KKGoogleTranslate(NSString *text, NSString *tl, void (^done)(NSString *, NSString *)) {
    NSURLComponents *c = [NSURLComponents componentsWithString:@"https://translate.googleapis.com/translate_a/single"];
    NSArray *base = @[[NSURLQueryItem queryItemWithName:@"client" value:@"gtx"], [NSURLQueryItem queryItemWithName:@"sl" value:@"auto"],
                      [NSURLQueryItem queryItemWithName:@"tl" value:tl], [NSURLQueryItem queryItemWithName:@"dt" value:@"t"]];
    NSMutableURLRequest *req;
    if (text.length > 600) {
        // 长文本：q 放进 POST 表单，避免 URL 超长
        c.queryItems = base;
        req = [NSMutableURLRequest requestWithURL:c.URL];
        req.HTTPMethod = @"POST";
        [req setValue:@"application/x-www-form-urlencoded;charset=utf-8" forHTTPHeaderField:@"Content-Type"];
        NSMutableCharacterSet *allowed = [NSCharacterSet.URLQueryAllowedCharacterSet mutableCopy];
        [allowed removeCharactersInString:@"&=+?#"];
        req.HTTPBody = [[@"q=" stringByAppendingString:[text stringByAddingPercentEncodingWithAllowedCharacters:allowed] ?: @""] dataUsingEncoding:NSUTF8StringEncoding];
    } else {
        c.queryItems = [base arrayByAddingObject:[NSURLQueryItem queryItemWithName:@"q" value:text]];
        req = [NSMutableURLRequest requestWithURL:c.URL];
    }
    req.timeoutInterval = 20;
    [[[NSURLSession sharedSession] dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        NSMutableString *out = [NSMutableString string];
        NSString *err = error.localizedDescription;
        id j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([j isKindOfClass:NSArray.class] && [j count] && [j[0] isKindOfClass:NSArray.class])
            for (id seg in j[0]) if ([seg isKindOfClass:NSArray.class] && [seg count] && [seg[0] isKindOfClass:NSString.class]) [out appendString:seg[0]];
        if (!out.length && !err) err = @"翻译失败（Google 接口在国内可能连不上，可在设置里改用 AI 翻译）";
        dispatch_async(dispatch_get_main_queue(), ^{ done(out.length ? out : nil, err); });
    }] resume];
}

// 同一时间只跑一个 AI / 翻译请求（连点不会发两次）；超过 75 秒视为卡死，允许重发
static CFAbsoluteTime gNetBusySince;
static BOOL KKNetBegin(void) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (gNetBusySince > 0 && now - gNetBusySince < 75) { KKToast(@"上一个请求还在处理…"); return NO; }
    gNetBusySince = now;
    return YES;
}
static void KKNetEnd(void) { gNetBusySince = 0; }

// 异步处理：先记下目标范围的文字，回来时在当前选区/全部替换
static void KKAsyncReplace(NSString *busy, void (^work)(NSString *text, void (^finish)(NSString *, NSString *))) {
    id<UITextInput> ti = KKTextInput();
    if (!ti) return;
    UITextRange *r = KKTargetRange(ti);
    NSString *t = KKText(ti, r);
    if (!t.length) { KKToast(@"没有文字"); return; }
    if (!KKNetBegin()) return;
    KKToast(busy);
    __weak id wti = ti;
    work(t, ^(NSString *out, NSString *err) {
        KKNetEnd();
        if (err || !out.length) { KKToast(err ?: @"没有结果"); return; }
        id<UITextInput> cur = KKTextInput() ?: wti;
        if (!cur) { UIPasteboard.generalPasteboard.string = out; KKToast(@"输入框已关闭，结果已复制"); return; }
        UITextRange *rr = KKSel(cur);
        NSString *now = (rr && !rr.isEmpty) ? KKText(cur, rr) : nil;
        if (![now isEqualToString:t]) { rr = KKAllRange(cur); if (![KKText(cur, rr) isEqualToString:t]) rr = nil; }
        gLastBeforeAI = t;
        if (!rr) { [cur insertText:out]; return; }
        KKReplace(cur, rr, out);
    });
}

#pragma mark - 脚本

// 复用一个 JSContext；给它设 2 秒执行上限，死循环不会卡住宿主 App
typedef bool (*KKJSShouldTerminate)(JSContextRef ctx, void *info);
static JSContext *gScriptCtx;
static BOOL gJSTimedOut;
static bool KKJSTerminate(JSContextRef ctx, void *info) { gJSTimedOut = YES; return true; }
static JSContext *KKScriptContext(void) {
    if (gScriptCtx) return gScriptCtx;
    gScriptCtx = [JSContext new];
    static void (*setLimit)(JSContextGroupRef, double, KKJSShouldTerminate, void *);
    static dispatch_once_t once;
    dispatch_once(&once, ^{ setLimit = (void (*)(JSContextGroupRef, double, KKJSShouldTerminate, void *))dlsym(RTLD_DEFAULT, "JSContextGroupSetExecutionTimeLimit"); });
    if (setLimit) setLimit(JSContextGetGroup(gScriptCtx.JSGlobalContextRef), 2.0, KKJSTerminate, NULL);
    return gScriptCtx;
}

#pragma mark - 动作

static void KKPresentMenu(void);
static void KKApplyToolbarVisibility(void);

static void KKPerform(NSString *aid) {
    if (!aid.length) return;
    KKHaptic();
    if (KKB(@"Sound")) AudioServicesPlaySystemSound(1104);
    id<UITextInput> ti = KKTextInput();
    UIResponder *fr = (UIResponder *)ti ?: KKFirstResponder();

    if ([aid hasPrefix:@"txt:"]) { KKInsert([aid substringFromIndex:4]); return; }
    if ([aid hasPrefix:@"sk_"]) {
        // 交给 ShellKit（SpringBoard 里执行）
        NSString *n = [@"com.hark.shellkit/cmd." stringByAppendingString:[aid substringFromIndex:3]];
        notify_post(n.UTF8String);
        return;
    }
    if ([aid isEqualToString:@"selectWord"]) KKSelectGranularity(UITextGranularityWord);
    else if ([aid isEqualToString:@"selectLine"]) KKSelectGranularity(UITextGranularityLine);
    else if ([aid isEqualToString:@"selectSentence"]) KKSelectGranularity(UITextGranularitySentence);
    else if ([aid isEqualToString:@"selectParagraph"]) KKSelectGranularity(UITextGranularityParagraph);
    else if ([aid isEqualToString:@"selectAll"]) { if (!KKSend(@selector(selectAll:)) && ti) ti.selectedTextRange = KKAllRange(ti); }
    else if ([aid isEqualToString:@"selectToStart"]) { if (ti && KKSel(ti)) KKSetSel(ti, ti.beginningOfDocument, KKSel(ti).end); }
    else if ([aid isEqualToString:@"selectToEnd"]) { if (ti && KKSel(ti)) KKSetSel(ti, KKSel(ti).start, ti.endOfDocument); }
    else if ([aid isEqualToString:@"extendLeft"]) KKMove(UITextLayoutDirectionLeft, YES);
    else if ([aid isEqualToString:@"extendRight"]) KKMove(UITextLayoutDirectionRight, YES);

    else if ([aid isEqualToString:@"copy"]) KKSend(@selector(copy:));
    else if ([aid isEqualToString:@"cut"]) KKSend(@selector(cut:));
    else if ([aid isEqualToString:@"paste"]) { if (!KKSend(@selector(paste:)) && UIPasteboard.generalPasteboard.string) KKInsert(UIPasteboard.generalPasteboard.string); }
    else if ([aid isEqualToString:@"smartCopy"]) {
        if (!ti) { KKSend(@selector(copy:)); return; }
        NSString *s = KKSelectedText(ti);
        if (!s.length) s = KKAllText(ti);
        if (s.length) { UIPasteboard.generalPasteboard.string = s; KKToast([NSString stringWithFormat:@"已复制 %lu 字", (unsigned long)s.length]); }
    }
    else if ([aid isEqualToString:@"smartCut"]) {
        if (!ti) { KKSend(@selector(cut:)); return; }
        UITextRange *r = KKTargetRange(ti);
        NSString *s = KKText(ti, r);
        if (s.length) { UIPasteboard.generalPasteboard.string = s; gLastCleared = s; KKReplace(ti, r, @""); }
    }
    else if ([aid isEqualToString:@"selectAllPaste"]) {
        NSString *p = UIPasteboard.generalPasteboard.string;
        if (ti && p.length) { gLastCleared = KKAllText(ti); KKReplace(ti, KKAllRange(ti), p); }
    }

    else if ([aid isEqualToString:@"undo"]) { NSUndoManager *u = fr.undoManager; if (u.canUndo) [u undo]; else KKSend(NSSelectorFromString(@"undo:")); }
    else if ([aid isEqualToString:@"redo"]) { NSUndoManager *u = fr.undoManager; if (u.canRedo) [u redo]; else KKSend(NSSelectorFromString(@"redo:")); }
    else if ([aid isEqualToString:@"clearAll"]) {
        if (!ti) return;
        NSString *all = KKAllText(ti);
        if (all.length) { gLastCleared = all; KKReplace(ti, KKAllRange(ti), @""); }
    }
    else if ([aid isEqualToString:@"restoreInput"]) {
        NSString *s = gLastCleared ?: gLastBeforeAI;
        if (s.length) KKInsert(s); else KKToast(@"没有可恢复的内容");
    }
    else if ([aid isEqualToString:@"deleteForward"]) {
        if (!ti || !KKSel(ti)) return;
        UITextRange *r = KKSel(ti);
        if (r.isEmpty) { UITextPosition *e = [ti positionFromPosition:r.start offset:1]; if (!e) return; r = [ti textRangeFromPosition:r.start toPosition:e]; }
        KKReplace(ti, r, @"");
    }
    else if ([aid isEqualToString:@"deleteWord"]) {
        if (!ti || !KKSel(ti)) return;
        UITextRange *r = KKSel(ti);
        if (r.isEmpty) {
            UITextPosition *b = KKBoundary(ti, r.start, UITextGranularityWord, UITextStorageDirectionBackward);
            if ([ti comparePosition:b toPosition:r.start] == NSOrderedSame) b = [ti positionFromPosition:r.start offset:-1];
            if (!b) return;
            r = [ti textRangeFromPosition:b toPosition:r.start];
        }
        KKReplace(ti, r, @"");
    }
    else if ([aid isEqualToString:@"deleteToLineStart"]) {
        if (!ti || !KKSel(ti)) return;
        UITextPosition *c = KKSel(ti).start;
        UITextPosition *b = KKBoundary(ti, c, UITextGranularityLine, UITextStorageDirectionBackward);
        if ([ti comparePosition:b toPosition:c] == NSOrderedSame) b = [ti positionFromPosition:c offset:-1];
        if (b) KKReplace(ti, [ti textRangeFromPosition:b toPosition:c], @"");
    }
    else if ([aid isEqualToString:@"newline"]) {
        // 直接写进输入框，不经过键盘回车（聊天 App 里不会触发发送）
        if (ti && KKSel(ti)) KKReplace(ti, KKSel(ti), @"\n"); else KKInsert(@"\n");
    }
    else if ([aid isEqualToString:@"send"]) KKInsert(@"\n");

    else if ([aid isEqualToString:@"cursorLeft"]) KKMove(UITextLayoutDirectionLeft, NO);
    else if ([aid isEqualToString:@"cursorRight"]) KKMove(UITextLayoutDirectionRight, NO);
    else if ([aid isEqualToString:@"cursorUp"]) KKMove(UITextLayoutDirectionUp, NO);
    else if ([aid isEqualToString:@"cursorDown"]) KKMove(UITextLayoutDirectionDown, NO);
    else if ([aid isEqualToString:@"prevWord"]) { if (ti && KKSel(ti)) { UITextPosition *c = KKSel(ti).start; UITextPosition *p = KKBoundary(ti, c, UITextGranularityWord, UITextStorageDirectionBackward); if ([ti comparePosition:p toPosition:c] == NSOrderedSame) p = [ti positionFromPosition:c offset:-1]; if (p) KKCaret(ti, p); } }
    else if ([aid isEqualToString:@"nextWord"]) { if (ti && KKSel(ti)) { UITextPosition *c = KKSel(ti).end; UITextPosition *p = KKBoundary(ti, c, UITextGranularityWord, UITextStorageDirectionForward); if ([ti comparePosition:p toPosition:c] == NSOrderedSame) p = [ti positionFromPosition:c offset:1]; if (p) KKCaret(ti, p); } }
    else if ([aid isEqualToString:@"lineStart"]) { if (ti && KKSel(ti)) KKCaret(ti, KKBoundary(ti, KKSel(ti).start, UITextGranularityLine, UITextStorageDirectionBackward)); }
    else if ([aid isEqualToString:@"lineEnd"]) { if (ti && KKSel(ti)) KKCaret(ti, KKBoundary(ti, KKSel(ti).end, UITextGranularityLine, UITextStorageDirectionForward)); }
    else if ([aid isEqualToString:@"docStart"]) { if (ti) KKCaret(ti, ti.beginningOfDocument); }
    else if ([aid isEqualToString:@"docEnd"]) { if (ti) KKCaret(ti, ti.endOfDocument); }

    else if ([aid isEqualToString:@"uppercase"]) KKTransform(^NSString *(NSString *t) { return t.uppercaseString; });
    else if ([aid isEqualToString:@"lowercase"]) KKTransform(^NSString *(NSString *t) { return t.lowercaseString; });
    else if ([aid isEqualToString:@"capitalize"]) KKTransform(^NSString *(NSString *t) { return t.capitalizedString; });
    else if ([aid isEqualToString:@"toTraditional"]) KKTransform(^NSString *(NSString *t) { return [t stringByApplyingTransform:@"Hans-Hant" reverse:NO] ?: t; });
    else if ([aid isEqualToString:@"toSimplified"]) KKTransform(^NSString *(NSString *t) { return [t stringByApplyingTransform:@"Hant-Hans" reverse:NO] ?: t; });
    else if ([aid isEqualToString:@"bold"]) KKSend(@selector(toggleBoldface:));
    else if ([aid isEqualToString:@"italic"]) KKSend(@selector(toggleItalics:));
    else if ([aid isEqualToString:@"underline"]) KKSend(@selector(toggleUnderline:));

    else if ([aid isEqualToString:@"insertDate"] || [aid isEqualToString:@"insertTime"]) {
        static NSDateFormatter *f;
        if (!f) f = [NSDateFormatter new];
        NSString *fmt = KKS([aid isEqualToString:@"insertDate"] ? @"DateFormat" : @"TimeFormat");
        if (!fmt.length) fmt = @"yyyy-MM-dd";
        if (![f.dateFormat isEqualToString:fmt]) f.dateFormat = fmt;
        KKInsert([f stringFromDate:[NSDate date]]);
    }
    else if ([aid hasPrefix:@"text"] && aid.length == 5) {
        NSString *s = KKS([NSString stringWithFormat:@"Text%@", [aid substringFromIndex:4]]);
        if (s.length) KKInsert([s stringByReplacingOccurrencesOfString:@"\\n" withString:@"\n"]);
        else KKToast(@"这条自定义文本还没设置");
    }

    else if ([aid isEqualToString:@"calculator"]) {
        if (!ti) return;
        UITextRange *r = KKSel(ti);
        NSString *expr = KKSelectedText(ti);
        if (!expr.length) {
            // 没选中：取光标所在行
            UITextPosition *c = r.start;
            UITextPosition *b = KKBoundary(ti, c, UITextGranularityLine, UITextStorageDirectionBackward);
            r = [ti textRangeFromPosition:b toPosition:c];
            expr = KKText(ti, r);
        }
        NSString *res = KKCalc(expr);
        if (!res) { KKToast(@"算不出来，选中一个算式再试"); return; }
        NSString *e = [expr stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        KKReplace(ti, r, [NSString stringWithFormat:@"%@%@%@", e, [e hasSuffix:@"="] ? @"" : @"=", res]);
    }
    else if ([aid isEqualToString:@"translate"]) {
        KKAsyncReplace(@"翻译中…", ^(NSString *text, void (^finish)(NSString *, NSString *)) {
            NSString *tl = KKS(@"TranslateTarget");
            if (!tl.length || [tl isEqualToString:@"auto"]) tl = KKHasCJK(text) ? @"en" : @"zh-CN";
            NSInteger eng = [KKP(@"TranslateEngine") integerValue];
            BOOL useAI = eng == 1 || (eng == 0 && KKSecret(@"AIKey").length);
            if (useAI) {
                NSString *sys = [NSString stringWithFormat:@"You are a translator. Translate the user's text into %@. Output only the translation.", tl];
                KKChat(sys, text, finish);
            } else KKGoogleTranslate(text, tl, finish);
        });
    }
    else if ([aid isEqualToString:@"ai"] || [aid isEqualToString:@"ai2"]) {
        BOOL reply = [aid isEqualToString:@"ai2"];
        NSString *prompt = KKS(reply ? @"AI2Prompt" : @"AIPrompt");
        if (reply) {
            // AI 回复：用剪贴板里的消息（聊天里先复制对方的话）或选中文字
            NSString *src = ti ? KKSelectedText(ti) : @"";
            if (!src.length) src = UIPasteboard.generalPasteboard.string ?: @"";
            if (!src.length) { KKToast(@"先复制对方的消息"); return; }
            if (!KKNetBegin()) return;
            KKToast(@"AI 思考中…");
            KKChat(prompt, src, ^(NSString *out, NSString *err) { KKNetEnd(); if (out.length) KKInsert(out); else KKToast(err ?: @"没有结果"); });
            return;
        }
        BOOL append = [KKP(@"AIOutput") integerValue] == 1;
        KKAsyncReplace(@"AI 处理中…", ^(NSString *text, void (^finish)(NSString *, NSString *)) {
            KKChat(prompt, text, ^(NSString *out, NSString *err) {
                finish(append && out.length ? [NSString stringWithFormat:@"%@\n%@", text, out] : out, err);
            });
        });
    }
    else if ([aid isEqualToString:@"script"]) {
        __block NSString *jsErr = nil;
        KKTransform(^NSString *(NSString *t) {
            JSContext *ctx = KKScriptContext();
            ctx.exceptionHandler = ^(JSContext *c, JSValue *ex) { jsErr = ex.toString ?: @"未知错误"; };
            ctx[@"clipboard"] = UIPasteboard.generalPasteboard.string ?: @"";
            // 包在函数作用域里执行：复用同一个 JSContext 时顶层 let/const 不会重复声明报错
            NSString *src = [NSString stringWithFormat:@"(function(){\n%@\n;return (typeof main === 'function') ? main : undefined;})()", KKSecret(@"Script")];
            JSValue *fn = [ctx evaluateScript:src];
            if (jsErr || fn.isUndefined || fn.isNull) { if (!jsErr) jsErr = @"脚本里没有 main(text) 函数"; return t; }
            JSValue *v = [fn callWithArguments:@[t]];
            if (jsErr || v.isUndefined || v.isNull) return t;
            return v.toString;
        });
        if (jsErr) {
            if (gJSTimedOut) { jsErr = @"运行超过 2 秒，已停止"; gScriptCtx = nil; }
            KKToast([@"脚本出错：" stringByAppendingString:jsErr]);
        }
        gJSTimedOut = NO;
    }
    else if ([aid isEqualToString:@"define"]) {
        NSString *term = ti ? KKSelectedText(ti) : @"";
        if (!term.length && ti) { KKSelectGranularity(UITextGranularityWord); term = KKSelectedText(ti); }
        if (!term.length) { KKToast(@"先选中一个词"); return; }
        UIReferenceLibraryViewController *rv = [[UIReferenceLibraryViewController alloc] initWithTerm:term];
        [KKTopVC() presentViewController:rv animated:YES completion:nil];
    }
    else if ([aid isEqualToString:@"menu"]) KKPresentMenu();

    else if ([aid isEqualToString:@"dismiss"]) {
        if (![fr resignFirstResponder]) { UIKeyboardImpl *impl = [%c(UIKeyboardImpl) activeInstance]; if ([impl respondsToSelector:@selector(dismissKeyboard)]) [impl dismissKeyboard]; }
    }
    else if ([aid isEqualToString:@"nextKeyboard"] || [aid isEqualToString:@"prevKeyboard"]) {
        BOOL next = [aid isEqualToString:@"nextKeyboard"];
        UIInputSwitcherView *sw = [%c(UIInputSwitcherView) respondsToSelector:@selector(sharedInstance)] ? [%c(UIInputSwitcherView) sharedInstance] : nil;
        SEL s = next ? @selector(selectNextInputMode) : @selector(selectPreviousInputMode);
        if ([sw respondsToSelector:s]) ((void (*)(id, SEL))objc_msgSend)(sw, s);
        else {
            UIKeyboardImpl *impl = [%c(UIKeyboardImpl) activeInstance];
            SEL s2 = NSSelectorFromString(@"setInputModeToNextInPreferredList");
            if ([impl respondsToSelector:s2]) ((void (*)(id, SEL))objc_msgSend)(impl, s2);
        }
    }
    else if ([aid isEqualToString:@"dictation"]) {
        Class dc = NSClassFromString(@"UIDictationController");
        id c = [dc respondsToSelector:@selector(sharedInstance)] ? ((id (*)(id, SEL))objc_msgSend)(dc, @selector(sharedInstance)) : nil;
        BOOL done = NO;
        for (NSString *n in @[@"switchToDictationInputMode", @"startDictation", @"startDictationFromKeyboard"]) {
            SEL s = NSSelectorFromString(n);
            if ([c respondsToSelector:s]) { ((void (*)(id, SEL))objc_msgSend)(c, s); done = YES; break; }
        }
        if (!done) KKToast(@"这台设备不支持从这里开听写");
    }
    else if ([aid isEqualToString:@"numpad"]) {
        if ([fr respondsToSelector:@selector(setKeyboardType:)] && [fr respondsToSelector:@selector(keyboardType)]) {
            UIKeyboardType t = ((UIKeyboardType (*)(id, SEL))objc_msgSend)(fr, @selector(keyboardType));
            UIKeyboardType n = (t == UIKeyboardTypeNumberPad || t == UIKeyboardTypeNumbersAndPunctuation) ? UIKeyboardTypeDefault : UIKeyboardTypeNumbersAndPunctuation;
            ((void (*)(id, SEL, UIKeyboardType))objc_msgSend)(fr, @selector(setKeyboardType:), n);
            [fr reloadInputViews];
        }
    }
    else if ([aid isEqualToString:@"autocorrect"] || [aid isEqualToString:@"autocap"]) {
        BOOL ac = [aid isEqualToString:@"autocorrect"];
        NSString *k = ac ? @"KeyboardAutocorrection" : @"KeyboardAutocapitalization";
        TIPreferencesController *pc = [%c(TIPreferencesController) sharedPreferencesController];
        if (!pc) { KKToast(@"不支持"); return; }
        id cur = [pc valueForPreferenceKey:k];
        BOOL on = cur ? ![cur boolValue] : NO;
        [pc setValue:@(on) forPreferenceKey:k];
        KKToast([NSString stringWithFormat:@"%@已%@", ac ? @"自动纠错" : @"自动大写", on ? @"开启" : @"关闭"]);
    }
    else if ([aid isEqualToString:@"toggleToolbar"]) { gToolbarHidden = !gToolbarHidden; KKApplyToolbarVisibility(); }
}

static CGRect gKBFrame;   // 键盘在屏幕上的位置

static UIWindow *KKTopWindow(void) {
    UIWindow *best = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (w.hidden || w.alpha < 0.01) continue;
            if (!best || w.windowLevel >= best.windowLevel) best = w;
        }
    }
    return best;
}

@interface KKMenuView : UIView
@property (copy) NSArray *items;
@end
@implementation KKMenuView
- (void)dismiss {
    [UIView animateWithDuration:0.18 animations:^{ self.alpha = 0; } completion:^(BOOL f) { [self removeFromSuperview]; }];
}
- (void)pick:(UIButton *)b {
    NSString *aid = self.items[b.tag];
    [self dismiss];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ KKPerform(aid); });
}
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *v = [super hitTest:p withEvent:e];
    if (v == self) { [self dismiss]; return nil; }   // 点空白处关闭，触摸继续传下去
    return v;
}
@end

static void KKPresentMenu(void) {
    UIWindow *w = KKTopWindow();
    if (!w) return;
    for (UIView *v in w.subviews) if ([v isKindOfClass:KKMenuView.class]) { [(KKMenuView *)v dismiss]; return; }
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *aid in KKA(@"MenuItems")) if (![aid isEqualToString:@"menu"] && KKActionMap()[aid]) [items addObject:aid];
    if (!items.count) return;
    KKMenuView *mv = [[KKMenuView alloc] initWithFrame:w.bounds];
    mv.items = items;
    mv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    BOOL glass = KKB(@"GlassMenu");
    BOOL dark = w.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;

    // 横向胶囊：文字 + 细竖线分隔，放不下就横向滑动
    CGFloat H = 50, padX = 22, sepH = 22;
    UIFont *font = [UIFont systemFontOfSize:17 weight:UIFontWeightRegular];
    UIColor *textC = UIColor.labelColor;
    UIColor *sepC = dark ? [UIColor colorWithWhite:1 alpha:0.16] : [UIColor colorWithWhite:0 alpha:0.12];
    NSMutableArray *widths = [NSMutableArray array];
    CGFloat total = 0;
    for (NSString *aid in items) {
        CGFloat tw = ceil([KKActionMap()[aid][1] sizeWithAttributes:@{NSFontAttributeName: font}].width) + padX * 2;
        [widths addObject:@(tw)]; total += tw;
    }
    CGFloat maxW = w.bounds.size.width - 24;
    CGFloat W = MIN(total, maxW);
    CGFloat kbTop = CGRectIsEmpty(gKBFrame) ? w.bounds.size.height * 0.55 : [w convertRect:gKBFrame fromWindow:nil].origin.y;
    CGRect fr = CGRectMake(round((w.bounds.size.width - W) / 2), kbTop - H - 64, W, H);
    if (fr.origin.y < w.safeAreaInsets.top + 8) fr.origin.y = w.safeAreaInsets.top + 8;

    UIView *shadow = [[UIView alloc] initWithFrame:fr];
    shadow.userInteractionEnabled = NO;
    shadow.layer.shadowColor = UIColor.blackColor.CGColor;
    shadow.layer.shadowOpacity = glass ? 0 : (dark ? 0.45 : 0.14);   // 2.10.27：玻璃菜单不要阴影（IMG_3482 胶囊上方一块深色，推断是这层阴影）
    shadow.layer.shadowRadius = 18; shadow.layer.shadowOffset = CGSizeMake(0, 8);
    shadow.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:shadow.bounds cornerRadius:H / 2].CGPath;
    [mv addSubview:shadow];

    UIView *panel, *content;
    if (glass) {
        UIVisualEffectView *ev = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:dark ? UIBlurEffectStyleSystemUltraThinMaterialDark : UIBlurEffectStyleSystemUltraThinMaterialLight]];   // 2.10.27：超薄，透出后面
        panel = ev; content = ev.contentView;
        UIView *tint = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, H)];
        tint.backgroundColor = dark ? [UIColor colorWithWhite:0.22 alpha:0.12] : [UIColor colorWithWhite:1 alpha:0.12];
        tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [content addSubview:tint];
        // 2.10.27 Liquid Glass：上半顶部高光 + 内发光 + 上亮下弱的镜面边（同画面主题玻璃键）
        CAGradientLayer *hl = [CAGradientLayer layer];
        hl.frame = CGRectMake(0, 0, W, H);
        hl.colors = @[(id)[UIColor colorWithWhite:1 alpha:dark ? 0.16 : 0.35].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
        hl.endPoint = CGPointMake(0.5, 0.55);
        [content.layer addSublayer:hl];
        UIBezierPath *rp = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, W, H) cornerRadius:H / 2];
        for (int i = 0; i < 2; i++) {
            CAGradientLayer *eg = [CAGradientLayer layer];
            eg.frame = CGRectMake(0, 0, W, H);
            CGFloat a0 = i ? (dark ? 0.75 : 0.95) : (dark ? 0.18 : 0.30), a1 = i ? (dark ? 0.22 : 0.40) : 0.05;
            eg.colors = @[(id)[UIColor colorWithWhite:1 alpha:a0].CGColor, (id)[UIColor colorWithWhite:1 alpha:a1].CGColor];
            CAShapeLayer *m = [CAShapeLayer layer];
            m.frame = eg.bounds; m.path = rp.CGPath; m.fillColor = UIColor.clearColor.CGColor; m.strokeColor = UIColor.blackColor.CGColor;
            m.lineWidth = i ? 3 : 14;   // 边 1.5pt（一半在外被裁）/ 内发光约 7pt
            if (!i) { m.shadowColor = UIColor.blackColor.CGColor; m.shadowOpacity = 1; m.shadowRadius = 4; m.shadowOffset = CGSizeZero; m.strokeColor = [UIColor colorWithWhite:0 alpha:0.6].CGColor; }
            eg.mask = m;
            [content.layer addSublayer:eg];
        }
    } else {
        panel = [UIView new];
        panel.backgroundColor = dark ? [UIColor colorWithWhite:0.17 alpha:1] : [UIColor colorWithWhite:0.98 alpha:1];
        content = panel;
    }
    panel.frame = fr;
    panel.layer.cornerRadius = H / 2;
    panel.layer.cornerCurve = kCACornerCurveContinuous;
    panel.clipsToBounds = YES;
    panel.layer.borderWidth = glass ? 0 : 0.5;
    panel.layer.borderColor = (dark ? [UIColor colorWithWhite:1 alpha:0.10] : [UIColor colorWithWhite:1 alpha:0.7]).CGColor;

    UIScrollView *sv = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, W, H)];
    sv.showsHorizontalScrollIndicator = NO;
    sv.alwaysBounceHorizontal = total > W;
    sv.delaysContentTouches = NO;
    CGFloat x = 0;
    for (NSUInteger i = 0; i < items.count; i++) {
        CGFloat bw = [widths[i] doubleValue];
        if (i > 0) {
            UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(x - 0.5, (H - sepH) / 2, 1 / UIScreen.mainScreen.scale, sepH)];
            sep.backgroundColor = sepC; [sv addSubview:sep];
        }
        UIButton *bt = [UIButton buttonWithType:UIButtonTypeCustom];
        bt.tag = i;
        bt.frame = CGRectMake(x, 0, bw, H);
        [bt setTitle:KKActionMap()[items[i]][1] forState:UIControlStateNormal];
        [bt setTitleColor:textC forState:UIControlStateNormal];
        [bt setTitleColor:[textC colorWithAlphaComponent:0.35] forState:UIControlStateHighlighted];
        bt.titleLabel.font = font;
        [bt addTarget:mv action:@selector(pick:) forControlEvents:UIControlEventTouchUpInside];
        [sv addSubview:bt];
        x += bw;
    }
    sv.contentSize = CGSizeMake(x, H);
    [content addSubview:sv];
    [mv addSubview:panel];

    mv.alpha = 0;
    panel.transform = CGAffineTransformMakeScale(0.9, 0.9);
    shadow.transform = panel.transform;
    [w addSubview:mv];
    [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0.6 options:0 animations:^{
        mv.alpha = 1; panel.transform = CGAffineTransformIdentity; shadow.transform = CGAffineTransformIdentity;
    } completion:nil];
}

#pragma mark - 颜色（每代设置算一次）

// iOS 26 风格默认色（2.9.5，按 iOS 26 真机截图取色）：浅色 底 #DEDFE4，所有按键（含功能键、空格）白 #FFFFFF，回车蓝 #007AFF；
// 深色 底 #2A2A2C，按键 #3E3E40，回车 #0A84FF。「功能键颜色：灰色」时功能键浅 #AEB3BD / 深 #2C2C2E（全部不透明）
static UIColor *KKRGB(int hex) { return [UIColor colorWithRed:((hex >> 16) & 255) / 255.0 green:((hex >> 8) & 255) / 255.0 blue:(hex & 255) / 255.0 alpha:1]; }
static UIColor *KKOpaque(UIColor *c) { CGFloat r = 0, g = 0, b = 0, a = 1; [c getRed:&r green:&g blue:&b alpha:&a]; return [UIColor colorWithRed:r green:g blue:b alpha:1]; }
// 半透明色先叠在底色上，得到不透明色（iOS 15 上半透明键色会画成黑键）
static UIColor *KKBlend(UIColor *c, UIColor *base) {
    CGFloat r = 0, g = 0, b = 0, a = 1, R = 0, G = 0, B = 0, A = 1;
    [c getRed:&r green:&g blue:&b alpha:&a];
    [base getRed:&R green:&G blue:&B alpha:&A];
    if (a >= 0.999) return [UIColor colorWithRed:r green:g blue:b alpha:1];
    return [UIColor colorWithRed:r * a + R * (1 - a) green:g * a + G * (1 - a) blue:b * a + B * (1 - a) alpha:1];
}
// 键盘底色（不透明）：配色里的键盘底色 > iOS 26 风格底色 > 原玻璃着色
static UIColor *KKBaseColor(BOOL dark) {
    UIColor *bg = (KKOn() && KKB(@"ColorsEnabled")) ? KKHexColor(KKS(dark ? @"KbBgD" : @"KbBgL")) : nil;
    if (bg) return KKOpaque(bg);
    if (gStyle26) return dark ? KKRGB(0x2A2A2C) : KKRGB(0xDEDFE4);
    return dark ? [UIColor colorWithWhite:0.10 alpha:1] : [UIColor colorWithRed:0.82 green:0.84 blue:0.87 alpha:1];
}

#pragma mark - 图片主题（2.9.5）

// 背景图铺在键盘面板 + 候选栏（工具栏那一行）后面，按同一张图的不同部分显示（窗口坐标统一换算）。
// 按键颜色不用真半透明（iOS 15 上半透明键色会画成黑键）：取按键正下方那块图的平均色，和白色玻璃预混成不透明色。
static CGImageRef gPicCG;            // 当前背景图（已缩放 / 模糊）
static NSString *gPicKey;
static CGSize gPicSize;
static uint8_t gPicGrid[32 * 24 * 4];   // 32x24 平均色网格，给按键取色
static BOOL gPicGridOK;
static BOOL gKBAnimating;
static __weak UIKeyboardLayoutStar *gStar;   // 2.9.21：当前键盘（取最上一排键的位置）
static CGFloat gPanelUp;            // 2.9.18：键盘面板往上铺到候选栏顶的高度（0 = 没铺）
static __weak UIView *gPicPanel;   // 2.9.13：铺图片的键盘面板（图片区域扩了要让它重排）
static __weak UIView *gMaskView;   // 2.9.14：切了顶部圆角遮罩的那个视图
static CGRect gPicU, gPicKB;         // 窗口坐标：图片铺满的区域（候选栏顶到屏幕底）/ 键盘面板（按键）区域
static NSString *gPicGeo = @"";
static void KKRedrawKeyplanes(void);
static void KKRefreshGlyphs(void);

static NSString *KKPicPath(void) {
    if (gPicTheme == 200) return jbroot(KKBGFILE);
    for (NSArray *e in KKPicThemes()) if ([e[0] integerValue] == gPicTheme) return jbroot([NSString stringWithFormat:@"%@/%@.jpg", KKTHEMEDIR, e[2]]);
    return nil;
}
static void KKPicComputeAccent(void);
static BOOL KKPicLoad(void) {
    if (!gPicTheme || !gPicLock) return NO;
    @synchronized (gPicLock) {
        NSString *path = KKPicPath();
        double blur = MIN(MAX(KKD(@"BgBlur"), 0), 40);
        NSString *key = [NSString stringWithFormat:@"%@|%@|%.0f", path, KKP(@"BgStamp"), blur];
        if (gPicKey && [gPicKey isEqualToString:key]) return gPicCG != NULL;
        gPicKey = key;
        if (gPicCG) { CGImageRelease(gPicCG); gPicCG = NULL; }
        gPicGridOK = NO;
        @try {
            UIImage *img = path ? [UIImage imageWithContentsOfFile:path] : nil;
            CGImageRef src = img.CGImage;
            if (!src) return NO;
            size_t w = CGImageGetWidth(src), h = CGImageGetHeight(src);
            if (!w || !h) return NO;
            double sc = MIN(1.0, 1179.0 / (double)w);
            size_t W = MAX((size_t)1, (size_t)lround(w * sc)), H = MAX((size_t)1, (size_t)lround(h * sc));
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            CGContextRef ctx = CGBitmapContextCreate(NULL, W, H, 8, 0, cs, kCGImageAlphaNoneSkipLast);
            CGImageRef base = NULL;
            if (ctx) {
                CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
                CGContextDrawImage(ctx, CGRectMake(0, 0, W, H), src);
                base = CGBitmapContextCreateImage(ctx);
                CGContextRelease(ctx);
            }
            if (base && blur > 0.5) {
                CIImage *ci = [CIImage imageWithCGImage:base];
                CIFilter *f = [CIFilter filterWithName:@"CIGaussianBlur"];
                if (ci && f) {
                    [f setValue:[ci imageByClampingToExtent] forKey:kCIInputImageKey];
                    [f setValue:@(blur * 2) forKey:kCIInputRadiusKey];
                    CIImage *out = [f.outputImage imageByCroppingToRect:ci.extent];
                    static CIContext *cictx; if (!cictx) cictx = [CIContext contextWithOptions:nil];
                    CGImageRef b = out ? [cictx createCGImage:out fromRect:ci.extent] : NULL;
                    if (b) { CGImageRelease(base); base = b; }
                }
            }
            if (base) {
                gPicCG = base; gPicSize = CGSizeMake(W, H);
                CGContextRef g = CGBitmapContextCreate(gPicGrid, 32, 24, 8, 32 * 4, cs, kCGImageAlphaNoneSkipLast);
                if (g) {
                    CGContextSetInterpolationQuality(g, kCGInterpolationHigh);
                    CGContextDrawImage(g, CGRectMake(0, 0, 32, 24), base);
                    CGContextRelease(g);
                    gPicGridOK = YES;
                    KKPicComputeAccent();
                    // 自定义背景图：按平均亮度判断深浅（深图用深色玻璃 + 白字）
                    if (gPicTheme == 200) {
                        double sum = 0;
                        for (int i = 0; i < 32 * 24; i++) sum += 0.2126 * gPicGrid[i * 4] + 0.7152 * gPicGrid[i * 4 + 1] + 0.0722 * gPicGrid[i * 4 + 2];
                        gPicCustomDark = sum / (32 * 24) < 140;
                        gPicDark = gPicCustomDark;
                    }
                }
            }
            CGColorSpaceRelease(cs);
        } @catch (NSException *e) {}
        return gPicCG != NULL;
    }
}
// 图片区域没量到之前的估计：屏幕底部 300pt
static void KKPicAreas(CGRect *U, CGRect *KB) {
    CGRect u = gPicU, kb = gPicKB;
    if (CGRectIsEmpty(u) || CGRectIsEmpty(kb)) {
        CGRect sb = UIScreen.mainScreen.bounds;
        kb = CGRectMake(0, sb.size.height - 260, sb.size.width, 260);
        u = CGRectMake(0, sb.size.height - 305, sb.size.width, 305);
    }
    *U = u; *KB = kb;
}
// 图片按「铺满」(aspect fill) 放进区域 U 后的位置
static CGRect KKPicDrawRect(CGRect U) {
    if (gPicSize.width < 1 || gPicSize.height < 1) return U;
    CGFloat s = MAX(U.size.width / gPicSize.width, U.size.height / gPicSize.height);
    CGFloat dw = gPicSize.width * s, dh = gPicSize.height * s;
    return CGRectMake(CGRectGetMidX(U) - dw / 2, CGRectGetMidY(U) - dh / 2, dw, dh);
}
static CGRect KKPicContentsRect(CGRect win) {
    CGRect U, KB; KKPicAreas(&U, &KB);
    CGRect D = KKPicDrawRect(U);
    if (D.size.width < 1 || D.size.height < 1) return CGRectMake(0, 0, 1, 1);
    return CGRectMake((win.origin.x - D.origin.x) / D.size.width, (win.origin.y - D.origin.y) / D.size.height, win.size.width / D.size.width, win.size.height / D.size.height);
}
static CGFloat KKPicOpacity(void) { double o = KKD(@"BgOpacity"); if (o <= 0) o = 100; return MIN(MAX(o / 100.0, 0.2), 1.0); }
// 某个按键（键盘平面坐标）正下方图片的平均色，和白色玻璃预混成不透明色
// 2.10.3：「奶油渐变」画面主题（用户在预览图里选定）：从图里提一个主色，按键上浅下深渐变、功能键深一档、回车主色渐变、
// 整个键盘叠一层主色、工具栏图标用主色
static double gPicAcc[3]; static BOOL gPicAccOK; static NSInteger gPicAccGen;
static UIColor *KKMix(UIColor *a, UIColor *b, CGFloat t) {
    CGFloat r1 = 0, g1 = 0, b1 = 0, a1 = 1, r2 = 0, g2 = 0, b2 = 0, a2 = 1;
    [a getRed:&r1 green:&g1 blue:&b1 alpha:&a1]; [b getRed:&r2 green:&g2 blue:&b2 alpha:&a2];
    return [UIColor colorWithRed:r1 + (r2 - r1) * t green:g1 + (g2 - g1) * t blue:b1 + (b2 - b1) * t alpha:1];
}
static void KKPicComputeAccent(void) {
    double binS[12] = {0}, binR[12] = {0}, binG[12] = {0}, binB[12] = {0};
    for (int i = 0; i < 32 * 24; i++) {
        double r = gPicGrid[i * 4] / 255.0, g = gPicGrid[i * 4 + 1] / 255.0, b = gPicGrid[i * 4 + 2] / 255.0;
        double mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b)), l = (mx + mn) / 2, d = mx - mn;
        if (d < 0.02) continue;
        double sat = d / (1 - fabs(2 * l - 1) + 1e-6);
        double h = mx == r ? fmod((g - b) / d, 6) : mx == g ? (b - r) / d + 2 : (r - g) / d + 4;
        if (h < 0) h += 6;
        int bin = MIN(11, (int)(h * 2));
        double w = pow(MIN(sat, 1), 1.5) * (1 - fabs(l - 0.5));
        binS[bin] += w; binR[bin] += r * w; binG[bin] += g * w; binB[bin] += b * w;
    }
    int best = -1; double bs = 0;
    for (int k = 0; k < 12; k++) if (binS[k] > bs) { bs = binS[k]; best = k; }
    UIColor *c;
    if (best < 0) c = gPicDark ? KKRGB(0x5E7FB8) : KKRGB(0x4A78C2);
    else {
        UIColor *raw = [UIColor colorWithRed:binR[best] / bs green:binG[best] / bs blue:binB[best] / bs alpha:1];
        CGFloat h = 0, sa = 0, br = 0, al = 1; [raw getHue:&h saturation:&sa brightness:&br alpha:&al];
        sa = MIN(MAX(sa, 0.60), 0.80); br = gPicDark ? 0.74 : 0.66;   // 2.10.16：对照预览左列取色，原来太灰
        c = [UIColor colorWithHue:h saturation:sa brightness:br alpha:1];
    }
    CGFloat r = 0, g = 0, b = 0, a = 1; [c getRed:&r green:&g blue:&b alpha:&a];
    gPicAcc[0] = r; gPicAcc[1] = g; gPicAcc[2] = b; gPicAccOK = YES; gPicAccGen++;
}
static UIColor *KKPicAccent(void) { return gPicAccOK ? [UIColor colorWithRed:gPicAcc[0] green:gPicAcc[1] blue:gPicAcc[2] alpha:1] : nil; }
// 按键渐变两端：func 功能键（深一档）；返回 @[上, 下]
static NSArray *KKPicKeyGrad(BOOL func) {
    UIColor *ac = KKPicAccent(); if (!ac) return nil;
    UIColor *W = UIColor.whiteColor, *K = UIColor.blackColor;
    (void)func; (void)K;   // 2.10.18：用户（IMG_3468–3471）要功能键 / 回车和中间字母键同一种浅色渐变   // 用户确认要预览图左列：功能键深一档
    return gPicDark ? @[KKMix(ac, W, 0.10), KKMix(ac, K, 0.40)] : @[KKMix(ac, W, 0.80), KKMix(ac, W, 0.70)];
}
static UIColor *KKPicCharFg(void) { UIColor *ac = KKPicAccent(); return (gPicDark || !ac) ? UIColor.whiteColor : KKMix(ac, UIColor.blackColor, 0.70); }
static UIColor *KKPicKeyColor(CGRect f, BOOL greyFunc) {
    if (!KKPicLoad() || !gPicGridOK) return nil;
    CGRect U, KB; KKPicAreas(&U, &KB);
    CGRect D = KKPicDrawRect(U);
    CGRect k = CGRectMake(KB.origin.x + f.origin.x, KB.origin.y + f.origin.y, MAX(f.size.width, 1), MAX(f.size.height, 1));
    // 网格坐标（网格第 0 行是图片顶部：位图上下颠倒存放，CG 位图行 0 在上）
    double x0 = (k.origin.x - D.origin.x) / D.size.width * 32, x1 = (CGRectGetMaxX(k) - D.origin.x) / D.size.width * 32;
    double y0 = (k.origin.y - D.origin.y) / D.size.height * 24, y1 = (CGRectGetMaxY(k) - D.origin.y) / D.size.height * 24;
    int ix0 = MAX(0, MIN(31, (int)floor(x0))), ix1 = MAX(ix0, MIN(31, (int)ceil(x1) - 1));
    int iy0 = MAX(0, MIN(23, (int)floor(y0))), iy1 = MAX(iy0, MIN(23, (int)ceil(y1) - 1));
    double r = 0, g = 0, b = 0; int n = 0;
    for (int y = iy0; y <= iy1; y++) for (int x = ix0; x <= ix1; x++) {
        const uint8_t *p = gPicGrid + (y * 32 + x) * 4;
        r += p[0]; g += p[1]; b += p[2]; n++;
    }
    if (!n) return nil;
    r /= n * 255.0; g /= n * 255.0; b /= n * 255.0;
    // 背景图不透明度：图片叠在底色上
    CGFloat op = KKPicOpacity(), R = 0, G = 0, B = 0, A = 1;
    [KKBaseColor(gPicDark) getRed:&R green:&G blue:&B alpha:&A];
    r = r * op + R * (1 - op); g = g * op + G * (1 - op); b = b * op + B * (1 - op);
    // 玻璃：亮图白 60%，暗图白 22%（功能键选灰色时淡一些）
    double a = gPicDark ? (greyFunc ? 0.12 : 0.22) : (greyFunc ? 0.40 : 0.60);
    r = a + r * (1 - a); g = a + g * (1 - a); b = a + b * (1 - a);
    // 量化，减少不同颜色数（渐变对象 / 缓存图更少）
    #define KKQ(v) (MIN(252, (int)lround((v) * 255 / 4.0) * 4) / 255.0)
    return [UIColor colorWithRed:KKQ(r) green:KKQ(g) blue:KKQ(b) alpha:1];
    #undef KKQ
}
// 2.9.9：工具栏（图片区域顶部一行）/ 底栏（屏幕底部一条）那块图片叠上按钮玻璃后的亮度 → 选深 / 白图标
static NSInteger gToneGen = -1; static int gToneTB = -1, gToneDock = -1; static NSString *gToneGeo;
static int KKPicToneFor(CGRect win) {
    if (!gPicTheme || !KKPicLoad() || !gPicGridOK) return -1;
    CGRect U, KB; KKPicAreas(&U, &KB);
    CGRect D = KKPicDrawRect(U);
    if (D.size.width < 1 || D.size.height < 1) return -1;
    int ix0 = MAX(0, MIN(31, (int)floor((win.origin.x - D.origin.x) / D.size.width * 32))), ix1 = MAX(ix0, MIN(31, (int)ceil((CGRectGetMaxX(win) - D.origin.x) / D.size.width * 32) - 1));
    int iy0 = MAX(0, MIN(23, (int)floor((win.origin.y - D.origin.y) / D.size.height * 24))), iy1 = MAX(iy0, MIN(23, (int)ceil((CGRectGetMaxY(win) - D.origin.y) / D.size.height * 24) - 1));
    double lum = 0; int n = 0;
    for (int y = iy0; y <= iy1; y++) for (int x = ix0; x <= ix1; x++) {
        const uint8_t *p = gPicGrid + (y * 32 + x) * 4;
        lum += (0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]) / 255.0; n++;
    }
    if (!n) return -1;
    lum /= n;
    CGFloat op = KKPicOpacity(), R = 0, G = 0, B = 0, A = 1;
    [KKBaseColor(gPicDark) getRed:&R green:&G blue:&B alpha:&A];
    lum = lum * op + (0.2126 * R + 0.7152 * G + 0.0722 * B) * (1 - op);
    double a = gPicDark ? 0.22 : 0.60;   // 按钮玻璃（和 KKPillColors 一致）
    lum = a + lum * (1 - a);
    return lum > 0.58 ? 1 : 0;
}
static int KKPicGlyphTone(BOOL dock) {
    if (!gPicTheme) return -1;
    if (gToneGen != gPrefsGen || ![gToneGeo ?: @"" isEqualToString:gPicGeo ?: @""]) {
        gToneGen = gPrefsGen; gToneGeo = gPicGeo;
        CGRect U, KB; KKPicAreas(&U, &KB);
        gToneTB = KKPicToneFor(CGRectMake(U.origin.x, U.origin.y, U.size.width, MIN(50, U.size.height)));
        gToneDock = KKPicToneFor(CGRectMake(U.origin.x, CGRectGetMaxY(U) - 50, U.size.width, 50));
    }
    return dock ? gToneDock : gToneTB;
}
// 量到图片 / 面板在窗口里的位置；变了就让键盘按新位置重新取色重画
static void KKPicSetGeometry(CGRect U, CGRect KB) {
    NSString *geo = [NSString stringWithFormat:@"p%.0f_%.0f_%.0f_%.0f_%.0f", U.origin.y, U.size.width, U.size.height, KB.origin.y, KB.size.height];
    gPicU = U; gPicKB = KB;
    if ([geo isEqualToString:gPicGeo]) return;
    gPicGeo = geo;
    dispatch_async(dispatch_get_main_queue(), ^{
        @try { [[%c(UIKeyboardCache) sharedInstance] purge]; } @catch (NSException *e) {}
        KKRedrawKeyplanes();
        KKRefreshGlyphs();   // 2.9.9：图片位置变了，工具栏 / 底栏图标按新位置的亮度重新取色
    });
}
// 2.9.13：候选栏 / 工具栏那行的底自己报上来的顶边（窗口坐标）及当时面板顶。面板量图片区域时，
// 只要面板顶没变就把图片区域顶抬到这里——不再依赖 gAV / 窗口判断，判不中时那一行只能拉伸图片边缘（竖纹、色块和下面分开）
static CGFloat gPicAboveTop = CGFLOAT_MAX, gPicAboveFor = -1;
// 给一个容器（键盘面板 / 候选栏底）铺上背景图的对应部分（tag 3）
static void KKPicApply(UIView *container) {
    if (!container) return;
    UIView *pv = [container viewWithTag:3];
    BOOL want = gPicTheme && KKPicLoad();
    if (!want) { if (pv) { pv.hidden = YES; pv.layer.contents = nil; } return; }
    if (!pv) {
        pv = [UIView new]; pv.tag = 3; pv.userInteractionEnabled = NO; pv.clipsToBounds = YES;
        pv.layer.contentsGravity = kCAGravityResize;
        [container addSubview:pv];
    }
    [container bringSubviewToFront:pv];
    pv.hidden = NO;
    pv.frame = container.bounds;
    if ((__bridge CGImageRef)pv.layer.contents != gPicCG) pv.layer.contents = (__bridge id)gPicCG;
    pv.alpha = KKPicOpacity();
    {   // 2.10.3：整块叠一层主色（奶油渐变）
        CALayer *tl = nil; for (CALayer *l in pv.layer.sublayers) if ([l.name isEqualToString:@"kktint"]) tl = l;
        UIColor *ac = KKPicAccent();
        if (ac) {
            if (!tl) { tl = [CALayer layer]; tl.name = @"kktint"; [pv.layer addSublayer:tl]; }
            [CATransaction begin]; [CATransaction setDisableActions:YES];
            tl.frame = pv.bounds;
            tl.backgroundColor = [(gPicDark ? ac : KKMix(ac, UIColor.whiteColor, 0.6)) colorWithAlphaComponent:0.35].CGColor;
            [CATransaction commit];
        } else if (tl) [tl removeFromSuperlayer];
    }
    if (!container.window) return;
    CGRect win = [container convertRect:container.bounds toView:nil];
    CGRect U, KB; KKPicAreas(&U, &KB);
    // 这一块在图片区域上方、紧挨着（候选栏 / 工具栏那行）：记下来并把图片区域往上扩，然后整体按新区域重算
    if (!CGRectIsEmpty(gPicU) && win.origin.y < gPicU.origin.y - 0.5 && CGRectGetMaxY(win) > gPicU.origin.y - 8 && win.size.height < 150) {
        gPicAboveTop = win.origin.y; gPicAboveFor = gPicKB.origin.y;
        CGRect nu = gPicU; nu.size.height += nu.origin.y - win.origin.y; nu.origin.y = win.origin.y;
        KKPicSetGeometry(nu, gPicKB);
        dispatch_async(dispatch_get_main_queue(), ^{ [gPicPanel setNeedsLayout]; });
    }
    pv.layer.contentsRect = KKPicContentsRect(win);
}
// iOS 26 风格的毛玻璃底：开着「毛玻璃底」、没开安全模式 / 降低透明度、没用图片主题
static BOOL KKBlurWanted(void) {
    return gStyle26 && !gSafeMode && !gPicTheme && !UIAccessibilityIsReduceTransparencyEnabled();
}
// 工具栏按钮的底色 / 图标色（动态色，每代设置只建一次）
static NSArray *KKPillColors(void) {
    static NSArray *cached; static NSInteger gen = -1;
    static NSInteger agen = -1;
    if (cached && gen == gPrefsGen && agen == gPicAccGen) return cached;
    agen = gPicAccGen;
    BOOL ce = KKB(@"ColorsEnabled");
    // 2.9.78：用户要工具栏 / 底栏按钮和字母键一样（同底色、同圆角、底部阴影）：取字母键的配色，不再跟功能键灰
    // 2.10.51：用户要工具栏 / 底栏不跟字符键自定义颜色走，保持默认（白 / #3E3E40）
    (void)ce; UIColor *fl = nil, *fd = nil, *tl = nil, *td = nil;
    BOOL s26 = gStyle26, grey = NO;
    // 图片主题：工具栏按钮是自己的 UIKit 视图，可以真半透明（不走键盘渲染，不会黑键），和按键一样的玻璃感
    UIColor *pic = gPicTheme ? [UIColor colorWithWhite:1 alpha:gPicDark ? (grey ? 0.12 : 0.22) : (grey ? 0.40 : 0.60)] : nil;
    NSArray *pg = gPicTheme ? KKPicKeyGrad(NO) : nil;   // 2.10.3：奶油渐变：工具栏按钮同字母键色，图标主色（暗图白）
    if (pg) pic = [UIColor colorWithWhite:1 alpha:gPicDark ? 0.10 : 0.25];   // 2.10.21：玻璃（UIKit 视图可真半透明），图标主色
    UIColor *picFg = pg ? (gPicDark ? UIColor.whiteColor : KKPicAccent()) : nil;
    // 2.10.20：第三方键盘时底栏按钮按默认主题（用户要，IMG_3473）：画面主题色只在系统键盘时用（取色时判断）
    UIColor *bg = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        if (pic && !KKExtKB()) return pic;
        BOOL dk = tc.userInterfaceStyle == UIUserInterfaceStyleDark;
        // iOS 26：工具栏按钮和按键同色（默认白 / 深色 #3E3E40）；功能键选「灰色」时用灰
        UIColor *bb = dk ? (fd ?: (s26 ? KKRGB(grey ? 0x2C2C2E : 0x3E3E40) : [UIColor colorWithRed:0.36 green:0.36 blue:0.37 alpha:0.92]))
                         : (fl ?: (s26 ? KKRGB(grey ? 0xAEB3BD : 0xFFFFFF) : [UIColor colorWithRed:0.67 green:0.69 blue:0.73 alpha:0.92]));
        if (KKB(@"GlassKeys") && !gPicTheme && !KKExtKB()) bb = dk ? KKMix(KKOpaque(bb), UIColor.whiteColor, 0.08) : KKMix(KKOpaque(bb), KKBaseColor(dk), 0.38);   // 2.10.81：和按键一样的假透明
        return bb;
    }];
    UIColor *fg = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        // 图片主题：候选栏可能被强制深色，按键盘真实外观选浅/深字色
        BOOL ext = KKExtKB();
        if (picFg && !ext) return picFg;
        BOOL dk = (gPicTheme && !ext) ? KKPicAppearanceDark(tc) : tc.userInterfaceStyle == UIUserInterfaceStyleDark;
        return (dk ? td : tl) ?: [KKGlyphColor() resolvedColorWithTraitCollection:tc];
    }];
    cached = @[bg, fg]; gen = gPrefsGen;
    return cached;
}
// 2.9.78：按键同款外形：圆角跟字母键（iOS 26 / 图片主题 8.5pt），底部 1pt 硬阴影（立体感）
static void KKKeyFace(UIView *v) {
    v.layer.cornerRadius = (gStyle26 || gPicTheme || KKB(@"KeyRound")) ? 8.5 : 5.5;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.layer.shadowColor = UIColor.blackColor.CGColor;
    v.layer.shadowOpacity = (gStyle26 || gPicTheme) ? 0 : 0.30;   // 2.10.21：iOS 26 无阴影
    BOOL glass = gPicTheme && !KKExtKB();
    BOOL g26 = !gPicTheme && !KKExtKB() && KKB(@"GlassKeys");   // 2.10.81：工具栏/底栏按钮同款玻璃边
    v.layer.borderWidth = glass ? 1.5 : 0;   // 2.10.84：g26 的边改由 KKButton layoutSubviews 画渐变边
    (void)g26; [v setNeedsLayout];
    BOOL dk = v.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    v.layer.borderColor = glass ? [UIColor colorWithWhite:1 alpha:gPicDark ? 0.45 : 0.95].CGColor : [UIColor colorWithWhite:1 alpha:dk ? 0.28 : 0.85].CGColor;
    v.layer.shadowOffset = CGSizeMake(0, 1);
    v.layer.shadowRadius = 0;
}

#pragma mark - 按钮

@interface KKButton : UIButton
@property (copy) NSString *actionID;
@property BOOL isDock;
@end
// 2.10.88：玻璃边抽成函数，底栏地球/右下角的垫块（普通 UIView）也用
static void KKGlassLayers(UIView *self) {
    if (!self) return;
    CALayer *L = self.layer;
    CAGradientLayer *glow = nil, *rim = nil, *dark = nil;
    for (CALayer *x in [L.sublayers copy]) {
        if ([x.name isEqualToString:@"kkGlow"]) glow = (CAGradientLayer *)x;
        else if ([x.name isEqualToString:@"kkRim"]) rim = (CAGradientLayer *)x;
        else if ([x.name isEqualToString:@"kkDark"]) dark = (CAGradientLayer *)x;
    }
    BOOL want = KKB(@"GlassKeys") && !gPicTheme && !KKExtKB() && self.backgroundColor && self.bounds.size.width > 6;
    if (!want) { [glow removeFromSuperlayer]; [rim removeFromSuperlayer]; [dark removeFromSuperlayer]; return; }
    BOOL dk = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    CGRect B = self.bounds; CGFloat rad = L.cornerRadius > 0 ? L.cornerRadius : 8.5;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    if (!glow) { glow = [CAGradientLayer layer]; glow.name = @"kkGlow"; [L insertSublayer:glow atIndex:0]; }
    glow.frame = B; glow.cornerRadius = rad; glow.masksToBounds = YES;
    glow.colors = @[(id)[UIColor colorWithWhite:1 alpha:dk ? 0.16 : 0.75].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
    glow.locations = @[@0, @0.5];
    void (^stroke)(CAGradientLayer *, CGFloat, CGFloat) = ^(CAGradientLayer *g, CGFloat inset, CGFloat w) {
        g.frame = B;
        CAShapeLayer *m = [CAShapeLayer layer];
        m.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(B, inset, inset) cornerRadius:MAX(1, rad - inset)].CGPath;
        m.fillColor = UIColor.clearColor.CGColor; m.strokeColor = UIColor.blackColor.CGColor; m.lineWidth = w;
        g.mask = m;
    };
    if (!rim) { rim = [CAGradientLayer layer]; rim.name = @"kkRim"; [L insertSublayer:rim above:glow]; }
    rim.colors = @[(id)[UIColor colorWithWhite:1 alpha:dk ? 0.38 : 0.95].CGColor, (id)[UIColor colorWithWhite:1 alpha:dk ? 0.08 : 0.25].CGColor];
    stroke(rim, 0.75, 1.5);
    if (!dark) { dark = [CAGradientLayer layer]; dark.name = @"kkDark"; [L insertSublayer:dark above:rim]; }
    dark.colors = @[(id)[UIColor colorWithWhite:0 alpha:dk ? 0 : 0.04].CGColor, (id)[UIColor colorWithWhite:0 alpha:dk ? 0.25 : 0.16].CGColor];
    dark.locations = @[@0.4, @1];
    stroke(dark, 0.25, 1.0);
    [CATransaction commit];
}

@implementation KKButton
// 2.10.84：工具栏/底栏按钮玻璃边和字母键一样：上亮下弱的白边 + 下半淡暗边 + 顶部柔光（2.10.81 用的整圈白 border 比键明显，用户反馈）
- (void)layoutSubviews { [super layoutSubviews]; KKGlassLayers(self); }
@end

@interface KKTarget : NSObject
+ (instancetype)shared;
- (void)tap:(KKButton *)b;
- (void)down:(KKButton *)b;
- (void)hold:(UILongPressGestureRecognizer *)g;
@end

// 按钮长按连发的计时器：工具栏重建 / 按钮离开窗口 / 超过 10 秒都会停
static NSTimer *gHoldTimer;
static void KKStopHold(void) { [gHoldTimer invalidate]; gHoldTimer = nil; }
@implementation KKTarget
+ (instancetype)shared { static KKTarget *t; static dispatch_once_t o; dispatch_once(&o, ^{ t = [KKTarget new]; }); return t; }
- (void)tap:(KKButton *)b {
    if (KKB(@"ButtonAnim")) {
        b.transform = CGAffineTransformMakeScale(0.86, 0.86);
        [UIView animateWithDuration:0.28 delay:0 usingSpringWithDamping:0.45 initialSpringVelocity:0.8 options:UIViewAnimationOptionAllowUserInteraction animations:^{ b.transform = CGAffineTransformIdentity; } completion:nil];
    }
    KKPerform(b.actionID);
}
- (void)down:(KKButton *)b { KKHapticPrepare(); }
// 长按按钮：光标类动作连续执行
- (void)hold:(UILongPressGestureRecognizer *)g {
    KKButton *b = (KKButton *)g.view;
    if (g.state == UIGestureRecognizerStateBegan && b.isDock) {
        NSDictionary *lp = KKP(@"DockLong");
        NSString *la = [lp isKindOfClass:NSDictionary.class] ? lp[b.actionID] : nil;
        if (la.length) { KKPerform(la); return; }
    }
    if (g.state == UIGestureRecognizerStateBegan) {
        static NSSet *rep;
        if (!rep) rep = [NSSet setWithArray:@[@"cursorLeft", @"cursorRight", @"cursorUp", @"cursorDown", @"prevWord", @"nextWord", @"deleteForward", @"deleteWord", @"extendLeft", @"extendRight", @"undo", @"redo"]];
        if (![rep containsObject:b.actionID]) { KKPerform(@"menu"); return; }
        NSString *aid = b.actionID;
        KKStopHold();
        __weak KKButton *wb = b;
        CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
        gHoldTimer = [NSTimer scheduledTimerWithTimeInterval:0.08 repeats:YES block:^(NSTimer *t) {
            KKButton *sb = wb;
            if (!sb.window || CFAbsoluteTimeGetCurrent() - t0 > 10) { KKStopHold(); return; }
            KKPerform(aid);
        }];
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        KKStopHold();
    }
}
@end

static BOOL KKTextureOn(void);
static BOOL KKGlassOn(void);
// 2.9.6：工具栏和底栏共用的图标字号（底栏以前是 18，比工具栏大）
static CGFloat KKToolGlyph(void) { return KKBtnIcon() - 1; }
// 上一次工具栏（按键风格、均分）算出来的按钮宽，底栏用同一个宽度；没有工具栏时按一行 10 个、两边 7pt 算
static CGFloat gToolbarBtnW;
static const CGFloat kKKEdge = 7;   // iOS 26 真机键盘两侧边距（kk-english.jpg 量得 ≈7pt）
static CGFloat KKDefaultBtnW(CGFloat W) { return floor((W - kKKEdge * 2 - 6 * 9) / 10); }
// 圆角面板（半径 R）里，离面板边 dy 处放一个圆角 r 的方块：方块离侧边至少要多远才不会被面板圆角切到。
// 连续曲率圆角比同半径圆弧更「深」，调用方传 R 时按 1.1 倍放大
static CGFloat KKCornerClear(CGFloat R, CGFloat dy, CGFloat r) {
    if (R <= 0 || dy + r >= R) return 0;
    CGFloat a = R - r, b = R - dy - r;
    if (a <= b) return R;
    return MAX(0, R - sqrt(a * a - b * b) - r);
}
// 2.9.79：低饱和彩色图标，按动作固定一种颜色
static UIColor *KKActionTint(NSString *aid) {
    static NSArray *cols; if (!cols) cols = @[KKRGB(0x5B8DEF), KKRGB(0xD9A23B), KKRGB(0x4FA36B), KKRGB(0x8C7AE6), KKRGB(0xD9667B), KKRGB(0x3BA7B5)];
    aid = aid ?: @"";
    NSUInteger hsh = 0; for (NSUInteger i = 0; i < aid.length; i++) hsh = hsh * 31 + [aid characterAtIndex:i];
    return cols[hsh % cols.count];
}
static KKButton *KKMakeButton(NSString *aid, BOOL label, BOOL pill, CGFloat h) {
    NSArray *info = KKActionMap()[aid];
    KKButton *b = [KKButton buttonWithType:UIButtonTypeSystem];
    b.actionID = aid;
    NSString *sym = info[2];
    UIImage *img = nil;
    // 按键风格 / iOS 26：线条图标、常规字重、比按钮小一号，颜色统一深灰
    if (pill || gStyle26) img = KKOutlineSymbol(sym, label ? 12 : (pill ? KKToolGlyph() : 15), UIImageSymbolWeightRegular);
    if (!img) img = KKSymbol(sym, label ? 12 : (pill ? KKBtnIcon() : 15), UIImageSymbolWeightRegular);
    // 2.10.58：细长图标（套壳截图的 iphone 等）看着比别的小：按 1.12 倍字号重画（和别的图标视觉一致，不显大）
    if (img && pill && !label && img.size.width < img.size.height * 0.72) {
        UIImage *big = KKOutlineSymbol(sym, KKToolGlyph() * 1.12, UIImageSymbolWeightRegular);
        if (big) img = big;
    }
    if (img) [b setImage:img forState:UIControlStateNormal];
    if (label || !img) {
        [b setTitle:info[1] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
        if (img) { b.imageEdgeInsets = UIEdgeInsetsMake(0, -3, 0, 3); b.titleEdgeInsets = UIEdgeInsetsMake(0, 3, 0, -3); }
    }
    b.tintColor = UIColor.labelColor;
    if (pill) {
        // 和系统功能键同款：灰色方块（iOS 26 风格无阴影，否则底部 1pt 硬阴影）；配色开了就跟随「功能键」颜色
        NSArray *pc = KKPillColors();
        b.backgroundColor = pc[0];
        b.tintColor = pc[1];
        if (KKB(@"ToolColorIcons") && !KKExtKB()) b.tintColor = KKActionTint(b.actionID);   // 2.9.79 彩色图标；2.10.50 讯飞下保持默认
        KKPicGlyphShadow(b);
        [b setTitleColor:b.tintColor forState:UIControlStateNormal];
        KKKeyFace(b);
        if (KKTextureOn()) { b.layer.borderWidth = 0.5; b.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.25].CGColor; }
    }
    b.contentEdgeInsets = (pill && !label && img) ? UIEdgeInsetsZero : UIEdgeInsetsMake(0, 10, 0, 10);
    [b addTarget:[KKTarget shared] action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
    [b addTarget:[KKTarget shared] action:@selector(down:) forControlEvents:UIControlEventTouchDown];
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:[KKTarget shared] action:@selector(hold:)];
    lp.minimumPressDuration = 0.4;
    [b addGestureRecognizer:lp];
    CGSize s = [b sizeThatFits:CGSizeMake(300, h)];
    b.frame = CGRectMake(0, 0, MAX(s.width, label ? 44 : 40), h);
    return b;
}

#pragma mark - 工具栏（键盘上方）

// 玻璃面板的着色层：键盘、工具栏共用，保证两块颜色一致
static void KKStyleGlassTint(UIView *tint, UITraitCollection *tc) {
    if (!tint) return;
    BOOL dark = tc.userInterfaceStyle == UIUserInterfaceStyleDark;
    BOOL ce = KKOn() && KKB(@"ColorsEnabled");
    UIColor *bg = ce ? KKHexColor(KKS(dark ? @"KbBgD" : @"KbBgL")) : nil;
    CGFloat strength = dark ? 0.45 : 0.5;   // 2.10.31：着色浓度滑块已删（iOS 26 下固定）
    // iOS 26 风格：默认毛玻璃（底色 70% 盖在系统材质上，按键仍是不透明白）；关了毛玻璃 / 降低透明度时不透明
    if (gStyle26) strength = KKBlurWanted() ? (dark ? 0.38 : 0.40) : 1;   // 2.10.30：IMG_3498 底 #E4E6E7 完全没透出后面的深紫，0.72→0.40
    if (gPicTheme) { bg = nil; strength = 1; dark = gPicDark; }   // 图片主题：图片下面垫不透明底色（不透明度滑块用）
    if (!bg) bg = KKBaseColor(dark);
    tint.backgroundColor = [bg colorWithAlphaComponent:CGColorGetAlpha(bg.CGColor) * strength];
}
// 工具栏在不在：在的话键盘面板顶部改直角，两块拼成一块
static BOOL gToolbarShowing;
static NSHashTable *gBackdrops;
// 2.9.76：切到第三方键盘（讯飞）时，系统先按默认高度（按键区 233 + 底边距）排、几百毫秒后第三方才报自己的高度 →
// 键盘先缩再弹，完成栏跟着上下跳、讯飞圆角外露黑。这段时间里底边距补到切换前系统键盘的高度（自适应：第三方内容长高了就自动不补）
static CGFloat gSysKBH;            // 最近一次系统键盘的总高度
static CGFloat gExtHoldH;          // 切到第三方时要保持的高度（0 = 不保持）
static CFAbsoluteTime gExtHoldAt;
static CGFloat gExtExtra;          // 2.9.84：保持期间实际补上的底边距
// 2.9.77：只认第三方键盘的那个容器（里面是 _UISizeTrackingView / 远程视图），切换瞬间系统键盘的旧容器（233）还在，量它会多补 → 先冲高 60
static CGFloat KKCompatH(void) {
    static Class cc, st; if (!cc) { cc = objc_getClass("_UIKBCompatInputView"); st = objc_getClass("_UISizeTrackingView"); }
    for (UIView *b in gBackdrops.allObjects) {
        if (!b.window) continue;
        UIView *h = b.superview; while (h && ![NSStringFromClass(h.class) isEqualToString:@"UIInputSetHostView"]) h = h.superview;
        for (UIView *c in h.subviews) if ([c isKindOfClass:cc]) for (UIView *x in c.subviews) if (st && [x isKindOfClass:st]) return c.bounds.size.height;
    }
    return -1;
}
static CFAbsoluteTime gModeSwitchAt;   // 2.10.42：最近一次换输入法的时刻
static CFAbsoluteTime gExtSwitchAt;   // 2.10.36：切到第三方的时刻（候选栏先给 0）
static BOOL KKExtHolding(void) {
    if (gExtHoldH <= 0) return NO;
    if (CFAbsoluteTimeGetCurrent() - gExtHoldAt > 1.5) { gExtHoldH = 0; return NO; }
    return YES;
}
static NSHashTable *gToolbars;
static __weak UIView *gAV;
static void KKNoteToolbarShowing(void);
// 当前是不是第三方键盘扩展（讯飞、搜狗等）：是的话 KeyKit 不画面板 / 候选栏底色 / 工具栏，不碰扩展的界面（底栏 Dock 保留）
static BOOL gExtKB; static CFAbsoluteTime gExtKBAt;
static BOOL KKExtKBNow(void) {
    BOOL ext = NO;
    @try {
        Class c = objc_getClass("UIKeyboardInputModeController");
        id ctl = [c respondsToSelector:@selector(sharedInputModeController)] ? ((id (*)(id, SEL))objc_msgSend)(c, @selector(sharedInputModeController)) : nil;
        id m = [ctl respondsToSelector:@selector(currentInputMode)] ? ((id (*)(id, SEL))objc_msgSend)(ctl, @selector(currentInputMode)) : nil;
        if ([m respondsToSelector:@selector(isExtensionInputMode)]) ext = ((BOOL (*)(id, SEL))objc_msgSend)(m, @selector(isExtensionInputMode));
    } @catch (NSException *e) {}
    return ext;
}
// 2.9.19：当前是不是九宫格（10 键）输入法：标识里带 Pinyin10 / 10Key / Stroke 一类
static BOOL KKTenKeyMode(void) {
    static CFAbsoluteTime at; static BOOL v;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - at < 0.3) return v;
    at = now; v = NO;
    @try {
        Class c = objc_getClass("UIKeyboardInputModeController");
        id ctl = [c respondsToSelector:@selector(sharedInputModeController)] ? ((id (*)(id, SEL))objc_msgSend)(c, @selector(sharedInputModeController)) : nil;
        id m = [ctl respondsToSelector:@selector(currentInputMode)] ? ((id (*)(id, SEL))objc_msgSend)(ctl, @selector(currentInputMode)) : nil;
        NSString *idf = [m respondsToSelector:@selector(identifier)] ? [m valueForKey:@"identifier"] : nil;
        if ([idf isKindOfClass:NSString.class]) v = [idf containsString:@"10"] || [idf.lowercaseString containsString:@"tenkey"];
    } @catch (NSException *e) {}
    return v;
}
static NSHashTable *gDocks;
static BOOL KKExtKB(void) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - gExtKBAt > 0.25) {
        gExtKBAt = now;
        BOOL e = KKExtKBNow();
        if (e != gExtKB) {   // 2.9.41：在第三方键盘和系统键盘之间切换：工具栏 / 底栏按新外观重建（图标颜色是画进图里的）
            gExtKB = e; gPrefsGen++;
            dispatch_async(dispatch_get_main_queue(), ^{ for (UIView *d in gDocks.allObjects) [d setNeedsLayout]; [gAV setNeedsLayout]; });
        }
    }
    return gExtKB;
}
// 顶部圆角：iOS 26 风格固定 26pt；否则看「顶部圆角」开关（22pt）
// 2.9.6：设置页去掉「玻璃质感 / 顶部圆角 / 键盘圆角 / 质感按键」——iOS 26 风格 / 图片主题下它们被覆盖或不符合 iOS 26 外观。
// 关掉 iOS 26 风格时仍按存的值（默认 玻璃开、键盘圆角开、顶部圆角关、质感关）
static BOOL KKGlassOn(void) { return gStyle26 || gPicTheme || KKB(@"Glass"); }
static BOOL KKTextureOn(void) { return !gStyle26 && !gPicTheme && KKB(@"TextureKeys"); }
static BOOL KKTopRound(void) { return KKOn() && (gStyle26 || (KKB(@"GlassTopRound") && KKB(@"Glass"))); }
static CGFloat KKTopRadius(void) { return gStyle26 ? 32 : 22; }   // iOS 26 真机键盘顶部圆角约 32pt

@interface KKToolbar : UIInputView
@property BOOL glass;
@property BOOL embedded;
@property (strong) UIVisualEffectView *panel;
@property (strong) NSMutableArray<UIScrollView *> *rows;
@property NSInteger builtGen;
@property CGFloat builtW, builtRowH, builtTop;
@property BOOL builtHidden;
@property (strong) NSArray<NSValue *> *cols;   // 2.9.21：按键上方模式，键盘最上一排每个键的 x / 宽（工具栏坐标），按钮按它对齐
- (void)rebuild;
@end
static void KKAlignToTopRow(KKToolbar *tb);

// 2.9.9：图标颜色是动态色，只在浅 / 深外观变化时重算；换主题 / 图片位置变了要手动让它们重新取色
static NSHashTable *gDocks;
static void KKRetint(UIView *v, int depth) {
    if (!v || depth > 6) return;
    if ([v isKindOfClass:UIButton.class] || [v isKindOfClass:UIImageView.class]) { UIColor *t = v.tintColor; v.tintColor = nil; v.tintColor = t; }
    for (UIView *c in v.subviews) KKRetint(c, depth + 1);
}
static void KKRefreshGlyphs(void) {
    for (UIView *t in gToolbars.allObjects) { KKRetint(t, 0); [t setNeedsLayout]; }
    for (UIView *d in gDocks.allObjects) [d setNeedsLayout];
}
static void KKNoteToolbarShowing(void) {
    BOOL on = NO;
    for (KKToolbar *t in gToolbars.allObjects) if (t.window && !t.hidden && t.glass) { on = YES; break; }
    if (gToolbarHidden) on = NO;
    if (gToolbarShowing == on) return;
    gToolbarShowing = on;
    for (UIView *v in gBackdrops.allObjects) [v setNeedsLayout];
    [gAV setNeedsLayout];   // 2.9.9：候选栏的圆角也要跟着重算（信息等 App 里停在直角）
}

static BOOL gMakeEmbedded;   // 下一个 KKToolbar 是嵌进候选栏的
static NSString *gDiagAcc = @"-", *gDiagAV = @"-", *gDiagBD = @"-", *gDiagRound = @"无";
// 2.9.64：冷启动直角排查——弹出后 1.5 秒内每次键盘背景排版记一行（每次启动只记第一次弹出）
static NSMutableArray *gDiagTL; static CFAbsoluteTime gDiagT0; static BOOL gDiagTLDone;
static CFAbsoluteTime gSwitchAt;   // 2.9.73：切第三方的时刻
static void KKTL(NSString *s) {
    if (gDiagTLDone || gDiagT0 <= 0) return;
    CFAbsoluteTime t = CFAbsoluteTimeGetCurrent() - gDiagT0;
    if (t > 1.6) return;
    if (!gDiagTL) gDiagTL = [NSMutableArray array];
    if (s.length && [gDiagTL.lastObject hasSuffix:s]) return;
    if (gSwitchAt > 0 && ([s hasPrefix:@"不画"] || [s hasPrefix:@"当候选底"])) return;   // 切换诊断只看高度   // 2.9.75：连续重复的不记
    if (gDiagTL.count < 120) [gDiagTL addObject:[NSString stringWithFormat:@"%.2f %@", t, s]];
}   // 调试信息（只在调试开着时更新）
static CGFloat gSharedRowH;   // 和候选栏共用时，跟着候选栏的高度走
static BOOL KKSharedMode(void) { return YES; }   // 2.9.36：用户选「一行切换」：没在打字时这一行是工具栏，打字时换成候选（高度不变）
static NSInteger KKToolbarRowCountFor(NSUInteger count);
// 工具栏一行的目标高度：紧凑 42 / 标准 48 / 宽松 56（按钮上下各留 4 / 7 / 11）
static CGFloat KKRowTarget(void) { NSInteger z = [KKP(@"ToolbarHeight") integerValue]; return z == 2 ? 56 : (z == 1 ? 48 : 42); }
static void KKPrimeKeyH(void);
static CGFloat KKRowH(void) {
    if (gKeyCellH < 36) KKPrimeKeyH();   // 2.9.30：第一次就用对的高度，不跳
    if (gKeyCellH >= 36) return gKeyCellH;   // 2.9.29：工具栏一行 = 键盘一行的高度
    if (KKSharedMode() && gSharedRowH > 20) return gSharedRowH / KKToolbarRowCountFor(gToolbarItems.count);   // 自动换行时按动态行数均分
    return [KKP(@"ToolbarStyle") integerValue] == 0 ? KKRowTarget() + 2 : 40;
}
// 共用模式：工具栏想要的总高度（行数 × 行高），候选栏比它高时只占底部这一截，并尽量把候选栏压到这个高度
static CGFloat KKSharedTargetH(void) {
    if (gKeyCellH < 36) KKPrimeKeyH();
    if (gKeyCellH >= 36) return gKeyCellH + 8;   // 2.9.36：一行，和键盘一行一样高；2.9.39：上面多留 8pt，最左 / 最右按钮不贴着面板圆角
    NSInteger want = MIN(MAX([KKP(@"ToolbarRows") integerValue], 1), 2);
    NSInteger fit = (NSInteger)((gToolbarItems.count + 9) / 10);
    return KKRowTarget() * MAX(want, MAX(fit, 1));
}
static CGFloat KKBtnH(void) { if (gKeyVisH >= 28) return gKeyVisH; NSInteger z = [KKP(@"ToolbarBtnSize") integerValue]; return z == 2 ? 42 : (z == 1 ? 38 : 34); }   // 小/中/大
static CGFloat KKBtnIcon(void) { NSInteger z = [KKP(@"ToolbarBtnSize") integerValue]; return z == 2 ? 19 : (z == 1 ? 17.5 : 16); }
static NSInteger KKRowCount(void) { if (KKSharedMode()) return (gSharedRowH >= 70 && [KKP(@"ToolbarRows") integerValue] >= 2) ? 2 : 1;  /* 共用时按设置的行数，地方不够就一行 */ NSInteger n = [KKP(@"ToolbarRows") integerValue]; return MIN(MAX(n, 1), 3); }

// 工具栏动态行数：每行最多 10 个图标，超过自动换行，全部显示
static NSInteger KKToolbarRowCountFor(NSUInteger count) {
    NSInteger base = KKRowCount();
    NSInteger fit = (NSInteger)((count + 9) / 10);   // 每行最多 10 个
    return MAX(base, MAX(fit, 1));
}

@implementation KKToolbar
- (instancetype)init {
    CGFloat h = KKRowH() * KKToolbarRowCountFor(gToolbarItems.count) + 4;
    BOOL glass = KKGlassOn() && !gMakeEmbedded;
    self = [super initWithFrame:CGRectMake(0, 0, UIScreen.mainScreen.bounds.size.width, h) inputViewStyle:(glass || gMakeEmbedded) ? UIInputViewStyleDefault : UIInputViewStyleKeyboard];
    if (self) {
        self.glass = glass;
        self.embedded = gMakeEmbedded;
        if (gMakeEmbedded) self.backgroundColor = UIColor.clearColor;
        if (glass) {
            // 玻璃质感：自己画一块圆角毛玻璃，和键盘面板风格一致
            self.backgroundColor = UIColor.clearColor;
            self.panel = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
            self.panel.layer.cornerRadius = KKTopRadius();
            self.panel.layer.cornerCurve = kCACornerCurveContinuous;
            self.panel.clipsToBounds = YES;
            self.panel.userInteractionEnabled = NO;
            UIView *tint = [UIView new]; tint.tag = 2; tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [self.panel.contentView addSubview:tint];
            [self addSubview:self.panel];
        }
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        self.allowsSelfSizing = YES;
        self.rows = [NSMutableArray array];
        [self rebuild];
        if (!gToolbars) gToolbars = [NSHashTable weakObjectsHashTable];
        [gToolbars addObject:self];
    }
    return self;
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) KKStopHold();
    dispatch_async(dispatch_get_main_queue(), ^{ KKNoteToolbarShowing(); });
}
- (void)traitCollectionDidChange:(UITraitCollection *)p { [super traitCollectionDidChange:p]; [self setNeedsLayout]; }
- (CGSize)intrinsicContentSize {
    if (gToolbarHidden) return CGSizeMake(UIViewNoIntrinsicMetric, 0);
    return CGSizeMake(UIViewNoIntrinsicMetric, KKRowH() * KKToolbarRowCountFor(gToolbarItems.count) + 4);
}
- (BOOL)isStale {
    return self.builtGen != gPrefsGen || self.builtHidden != gToolbarHidden || fabs(self.builtW - self.bounds.size.width) > 0.5 || fabs(self.builtRowH - KKRowH()) > 0.5 ||
        fabs(self.builtTop - [self panelTop]) > 0.5;
}
// 工具栏顶边离「圆角面板」顶边多远：嵌在候选栏里时 = 在候选栏里的 y；自己是玻璃面板时 = 0
- (CGFloat)panelTop {
    if (self.embedded) return MAX(0, self.frame.origin.y);
    return 0;
}
- (void)rebuild {
    KKStopHold();
    CGFloat rowH = KKRowH();
    self.builtGen = gPrefsGen; self.builtHidden = gToolbarHidden; self.builtW = self.bounds.size.width; self.builtRowH = rowH;
    for (UIView *v in self.rows) [v removeFromSuperview];
    [self.rows removeAllObjects];
    self.hidden = gToolbarHidden;
    NSArray *items = gToolbarItems;
    NSInteger n = KKToolbarRowCountFor(items.count);
    BOOL label = KKB(@"ToolbarLabels");
    BOOL pill = [KKP(@"ToolbarStyle") integerValue] == 0;
    NSUInteger per = (items.count + n - 1) / MAX(n, 1);
    if (per > 10) per = 10;   // 每行最多 10 个，超过自动换行
    NSArray<NSValue *> *cols = self.cols.count >= 3 ? self.cols : nil;
    if (cols) per = cols.count;   // 2.9.21：和键盘最上一排键数一致
    CGFloat W = self.bounds.size.width > 0 ? self.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
    BOOL landscape = W > UIScreen.mainScreen.bounds.size.height;
    CGFloat bh = pill ? MIN(KKBtnH(), rowH - (gKeyVisH >= 28 ? 2 : (KKSharedMode() ? 6 : 8))) : rowH - 8, by = (rowH - bh) / 2;
    if (pill && gKeyVisH >= 28 && gKeyGapY >= 0 && fabs(rowH - gKeyCellH) < 0.5) by = MAX(0, MIN(rowH - bh, rowH - bh - (gKeyGapY - gKeyVisTop)));   // 2.9.34：按钮和下面那排键的空隙 = 键与键上下的空隙
    // 2.9.6：两侧边距和按键一样 7pt；面板顶部是圆角时，按按钮离面板顶的距离算出不被圆角切到的最小边距，两边相同 → 整行居中
    self.builtTop = [self panelTop];
    BOOL rounded = (self.embedded && KKTopRound()) || (self.panel != nil);
    CGFloat R = rounded ? KKTopRadius() * 1.1 : 0;
    CGFloat y0 = KKSharedMode() ? 0 : 1;
    CGFloat side = pill ? kKKEdge : 6, gap = 6;
    side = MAX(side, ceil(KKCornerClear(R, self.builtTop + y0 + by, pill ? 5.5 : 0)) + 1);
    for (NSInteger i = 0; i < n; i++) {
        NSUInteger from = i * per, to = MIN(items.count, from + per);
        if (from >= items.count) break;   // 实际行数少于 n 时空行不画
        UIScrollView *sv = [UIScrollView new];
        sv.showsHorizontalScrollIndicator = NO;
        sv.alwaysBounceHorizontal = NO;
        sv.delaysContentTouches = NO;
        if (@available(iOS 11.0, *)) sv.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        // 按键风格：一样宽，按本行个数（最多 10 / 横屏 14）铺满两侧边距之间
        BOOL even = pill && !label && to > from;
        CGFloat ew = 0;
        if (even) {
            NSUInteger maxCols = landscape ? 14 : 10;
            NSUInteger want = to - from;
            NSUInteger cols = want < maxCols ? want : maxCols;
            ew = floor((W - side * 2 - gap * (cols - 1)) / cols);
            if (i == 0 && !landscape) gToolbarBtnW = ew;
        }
        NSMutableArray<KKButton *> *bs = [NSMutableArray array];
        CGFloat total = 0;
        if (cols) {   // 2.9.21：逐个对齐到键盘最上一排的键（同 x、同宽）；最后一行放不下的接着往右排（可滑动）
            if (i == 0) gToolbarBtnW = cols[0].CGRectValue.size.width;   // 底栏按钮同宽
            NSUInteger end = (i == n - 1) ? items.count : to;
            CGFloat cx = 0, cw = 0;
            for (NSUInteger k = from; k < end; k++) {
                KKButton *b = KKMakeButton(items[k], label, pill, bh);
                NSUInteger c = k - from;
                if (c < cols.count) { CGRect cf = cols[c].CGRectValue; cx = cf.origin.x; cw = cf.size.width; }
                else cx += cw + gap;
                b.frame = CGRectMake(cx, by, cw, bh);
                [sv addSubview:b];
            }
            sv.contentSize = CGSizeMake(MAX(W, cx + cw + side), rowH);
            [self addSubview:sv];
            [self.rows addObject:sv];
            if (end == items.count) break;
            continue;
        }
        for (NSUInteger k = from; k < to; k++) {
            KKButton *b = KKMakeButton(items[k], label, pill, bh);
            CGFloat bw = even ? ew : b.frame.size.width;
            b.frame = CGRectMake(0, by, bw, bh);
            [bs addObject:b];
            total += bw + (k > from ? gap : 0);
        }
        // 放得下就整组居中（左右留白相等）；放不下从左侧边距开始，可横向滚动
        CGFloat x = (total <= W - side * 2) ? round((W - total) / 2) : side;
        for (KKButton *b in bs) {
            CGRect f = b.frame; f.origin.x = x; b.frame = f;
            [sv addSubview:b];
            x += f.size.width + gap;
        }
        sv.contentSize = CGSizeMake(MAX(W, x - gap + side), rowH);
        [self addSubview:sv];
        [self.rows addObject:sv];
    }
    [self invalidateIntrinsicContentSize];
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if ([self isStale]) [self rebuild];
    CGFloat w = self.bounds.size.width, rowH = KKRowH();
    if (self.panel) {
        // 顶部圆角、底部直角，向下多盖 2pt，和键盘面板拼成一整块
        self.panel.frame = CGRectMake(0, 0, w, self.bounds.size.height + 2);
        self.panel.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        self.panel.layer.cornerRadius = KKTopRadius();
        KKStyleGlassTint([self.panel.contentView viewWithTag:2], self.traitCollection);
        [self sendSubviewToBack:self.panel];
    }
    CGFloat y0 = KKSharedMode() ? 0 : 1;
    for (NSUInteger i = 0; i < self.rows.count; i++) {
        UIScrollView *sv = self.rows[i];
        sv.frame = CGRectMake(0, y0 + i * rowH, w, rowH);
        // 2.9.6：居中已在 rebuild 里按宽度算好；不再用 contentInset 居中（2.9.5 起偏左：旧 inset / 偏移残留）
        sv.contentInset = UIEdgeInsetsZero;
        BOOL fits = sv.contentSize.width <= w + 0.5;
        sv.scrollEnabled = !fits;
        sv.alwaysBounceHorizontal = !fits;
        if (fits && sv.contentOffset.x != 0) sv.contentOffset = CGPointZero;
    }
}
@end

static void KKApplyToolbarVisibility(void) {
    for (KKToolbar *t in gToolbars.allObjects) { [t rebuild]; }
    KKNoteToolbarShowing();
    [KKFirstResponder() reloadInputViews];
}

static const void *kKKToolbarKey = &kKKToolbarKey;

// 2.9.21：工具栏只剩一种位置「按键上方」：键盘本身加高一行（UIKeyboardImpl 的 padding.top），工具栏长在键盘视图里、按键上方；
// 候选栏完全不动（SquidExtender 式）。以前的「和候选栏共用 / 候选栏下方 / 键盘上方」全部停用
// 2.9.24：diag 显示 padding.top 只把键盘背景往上挪、键盘总高不变（工具栏被候选栏盖住）。
// 改用候选栏本身加高一行（以前的「候选栏下方」）：候选在上、工具栏在下贴着按键，效果相同，而且是系统真实布局
static BOOL KKEmbedMode(void) { return YES; }
static BOOL KKInKBMode(void) { return NO; }
static BOOL KKToolbarWanted(UIResponder *r) {
    if (!r || !KKOn() || !KKB(@"ToolbarEnabled") || gSB || KKExtKBNow()) return NO;
    if ([r respondsToSelector:@selector(isSecureTextEntry)] && ((BOOL (*)(id, SEL))objc_msgSend)(r, @selector(isSecureTextEntry))) return NO;
    if (![r conformsToProtocol:@protocol(UITextInput)]) return NO;
    return YES;
}

static UIView *KKToolbarFor(UIResponder *r) {
    KKToolbar *t = objc_getAssociatedObject(r, kKKToolbarKey);
    if (t && t.glass != KKGlassOn()) t = nil;   // 玻璃开关变了：重建
    if (!t) { t = [KKToolbar new]; objc_setAssociatedObject(r, kKKToolbarKey, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    return t;
}

%group App

%hook UITextField
- (UIView *)inputAccessoryView {
    UIView *v = %orig;
    if (v || KKEmbedMode() || KKInKBMode() || !KKToolbarWanted(self)) return v;
    return KKToolbarFor(self);
}
%end

%hook UITextView
- (UIView *)inputAccessoryView {
    UIView *v = %orig;
    if (v || KKEmbedMode() || KKInKBMode() || !KKToolbarWanted(self)) return v;
    if (!self.isEditable) return v;
    return KKToolbarFor(self);
}
%end

%end

// 网页输入框（Safari / 微信网页等）
%group Web
%hook WKContentView
- (UIView *)inputAccessoryView {
    UIView *v = %orig;
    // 网页输入框自带的「完成 / 上一项 下一项」条：开了隐藏就不要它
    if (KKOn() && KKB(@"HideWebBar") && (KKEmbedMode() || KKInKBMode())) return nil;
    if (KKEmbedMode() || KKInKBMode() || !KKToolbarWanted(self)) return v;
    if (v && !KKB(@"ToolbarInWeb")) return v;
    return KKToolbarFor(self);
}
%end
%end


#pragma mark - 工具栏嵌在候选栏下方

// 思路：把系统候选栏（输入助理栏）加高一行，原有内容压回顶部，空出来的一行放工具栏
static BOOL gForcedAssist;    // 候选栏是我们强制显示的（系统本来不显示）
static BOOL gIdleCollapsed;   // 没在打字：候选栏收起，只剩工具栏
static BOOL gAutoHideBroken;  // 系统不跟着改高度：本次进程里放弃收起
static BOOL gNeedRestore;
static UIResponder *KKInputResponder(void) {
    // 微信等 App 里 sendAction 找第一响应者不一定准，先问系统键盘当前在给谁打字
    UIKeyboardImpl *impl = [%c(UIKeyboardImpl) activeInstance];
    id d = nil;
    @try {
        if ([impl respondsToSelector:@selector(inputDelegate)]) d = ((id (*)(id, SEL))objc_msgSend)(impl, @selector(inputDelegate));
        if (!d && [impl respondsToSelector:@selector(delegate)]) d = ((id (*)(id, SEL))objc_msgSend)(impl, @selector(delegate));
    } @catch (NSException *e) {}
    if ([d isKindOfClass:UIResponder.class]) return d;
    return KKFirstResponder();
}
static BOOL gAppOwnBar;   // 2.9.9：当前输入框所在 App 自己在键盘上方挂了输入栏（信息、备忘录等）
static BOOL KKEmbedWanted(void) {
    if (!KKEmbedMode() || gToolbarHidden || KKExtKBNow()) return NO;
    if (gAppOwnBar) return NO;   // 和设置页说明一致：App 自带输入栏的输入框不加顶栏
    return KKToolbarWanted(KKInputResponder());
}
static CGFloat KKEmbedH(void) { return KKRowH() * KKRowCount(); }
static const void *kKKEmbedKey = &kKKEmbedKey;

// 改过的系统视图：记下原值，关掉外观时还原
static const void *kKKOrigRadius = &kKKOrigRadius;   // @[cornerRadius, clipsToBounds]
static __weak UIView *gHostFill;   // 2.9.48：宿主底层垫色
static NSHashTable *gHostFills;   // 2.9.74：所有垫色（宿主会换，弱引用单个藏不全 → 讯飞下面还留着灰垫）
static const void *kKKOrigBg = &kKKOrigBg;           // 原 backgroundColor（nil 记为 NSNull）
static NSHashTable *gTouchedViews;
static void KKSaveRadius(UIView *v) {
    if (!v || objc_getAssociatedObject(v, kKKOrigRadius)) return;
    objc_setAssociatedObject(v, kKKOrigRadius, @[@(v.layer.cornerRadius), @(v.clipsToBounds)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!gTouchedViews) gTouchedViews = [NSHashTable weakObjectsHashTable];
    [gTouchedViews addObject:v];
}
static void KKSaveBg(UIView *v) {
    if (!v || objc_getAssociatedObject(v, kKKOrigBg)) return;
    objc_setAssociatedObject(v, kKKOrigBg, v.backgroundColor ?: (id)NSNull.null, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!gTouchedViews) gTouchedViews = [NSHashTable weakObjectsHashTable];
    [gTouchedViews addObject:v];
}
static void KKRestoreRadius(UIView *v) {
    NSArray *o = objc_getAssociatedObject(v, kKKOrigRadius);
    if (!o) return;
    v.layer.cornerRadius = [o[0] doubleValue]; v.clipsToBounds = [o[1] boolValue];
    objc_setAssociatedObject(v, kKKOrigRadius, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
// 2.10.33：切到第三方键盘（讯飞）的那一瞬间，系统候选栏会按原高度露出约 0.2–0.5 秒（显示 I / I'm / we、我 你 不 好），
// 两侧还露黑。这里在键盘窗口最上层盖一条整宽的色块（讯飞顶部颜色）跟着候选栏走，候选栏收起或 1.2 秒后淡出。高度不动，不多跳。
static UIView *gExtCover; static int gExtCoverGen;
static void KKExtCoverEnd(BOOL fade) {
    UIView *c = gExtCover; gExtCover = nil; if (!c) return;
    if (!fade) { [c removeFromSuperview]; return; }
    [UIView animateWithDuration:0.12 animations:^{ c.alpha = 0; } completion:^(BOOL f) { [c removeFromSuperview]; }];
}
// 2.10.34 诊断：切到第三方键盘后 0–0.6 秒，每 0.05 秒记一次：键盘 frame，以及所有窗口里压在屏幕左边 0–14pt、
// 键盘顶附近（上 70 / 下 90pt）的可见视图（类名、动画中的实际位置、底色、圆角、遮罩、alpha）。0.65 秒后放剪贴板。
static NSMutableString *gSwDiag; static CFAbsoluteTime gSwDiagAt;
static UIColor *KKGoodHC(BOOL dark);
static CFAbsoluteTime gSettleUntil;
static BOOL gKBWasHidden = YES;
static void KKSwDiagSample(int i, CFAbsoluteTime t0) {
    // 2.10.43：改成弹键盘诊断：以键盘宿主（UIInputSetHostView）动画中的实际顶边为准，记左边 0–14pt、顶上 50 / 下 90pt 的各层视图
    @try {
        CGRect kb = gKBFrame;
        NSMutableArray *wins = [NSMutableArray array];
        for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) if ([sc isKindOfClass:UIWindowScene.class]) [wins addObjectsFromArray:((UIWindowScene *)sc).windows];
        @try { NSArray *all = ((NSArray *(*)(id, SEL, BOOL, BOOL))objc_msgSend)(UIWindow.class, NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:"), YES, NO); for (UIWindow *x in all) if (![wins containsObject:x]) [wins addObject:x]; } @catch (NSException *e) {}
        for (UIView *bb in gBackdrops.allObjects) if (bb.window && ![wins containsObject:bb.window]) [wins addObject:bb.window];
        // 宿主动画中的顶边
        CGFloat top = -1;
        for (UIView *bb in gBackdrops.allObjects) {
            if (!bb.window) continue;
            UIView *h = bb.superview; while (h && ![NSStringFromClass(h.class) isEqualToString:@"UIInputSetHostView"]) h = h.superview;
            if (!h) continue;
            CALayer *pl = h.layer.presentationLayer ?: h.layer; CALayer *wl = h.window.layer.presentationLayer ?: h.window.layer;
            CGRect r = [wl convertRect:pl.bounds fromLayer:pl]; if (r.size.height > 100) { top = r.origin.y; break; }
        }
        if (top < 0) top = kb.size.height > 50 ? kb.origin.y : UIScreen.mainScreen.bounds.size.height - 360;
        CGFloat cr = 0, cg = 0, cb = 0, ca = 0; UIColor *good = KKGoodHC(NO); if (good) [good getRed:&cr green:&cg blue:&cb alpha:&ca];
        [gSwDiag appendFormat:@"\n#%d %.2fs hostTop %.0f KB %@ anim%d settle%.2f goodL %02X%02X%02X ext%d\n", i, CFAbsoluteTimeGetCurrent() - t0, top, NSStringFromCGRect(kb), gKBAnimating, gSettleUntil - CFAbsoluteTimeGetCurrent(), (int)(cr * 255), (int)(cg * 255), (int)(cb * 255), KKExtKBNow()];
        CGRect band = CGRectMake(0, 440, 14, 404);   // 2.10.48：固定下半屏左边一条；只看键盘相关窗口
        for (UIWindow *w in wins) {
            if (w.hidden || w.windowLevel < 0.5) continue;
            __block NSUInteger n = 0;
            __block void (^walk)(UIView *, int);
            void (^impl)(UIView *, int) = ^(UIView *v, int dep) {
                if (n > 60 || dep > 40) return;
                CALayer *pl = v.layer.presentationLayer ?: v.layer;
                CGRect r = [(w.layer.presentationLayer ?: w.layer) convertRect:pl.bounds fromLayer:pl];
                BOOL off = v.hidden || v.alpha < 0.01;
                if (v != w && CGRectIntersectsRect(r, band)) {
                    NSString *cn = NSStringFromClass(v.class);
                    UIColor *bc = v.backgroundColor ?: (v.layer.backgroundColor ? [UIColor colorWithCGColor:v.layer.backgroundColor] : nil);
                    CGFloat r1 = 0, g1 = 0, b1 = 0, a1 = 0; BOOL hasC = bc && [bc getRed:&r1 green:&g1 blue:&b1 alpha:&a1];
                    if (bc && !hasC) { CGFloat ww = 0; if ([bc getWhite:&ww alpha:&a1]) { r1 = g1 = b1 = ww; hasC = YES; } }
                    [gSwDiag appendFormat:@"%@%@%@ %.0f,%.0f %.0fx%.0f%@%@%@%@%@%@\n", [@"" stringByPaddingToLength:MIN(dep, 20) withString:@" " startingAtIndex:0], cn, v.tag ? [NSString stringWithFormat:@"#%lx", (long)v.tag] : @"", r.origin.x, r.origin.y, r.size.width, r.size.height,
                        off ? @" H" : @"", (!off && v.alpha < 0.99) ? [NSString stringWithFormat:@" a%.2f", v.alpha] : @"",
                        v.layer.mask ? @" M" : @"", v.layer.cornerRadius > 0.5 ? [NSString stringWithFormat:@" r%.0f/%lu", v.layer.cornerRadius, (unsigned long)v.layer.maskedCorners] : @"",
                        (hasC && a1 > 0.02) ? [NSString stringWithFormat:@" bg%02X%02X%02X/%.2f", (int)(r1 * 255), (int)(g1 * 255), (int)(b1 * 255), a1] : @"", v.layer.animationKeys.count ? @" anim" : @""];
                    n++;
                }
                if (off) return;
                for (UIView *c in v.subviews) walk(c, dep + 1);
            };
            walk = impl;
            NSUInteger before = gSwDiag.length;
            [gSwDiag appendFormat:@"[%@ lvl%.0f]\n", NSStringFromClass(w.class), w.windowLevel];
            impl(w, 0);
            walk = nil;
            if (n == 0) [gSwDiag deleteCharactersInRange:NSMakeRange(before, gSwDiag.length - before)];
        }
    } @catch (NSException *e) {}
}
// 2.10.46：弹键盘动画期间，Reynard 的 Done 栏比键盘慢半拍，两者之间露出约 1pt 网页后面的黑。
// 动画期间在键盘宿主顶上往上多垫 2pt（Done 栏的颜色 = 记住的圆角旁颜色），动画完就撤
static UIView *gPopSeam;
// 2.10.36：切到第三方键盘时，App 自己贴在键盘顶上的栏（如 Reynard 的 Done 栏）会跟着键盘高度回弹一下，
// 栏和键盘之间露出后面的网页（深色背景 + 输入框圆角 = 录屏里两侧的黑角）。在这种栏的正下方垫一条键盘色（栏底往下 40pt，
// 垫在栏后面），0.8 秒后淡出。
static NSMutableArray *gGapFills;
static void KKGapFillEnd(void) {
    NSArray *a = gGapFills; gGapFills = nil;
    for (UIView *f in a) [UIView animateWithDuration:0.12 animations:^{ f.alpha = 0; } completion:^(BOOL d) { [f removeFromSuperview]; }];
}
static void KKGapFillScan(void) {
    CGFloat top = gKBFrame.origin.y; if (gKBFrame.size.height < 100) return;
    CGFloat W = UIScreen.mainScreen.bounds.size.width;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (w.hidden || w.windowLevel > 1 || [NSStringFromClass(w.class) containsString:@"Keyboard"] || [w isKindOfClass:objc_getClass("UITextEffectsWindow")]) continue;
            NSMutableArray *q = [NSMutableArray arrayWithObject:w]; NSUInteger qi = 0;
            while (qi < q.count && qi < 3000) {
                UIView *v = q[qi++];
                if (v.hidden || v.alpha < 0.01) continue;
                CGRect r = [v convertRect:v.bounds toView:nil];
                if (v != w && v.superview && v.tag != 0x6B6D && r.size.width >= W * 0.9 && r.size.height >= 20 && r.size.height <= 80 && fabs(CGRectGetMaxY(r) - top) < 3) {
                    BOOL have = NO; for (UIView *f in gGapFills) if (objc_getAssociatedObject(f, &gGapFills) == v) { have = YES; break; }
                    if (!have) {
                        UIView *f = [UIView new]; f.tag = 0x6B6D; f.userInteractionEnabled = NO;
                        BOOL dark = w.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
                        f.backgroundColor = dark ? [UIColor colorWithRed:43/255.0 green:43/255.0 blue:46/255.0 alpha:1] : [UIColor colorWithRed:230/255.0 green:231/255.0 blue:236/255.0 alpha:1];
                        objc_setAssociatedObject(f, &gGapFills, v, OBJC_ASSOCIATION_ASSIGN);
                        [v.superview insertSubview:f belowSubview:v];
                        if (!gGapFills) gGapFills = [NSMutableArray array];
                        [gGapFills addObject:f];
                    }
                    continue;   // 栏里面不再往下找
                }
                [q addObjectsFromArray:v.subviews];
            }
        }
    }
}
// 2.10.40：切到第三方键盘时，我们自己的圆角 / 色条 / 背景当场就撤了，但系统还要 3–4 帧才把旧键盘换成讯飞，
// 这几帧旧键盘两边露出黑块。切换瞬间给整块键盘拍张快照盖在上面（冻住旧画面），键盘一换（frame 变）或 0.2 秒后直接撤掉。
static UIView *gSwitchFreeze; static int gSwitchFreezeGen;
static void KKSwitchFreezeEnd(void) { UIView *f = gSwitchFreeze; gSwitchFreeze = nil; [f removeFromSuperview]; }
static void KKSwitchFreezeStart(void) {
    KKSwitchFreezeEnd();
    UIView *host = nil;
    for (UIView *b in gBackdrops.allObjects) {
        if (!b.window) continue;
        UIView *h = b.superview; while (h && ![NSStringFromClass(h.class) isEqualToString:@"UIInputSetHostView"]) h = h.superview;
        if (h.window) { host = h; break; }
    }
    if (!host) { UIView *h = gAV.superview; while (h && ![NSStringFromClass(h.class) isEqualToString:@"UIInputSetHostView"]) h = h.superview; host = h; }
    UIWindow *w = host.window; if (!w) return;
    UIView *snap = [host snapshotViewAfterScreenUpdates:NO]; if (!snap) return;
    snap.frame = [host convertRect:host.bounds toView:w]; snap.userInteractionEnabled = NO; snap.tag = 0x6B6E;
    [w addSubview:snap]; gSwitchFreeze = snap;
    int g = ++gSwitchFreezeGen;
    // 2.10.41：不再按「键盘 frame 一变就撤」：讯飞有时先被放在多出来的一截下面（上面空一条、两边露黑），
    // 要等讯飞的容器顶到键盘最上面（上方没有空条）再多等一帧才撤。最多 0.45 秒。
    __block int okTicks = 0;
    for (int i = 1; i <= 27; i++) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(i * 0.0167 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (g != gSwitchFreezeGen || !gSwitchFreeze) return;
        if (i == 27 || !KKExtKBNow()) { KKSwitchFreezeEnd(); return; }
        static Class cc, st; if (!cc) { cc = objc_getClass("_UIKBCompatInputView"); st = objc_getClass("_UISizeTrackingView"); }
        BOOL settled = NO;
        UIWindow *w = gSwitchFreeze.window;
        NSMutableArray *q = w ? [NSMutableArray arrayWithObject:w] : [NSMutableArray array]; NSUInteger qi = 0;
        while (qi < q.count && qi < 400) {
            UIView *v = q[qi++]; if (v == gSwitchFreeze) continue;
            if ([NSStringFromClass(v.class) isEqualToString:@"UIInputSetHostView"]) {
                for (UIView *c in v.subviews) if ([c isKindOfClass:cc] && !c.hidden) for (UIView *x in c.subviews) if (st && [x isKindOfClass:st]) {
                    CGFloat dt = [c convertRect:c.bounds toView:nil].origin.y - [v convertRect:v.bounds toView:nil].origin.y;
                    if (fabs(dt) < 1 && c.bounds.size.height > 100) settled = YES;
                }
                continue;
            }
            [q addObjectsFromArray:v.subviews];
        }
        if (settled) { if (++okTicks >= 2) KKSwitchFreezeEnd(); } else okTicks = 0;
    });
}
static void KKRestoreSystemViews(void) {
    gHostFill.hidden = YES;
    for (UIView *f in gHostFills.allObjects) f.hidden = YES;
    // 2.9.50：切到第三方键盘时把圆角遮罩也撤掉（不然讯飞弹出那一下两个上角被切成黑的）
    { UIView *mv = gMaskView; if (mv && [[mv.layer.mask valueForKey:@"kkMask"] boolValue]) mv.layer.mask = nil; gMaskView = nil; }
    if (!gTouchedViews.count) return;
    for (UIView *v in gTouchedViews.allObjects) {
        KKRestoreRadius(v);
        id bg = objc_getAssociatedObject(v, kKKOrigBg);
        if (bg) { v.backgroundColor = [bg isKindOfClass:UIColor.class] ? bg : nil; objc_setAssociatedObject(v, kKKOrigBg, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    }
    [gTouchedViews removeAllObjects];
}
// 2.9.9：候选栏展开成整页（点了 ∨，或系统自己展开）时候选栏会很高：这时不切圆角、不铺底，全交给系统
static BOOL KKAVTall(UIView *av) { return av.bounds.size.height > 150; }
// 候选栏（键盘最上面一块）跟着键盘一起切顶部圆角
static void KKRoundAssist(UIView *av) {
    // 上面挂着玻璃顶栏（键盘上方模式）时由顶栏负责圆角，候选栏保持直角拼上去；第三方键盘不动
    if (KKTopRound() && !KKExtKB() && av.bounds.size.height > 1 && !KKAVTall(av) && !(gToolbarShowing && !gToolbarHidden) && gPanelUp <= 0) {
        KKSaveRadius(av);
        av.layer.cornerRadius = KKTopRadius();
        av.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        av.layer.cornerCurve = kCACornerCurveContinuous;
        av.clipsToBounds = YES;
    } else KKRestoreRadius(av);
}

// iOS 26 风格：候选栏自己铺一块不透明底色（和键盘面板同色）。有的 App / 键盘里候选栏本身是透明的，
// 圆角面板又只包着按键，候选栏 / 工具栏那一行就会露出后面的 App
static const void *kKKAVBGKey = &kKKAVBGKey;
static UIColor *KKBaseColor(BOOL dark);
static const void *kKKAVStyleKey = &kKKAVStyleKey;
static UIView *KKAssistBackground(UIView *av, id bd) {
    UIView *bg = objc_getAssociatedObject(av, kKKAVBGKey);
    BOOL want = KKOn() && (gStyle26 || gPicTheme) && av.bounds.size.height > 1 && !KKAVTall(av) && !KKExtKB();
    // 暗色图片主题：候选栏按深色外观画（候选词白字）；我们改过的才还原
    BOOL darkAV = want && gPicTheme && gPicDark;
    if (darkAV) { if (av.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) { av.overrideUserInterfaceStyle = UIUserInterfaceStyleDark; objc_setAssociatedObject(av, kKKAVStyleKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC); } }
    else if (objc_getAssociatedObject(av, kKKAVStyleKey)) { av.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified; objc_setAssociatedObject(av, kKKAVStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    if (!want) {
        if (bg.superview) gPicAboveTop = CGFLOAT_MAX;
        [bg removeFromSuperview];
        UIView *bdv0 = [bd isKindOfClass:UIView.class] ? bd : nil;
        NSNumber *oa = bdv0 ? objc_getAssociatedObject(bdv0, kKKAVStyleKey) : nil;
        if (oa) { bdv0.alpha = oa.doubleValue; objc_setAssociatedObject(bdv0, kKKAVStyleKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        return bg;
    }
    if (!bg) {
        // 候选栏底：和键盘面板同样的三层——系统材质（毛玻璃）/ 着色 / 图片
        bg = [UIView new];
        bg.userInteractionEnabled = NO;
        bg.clipsToBounds = YES;
        UIVisualEffectView *ev = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
        ev.tag = 1; ev.userInteractionEnabled = NO;
        [bg addSubview:ev];
        UIView *tint = [UIView new]; tint.tag = 2; tint.userInteractionEnabled = NO;
        [bg addSubview:tint];
        objc_setAssociatedObject(av, kKKAVBGKey, bg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *bdv = [bd isKindOfClass:UIView.class] ? bd : nil;
    if (bg.superview != av) {
        if (bdv.superview == av) [av insertSubview:bg aboveSubview:bdv]; else [av insertSubview:bg atIndex:0];
    }
    // 2.9.9：不再向下多盖 2pt（和键盘面板叠出一道接缝 / 第二层圆角）；系统自己的候选栏底藏掉，只留我们这一层
    bg.frame = av.bounds;
    if (bdv && bdv.superview == av) { if (!objc_getAssociatedObject(bdv, kKKAVStyleKey)) { objc_setAssociatedObject(bdv, kKKAVStyleKey, @(bdv.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC); } bdv.alpha = 0; }
    bg.backgroundColor = UIColor.clearColor;
    UIView *ev = [bg viewWithTag:1], *tint = [bg viewWithTag:2];
    ev.frame = bg.bounds; tint.frame = bg.bounds;
    ev.hidden = !KKBlurWanted();
    KKStyleGlassTint(tint, av.traitCollection);
    KKPicApply(bg);
    bg.alpha = 1; bg.hidden = gPanelUp > 0;   // 2.9.18：键盘面板已经铺到候选栏底下，候选栏自己不再画底（只留一层）
    return bg;
}

// 系统按加高后的高度排了候选栏：撑满的容器压回原高（里面一层层同样处理），被垂直居中的挪回顶部
static void KKSquashAssist(UIView *v, UIView *tb, id bd, CGFloat H, CGFloat base, CGFloat extra, int depth) {
    if (depth > 3) return;
    UIView *avbg = objc_getAssociatedObject(v, kKKAVBGKey);
    for (UIView *sv in v.subviews) {
        if (sv == tb || sv == bd || sv == avbg) continue;
        CGRect f = sv.frame;
        if (f.size.height >= H - 1) {
            f.size.height = base; sv.frame = f;
            KKSquashAssist(sv, tb, bd, H, base, extra, depth + 1);
            continue;
        }
        if (f.origin.y >= extra / 2 - 1) f.origin.y -= extra / 2;               // 居中多出来的那半截
        if (CGRectGetMaxY(f) > base + 0.5) f.size.height = MAX(0, base - f.origin.y);
        sv.frame = f;
    }
}

// 类名判断按 Class 缓存，不用每次做字符串比较
static CFMutableDictionaryRef gClassFlags;   // Class -> 1 普通 2 候选类 3 按键类（跳过）
static int KKClassFlag(Class c) {
    if (!gClassFlags) gClassFlags = CFDictionaryCreateMutable(NULL, 0, NULL, NULL);
    intptr_t f = (intptr_t)CFDictionaryGetValue(gClassFlags, (__bridge const void *)c);
    if (f) return (int)f;
    NSString *cn = NSStringFromClass(c);
    f = ([cn hasPrefix:@"UIKBKey"] || [cn isEqualToString:@"UIKeyboardLayoutStar"]) ? 3 : ([cn containsString:@"Candidate"] ? 2 : 1);
    CFDictionarySetValue(gClassFlags, (__bridge const void *)c, (const void *)f);
    return (int)f;
}
// 候选词展开成整页时，某个 *Candidate* 视图会变得很高（平时只有一行高）。
// 找到后弱引用缓存，之后只看它的高度；整窗遍历最多 0.4 秒一次，而且只走 600 个视图
static __weak UIView *gTallCand;
static CFAbsoluteTime gCandWalkAt;
static BOOL KKIsTallCand(UIView *v) { return v.window && !v.hidden && v.alpha >= 0.05 && v.bounds.size.height > 180 && v.bounds.size.width > 150; }
static BOOL KKAssistExpanded(UIView *av, UIView *tb) {
    UIView *c = gTallCand;
    if (c && KKIsTallCand(c)) return YES;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - gCandWalkAt < 0.4) return NO;
    gCandWalkAt = now;
    UIView *root = av.window ?: av;
    NSMutableArray *q = [root.subviews mutableCopy];
    NSUInteger i = 0;
    while (i < q.count && i < 600) {
        UIView *v = q[i++];
        if (v == tb || v.hidden || v.alpha < 0.05) continue;
        int f = KKClassFlag(v.class);
        if (f == 3) continue;   // 按键那一大坨不用看
        if (f == 2 && KKIsTallCand(v)) { gTallCand = v; return YES; }
        [q addObjectsFromArray:v.subviews];
    }
    return NO;
}
static BOOL KKComposing(void) {
    UIKeyboardImpl *impl = [%c(UIKeyboardImpl) activeInstance];
    if ([impl respondsToSelector:@selector(hasMarkedText)]) return ((BOOL (*)(id, SEL))objc_msgSend)(impl, @selector(hasMarkedText));
    return NO;
}
// 2.9.37：「在打字」= 有拼音在组字，或刚按过键（最后一次按键后 2.5 秒内）。一按键就换成候选，停手后回到工具栏
static CFAbsoluteTime gLastKeyAt;
static BOOL KKTyping(void) {
    // 2.9.80：拼音组字刚结束（删光 / 选了词）就立刻回工具栏，不再等 2.5 秒（删掉最后一个字母后工具栏空一阵）
    static BOOL wasComp;
    if (KKComposing()) { wasComp = YES; return YES; }
    if (wasComp) { wasComp = NO; gLastKeyAt = 0; }
    // 2.9.82：英文打字照常出联想词（按键后 2.5 秒内），但光标前已经不是字母 / 数字（单词删光了、打了空格）就立刻回工具栏
    if (!(gLastKeyAt > 0 && CFAbsoluteTimeGetCurrent() - gLastKeyAt < 2.5)) return NO;
    @try {
        UIResponder *r = KKInputResponder();
        if ([r conformsToProtocol:@protocol(UITextInput)]) {
            id<UITextInput> ti = (id<UITextInput>)r;
            UITextRange *sel = ti.selectedTextRange;
            if (sel) {
                UITextPosition *p0 = [ti positionFromPosition:sel.start offset:-1];
                if (!p0) return NO;   // 光标在开头：没有在打的词
                NSString *c = [ti textInRange:[ti textRangeFromPosition:p0 toPosition:sel.start]];
                if (!c) return YES;   // 取不到（部分网页输入框）：按原来的 2.5 秒
                if (!c.length) return NO;
                return [[NSCharacterSet alphanumericCharacterSet] characterIsMember:[c characterAtIndex:0]];
            }
        }
    } @catch (NSException *e) {}
    return YES;
}
static BOOL gLastComposing, gLastExpanded;
static BOOL gSharedShrinkBroken;   // 共用模式压低候选栏高度失败（打字时没恢复）：本进程不再压
static CGFloat gSharedOrigH;       // 系统给候选栏的原高度
// 和候选栏共用：没在打字时工具栏盖住候选栏那块，一打字就让给拼音和候选词
// 2.10.83：工具栏建在讯飞下时图标是默认色，切回系统键盘不会重上色（IMG_3567 工具栏黑、底栏彩色）：排版时按当前状态补上
static void KKRetintToolbar(UIView *root) {
    if (!root) return;
    BOOL col = KKB(@"ToolColorIcons") && !KKExtKB();
    NSMutableArray *q = [NSMutableArray arrayWithObject:root];
    while (q.count) {
        UIView *v = q.lastObject; [q removeLastObject];
        if ([v isKindOfClass:KKButton.class] && v.backgroundColor) {
            KKButton *b = (KKButton *)v;
            UIColor *t = col ? KKActionTint(b.actionID) : KKPillColors()[1];
            if (t && ![b.tintColor isEqual:t]) { b.tintColor = t; [b setTitleColor:t forState:UIControlStateNormal]; }
        }
        [q addObjectsFromArray:v.subviews];
    }
}
static void KKLayoutShared(UIView *av) {
    KKToolbar *tb = objc_getAssociatedObject(av, kKKEmbedKey);
    id bd = [av respondsToSelector:@selector(backdropView)] ? [av valueForKey:@"backdropView"] : nil;
    CGFloat H = av.bounds.size.height, W = av.bounds.size.width;
    BOOL wanted = KKEmbedWanted() && H >= 30;
    BOOL composing = KKTyping();
    BOOL expanded = (wanted && !composing) ? KKAssistExpanded(av, tb) : NO;
    gLastComposing = composing; gLastExpanded = expanded;
    BOOL show = wanted && !composing && !expanded;
    UIView *avbg = objc_getAssociatedObject(av, kKKAVBGKey);
    for (UIView *sv in av.subviews) if (sv != tb && sv != bd && sv != avbg) sv.alpha = show ? 0 : 1;
    if (gDebug) gDiagAV = [NSString stringWithFormat:@"共用 H%.0f 想要%d 组字%d 展开%d", H, wanted, composing, expanded];
    if (!show) { tb.hidden = YES; return; }
    // 工具栏只占需要的高度，贴着按键放在候选栏这块的底部（候选栏比工具栏高时上面空出来的部分仍是同色底）
    CGFloat th = MIN(H, MAX(KKSharedTargetH(), 30));
    if (gKeyCellH >= 36) th = MIN(H, gKeyCellH);   // 2.9.39：工具栏只占贴按键的那一行，上面的 8pt 空着
    if (fabs(gSharedRowH - th) > 0.5) { gSharedRowH = th; [tb setNeedsLayout]; }
    if (!tb) {
        gMakeEmbedded = YES;
        tb = [KKToolbar new];
        gMakeEmbedded = NO;
        objc_setAssociatedObject(av, kKKEmbedKey, tb, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (tb.superview != av) [av addSubview:tb];
    tb.hidden = NO;
    KKRetintToolbar(tb);
    // 2.10.26：按钮在候选栏这块里上下居中（IMG_3481 上空约 32pt、下空约 9pt）：上空 = 按钮到面板顶，下空 = 按钮到下面那排键（键间空隙）
    CGFloat ty = H - th;
    if ([KKP(@"ToolbarStyle") integerValue] == 0 && gKeyVisH >= 28 && gKeyGapY >= 0 && fabs(th - gKeyCellH) < 0.5) {
        CGFloat bh = MIN(KKBtnH(), th - 2);
        CGFloat by = MAX(0, MIN(th - bh, th - bh - (gKeyGapY - gKeyVisTop)));
        CGFloat above = H - th + by, below = gKeyGapY;
        CGFloat d = round((above - below) / 2);
        if (d > 0) ty -= MIN(d, H - th + by);   // 按钮不会移出候选栏这块
    }
    tb.frame = CGRectMake(0, ty, W, th);
    [av bringSubviewToFront:tb];
    KKAlignToTopRow(tb);
}
// 2.9.63：圆角时第一个候选的高亮框会戳出左上圆角：候选行（候选栏里的横向滚动列表）左边内缩 8pt
static void KKInsetCandRow(UIView *v, int depth, BOOL inCand) {
    if (depth > 10) return;
    for (UIView *c in v.subviews) {
        if ([c isKindOfClass:KKToolbar.class]) continue;
        BOOL ic = inCand || [NSStringFromClass(c.class) containsString:@"Candidate"];
        if (ic && [c isKindOfClass:UIScrollView.class] && c.bounds.size.height < 90 && c.bounds.size.width > 150) {
            UIScrollView *sv = (UIScrollView *)c;
            CGFloat want = (KKOn() && KKTopRound() && !KKExtKBNow()) ? 8 : 0;
            UIEdgeInsets e = sv.contentInset;
            if (fabs(e.left - want) > 0.5) {
                BOOL atStart = sv.contentOffset.x <= -e.left + 0.5;
                e.left = want; sv.contentInset = e;
                if (atStart) sv.contentOffset = CGPointMake(-want, sv.contentOffset.y);
            }
            continue;
        }
        KKInsetCandRow(c, depth + 1, ic);
    }
}
// 2.9.27：候选栏里系统画的分隔横线（拼音行和候选行之间、候选行上下沿的 TUICandidateLine）藏掉，整块是一层底
static void KKHideCandLines(UIView *v, int depth) {
    if (depth > 9) return;
    for (UIView *c in v.subviews) {
        if ([NSStringFromClass(c.class) isEqualToString:@"TUICandidateLine"]) { BOOL h = KKOn(); if (c.hidden != h) c.hidden = h; continue; }
        if ([c isKindOfClass:KKToolbar.class]) continue;
        KKHideCandLines(c, depth + 1);
    }
}
// 2.9.89：候选栏右边「展开」箭头按钮有系统自己的灰底（用户截图 IMG_3432，图片主题下是一块灰方块）：
// 在候选栏里找箭头按钮（类名含 Arrow/Expand/Extend，或贴右边、窄、带不透明底色的块），底色清掉、里面的毛玻璃藏掉，和候选栏一层底
static void KKClearArrowBg(UIView *v, int depth) {
    if (depth > 4) return;
    if (v.backgroundColor && CGColorGetAlpha(v.backgroundColor.CGColor) > 0.01) v.backgroundColor = UIColor.clearColor;
    if (v.layer.backgroundColor) v.layer.backgroundColor = NULL;
    for (UIView *c in v.subviews) {
        if ([c isKindOfClass:UIVisualEffectView.class] || [NSStringFromClass(c.class) containsString:@"Backdrop"]) { if (!c.hidden) c.hidden = YES; continue; }
        if ([c isKindOfClass:UILabel.class] || [c isKindOfClass:UIImageView.class]) continue;
        KKClearArrowBg(c, depth + 1);
    }
}
static void KKClearCandArrow(UIView *root, UIView *v, int depth, BOOL inCand) {
    if (depth > 10) return;
    CGFloat W = root.bounds.size.width;
    for (UIView *c in v.subviews) {
        if ([c isKindOfClass:KKToolbar.class] || [c isKindOfClass:UIScrollView.class]) continue;
        NSString *cn = NSStringFromClass(c.class);
        BOOL ic = inCand || [cn containsString:@"Candidate"];
        if (ic) {
            BOOL named = [cn containsString:@"Arrow"] || [cn containsString:@"Expand"] || [cn containsString:@"Extend"];
            CGRect f = [c convertRect:c.bounds toView:root];
            BOOL edge = !named && CGRectGetMaxX(f) >= W - 2 && f.size.width > 20 && f.size.width < 90 && f.size.height > 20 && f.size.height < 90
                        && c.backgroundColor && CGColorGetAlpha(c.backgroundColor.CGColor) > 0.3;
            if (named || edge) { KKClearArrowBg(c, 0); continue; }
        }
        KKClearCandArrow(root, c, depth + 1, ic);
    }
}
static void KKLayoutEmbedded(UIView *av) {
    // 2.9.51：候选栏换了 / 位置变了（App 冷启动时候选栏比键盘背景晚排版）：让键盘背景重排一次，面板才会铺上来、切圆角
    {
        static CGRect lastAVF; CGRect f = av.window ? [av convertRect:av.bounds toView:nil] : CGRectZero;
        if (gAV != av || !CGRectEqualToRect(f, lastAVF)) {
            lastAVF = f;
            dispatch_async(dispatch_get_main_queue(), ^{ for (UIView *v in gBackdrops.allObjects) [v setNeedsLayout]; });
        }
    }
    gAV = av;
    KKHideCandLines(av, 0);
    if (KKOn() && (gStyle26 || gPicTheme) && !KKExtKBNow()) KKClearCandArrow(av, av, 0, NO);
    KKInsetCandRow(av, 0, NO);
    KKRoundAssist(av);
    KKAssistBackground(av, [av respondsToSelector:@selector(backdropView)] ? [av valueForKey:@"backdropView"] : nil);
    if (KKSharedMode()) { KKLayoutShared(av); return; }
    KKToolbar *tb = objc_getAssociatedObject(av, kKKEmbedKey);
    CGFloat extra = KKEmbedWanted() ? KKEmbedH() : 0;
    CGFloat H = av.bounds.size.height, W = av.bounds.size.width;
    CGFloat base = H - extra;
    id bd = [av respondsToSelector:@selector(backdropView)] ? [av valueForKey:@"backdropView"] : nil;
    BOOL collapsedNow = gIdleCollapsed && extra > 0 && base < 30 && H >= extra - 1;
    UIView *avbg = objc_getAssociatedObject(av, kKKAVBGKey);
    for (UIView *sv in av.subviews) if (sv != tb && sv != bd && sv != avbg) sv.alpha = collapsedNow ? 0 : 1;   // 收起时候选内容藏掉
    if (extra <= 0 || (base < 30 && !collapsedNow)) {   // 高度没加上（比如这个键盘没有候选栏）就不显示
        tb.hidden = YES;
        if (gDebug) gDiagAV = [NSString stringWithFormat:@"未加高 H%.0f ex%.0f", H, extra];
        return;
    }
    if (!tb) {
        gMakeEmbedded = YES;
        tb = [KKToolbar new];
        gMakeEmbedded = NO;
        objc_setAssociatedObject(av, kKKEmbedKey, tb, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (tb.superview != av) [av addSubview:tb];
    // 候选词展开成整页时（点了 ∨），工具栏让开
    if (KKAssistExpanded(av, tb)) { tb.hidden = YES; return; }
    tb.hidden = NO;
    if (gDebug) {
        NSMutableString *d = [NSMutableString stringWithFormat:@"H%.0f ex%.0f |", H, extra];
        for (UIView *sv in av.subviews) {
            [d appendFormat:@" %@:%.0f/%.0f", [NSStringFromClass(sv.class) stringByReplacingOccurrencesOfString:@"TUISystemInputAssistant" withString:@"~"], sv.frame.origin.y, sv.frame.size.height];
            for (UIView *c in sv.subviews) [d appendFormat:@"[%@:%.0f/%.0f]", [NSStringFromClass(c.class) substringToIndex:MIN((NSUInteger)10, NSStringFromClass(c.class).length)], c.frame.origin.y, c.frame.size.height];
        }
        gDiagAV = d;
    }
    if (!collapsedNow) KKSquashAssist(av, tb, bd, H, base, extra, 0);
    tb.frame = CGRectMake(0, base, W, extra);
    [av bringSubviewToFront:tb];
    KKAlignToTopRow(tb);
}

// 只有「完成 / 上一项 / 下一项」这类按钮的系统工具条（Reynard 等浏览器、很多表单用的就是它）
static BOOL KKIsDoneBar(UIView *acc) {
    if (![acc isKindOfClass:UIView.class]) return NO;
    NSMutableArray *q = [NSMutableArray arrayWithObject:acc];
    int depth = 0;
    while (q.count && depth++ < 12) {
        UIView *v = q.firstObject; [q removeObjectAtIndex:0];
        if ([v isKindOfClass:UIToolbar.class]) {
            NSArray *items = ((UIToolbar *)v).items;
            if (items.count == 0 || items.count > 6) return NO;
            for (UIBarButtonItem *it in items) if (it.customView) return NO;
            return YES;
        }
        [q addObjectsFromArray:v.subviews];
    }
    return NO;
}

%group InputSet
%hook UIInputViewSet
// 所有输入附件栏最后都汇总到这里：网页输入框的「完成」条（WebKit 自带的或浏览器自己加的）在这里拿掉
- (id)initWithInputView:(id)iv accessoryView:(id)acc assistantView:(id)asv isKeyboard:(BOOL)kb {
    {
        // 2.9.9：记下 App 自己的附件栏（不算网页「完成」条、表单条和我们自己的工具栏）
        UIResponder *r0 = KKInputResponder();
        Class wk0 = objc_getClass("WKContentView");
        BOOL own = acc && kb && ![acc isKindOfClass:KKToolbar.class] && !(wk0 && [r0 isKindOfClass:wk0]) &&
                   ![NSStringFromClass([acc class]) containsString:@"FormAccessory"] && !KKIsDoneBar(acc);
        gAppOwnBar = own;
    }
    if (acc && gDebug) gDiagAcc = [NSString stringWithFormat:@"%@ r=%@", NSStringFromClass([acc class]), NSStringFromClass([KKInputResponder() class])];
    if (acc && KKOn() && KKEmbedMode() && KKB(@"HideWebBar")) {
        UIResponder *r = KKInputResponder();
        Class wk = objc_getClass("WKContentView");
        if ((wk && [r isKindOfClass:wk]) || [NSStringFromClass([acc class]) containsString:@"FormAccessory"] || KKIsDoneBar(acc)) {
            acc = nil;
            if (gDebug) gDiagAcc = [gDiagAcc stringByAppendingString:@" 已去掉"];
        }
    }
    return %orig(iv, acc, asv, kb);
}
%end
%end

// 候选词字体（按字号缓存，设置变了清空）
static BOOL KKInCandidate(UIView *v);
static BOOL KKIsKeyboardWindow(UIWindow *w);
static void KKStripCandCell(UICollectionViewCell *c) {
    if (!gOn || gSB) return;
    UIWindow *w = c.window;
    if (!w || !KKIsKeyboardWindow(w) || !KKInCandidate(c)) return;
    if (KKExtKBNow()) return;
    if (c.backgroundView && !c.backgroundView.hidden) c.backgroundView.hidden = YES;
    if (c.selectedBackgroundView && !c.selectedBackgroundView.hidden) c.selectedBackgroundView.hidden = YES;
    CGFloat H = c.bounds.size.height;
    for (UIView *host in @[c, c.contentView]) for (UIView *v in host.subviews) {
        if (v == c.contentView || v.hidden || [v isKindOfClass:UILabel.class] || [v isKindOfClass:UIImageView.class]) continue;
        if (v.bounds.size.height < H * 0.5 || v.subviews.count > 0) continue;
        CGFloat a = 0; [v.backgroundColor getWhite:NULL alpha:&a];
        if (a > 0.01 || v.layer.backgroundColor) v.hidden = YES;
    }
    if (c.layer.cornerRadius > 0.5 && c.backgroundColor) c.backgroundColor = UIColor.clearColor;
    if (c.contentView.layer.cornerRadius > 0.5 && c.contentView.backgroundColor) c.contentView.backgroundColor = UIColor.clearColor;
}
static UIFont *KKCandFont(CGFloat cur) {
    NSInteger f = [KKP(@"CandFont") integerValue];
    CGFloat sz = [KKP(@"CandSize") doubleValue]; if (sz < 10) sz = cur;
    NSNumber *key = @(cur);
    id hit = gCandFontCache[key];
    if (hit) return hit == NSNull.null ? nil : hit;
    UIFont *font = nil;
    switch (f) {
        case 1: font = [UIFont fontWithName:@"PingFangSC-Medium" size:sz]; break;
        case 2: font = [UIFont fontWithName:@"PingFangSC-Light" size:sz]; break;
        case 3: font = [UIFont fontWithName:@"STSongti-SC-Regular" size:sz] ?: [UIFont fontWithName:@"PingFangSC-Regular" size:sz]; break;
        case 4: font = [UIFont fontWithName:@"PingFangSC-Semibold" size:sz]; break;
        default: font = sz != cur ? [UIFont systemFontOfSize:sz] : nil; break;
    }
    gCandFontCache[key] = font ?: (id)NSNull.null;
    return font;
}
static BOOL KKInCandidate(UIView *v) {
    for (int i = 0; v && i < 9; i++, v = v.superview) if (KKClassFlag(v.class) == 2) return YES;
    return NO;
}
// 键盘所在的窗口（UITextEffectsWindow 及其子类 UIRemoteKeyboardWindow）
static BOOL KKIsKeyboardWindow(UIWindow *w) {
    static Class tew; static dispatch_once_t once;
    dispatch_once(&once, ^{ tew = objc_getClass("UITextEffectsWindow"); });
    return tew && [w isKindOfClass:tew];
}

// 打字状态变了（有没有拼音在组字）：改候选栏高度
static id KKIWC(void) {
    Class c = objc_getClass("UIInputWindowController");
    if ([c respondsToSelector:@selector(sharedInputWindowController)]) return ((id (*)(id, SEL))objc_msgSend)(c, @selector(sharedInputWindowController));
    return nil;
}
// 2.9.9：不再调 candidateBarWillChangeHeight:withDuration:——那是系统「展开候选」自己走的通道，
// 九宫格组字时一推它，系统就进了候选展开态（按键整片藏掉、右上变成 ^ 收起箭头）。现在只让系统重新问一次高度
static void KKNudgeHeight(CGFloat delta) {
    @try {
        id iwc = KKIWC();
        if ([iwc respondsToSelector:@selector(candidateBarWillChangeHeight:withDuration:)])
            ((void (*)(id, SEL, double, double))objc_msgSend)(iwc, @selector(candidateBarWillChangeHeight:withDuration:), delta, 0.18);
        if ([iwc respondsToSelector:@selector(updateViewSizingConstraints)]) ((void (*)(id, SEL))objc_msgSend)(iwc, @selector(updateViewSizingConstraints));
        UIView *v = [iwc respondsToSelector:@selector(view)] ? [iwc view] : nil;
        [v setNeedsLayout]; [v layoutIfNeeded];
    } @catch (NSException *e) {}
}
static void KKRefreshAssistHeight(void) {
    @try {
        id iwc = KKIWC();
        if ([iwc respondsToSelector:@selector(updateViewSizingConstraints)]) ((void (*)(id, SEL))objc_msgSend)(iwc, @selector(updateViewSizingConstraints));
        UIView *v = [iwc respondsToSelector:@selector(view)] ? [iwc view] : nil;
        [v setNeedsLayout]; [v layoutIfNeeded];
    } @catch (NSException *e) {}
}
// 键盘在屏幕上时由计时器调用：每次只做一次 hasMarkedText + 一个缓存视图的高度检查
static void KKUpdateIdle(void) {
    UIView *av = gAV;
    if (KKSharedMode()) {
        if (!av.window) return;
        BOOL composing = KKTyping();
        BOOL expanded = (!composing && KKEmbedWanted()) ? KKAssistExpanded(av, objc_getAssociatedObject(av, kKKEmbedKey)) : NO;
        if (composing != gLastComposing || expanded != gLastExpanded) [av setNeedsLayout];
        else {
            // 2.10.22：自动纠正（用户 IMG_3474：偶尔工具栏压在候选字上）。只在状态切换时重排不够：系统更新候选后会把候选视图重新显示出来。
            // 实际状态和应有状态对不上（该藏没藏 / 工具栏显示时候选视图又可见）就重排一次
            KKToolbar *tb = objc_getAssociatedObject(av, kKKEmbedKey);
            BOOL show = !composing && !expanded;
            BOOL bad = tb && (show == tb.hidden);
            if (!bad && tb && !tb.hidden) {
                id bd = [av respondsToSelector:@selector(backdropView)] ? [av valueForKey:@"backdropView"] : nil;
                UIView *avbg = objc_getAssociatedObject(av, kKKAVBGKey);
                for (UIView *sv in av.subviews) if (sv != tb && sv != bd && sv != avbg && !sv.hidden && sv.alpha > 0.01) { bad = YES; break; }
            }
            if (bad) [av setNeedsLayout];
        }
        static BOOL heightComposing;
        {
            if (!gSharedShrinkBroken && composing != heightComposing) {
                heightComposing = composing;
                // 组字状态变了：让系统重新问一次候选栏高度（打字时恢复原高、打完再压低）
                KKRefreshAssistHeight();
                CGFloat orig = gSharedOrigH;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    UIView *a = gAV;
                    if (!a.window || !KKComposing()) return;
                    // 在打字但候选栏还是压低的高度：系统不配合，本进程放弃压低并还原
                    if (orig > 0 && a.bounds.size.height < orig - 2) {
                        gSharedShrinkBroken = YES;
                        KKNudgeHeight(orig - a.bounds.size.height);   // 2.9.17：恢复 2.9.8 的兜底（用候选栏改高度的通道再推一次）
                    }
                });
            }
        }
        return;
    }
    // 展开候选时工具栏让开（展开不一定触发重新排版，这里顺手看一眼）
    if (av.window) {
        KKToolbar *tb = objc_getAssociatedObject(av, kKKEmbedKey);
        if (tb && KKAssistExpanded(av, tb) != tb.hidden) [av setNeedsLayout];
    }
    BOOL composing = KKComposing();
    // 之前改高度失败卡住了：等不在组字时 reload 一次恢复
    if (gNeedRestore && !composing) { gNeedRestore = NO; gIdleCollapsed = NO; [KKInputResponder() reloadInputViews]; return; }
    BOOL want = NO && KKOn() && KKB(@"CandAutoHide") && KKEmbedWanted() && !gAutoHideBroken;   // 2.9.24：候选栏始终显示
    BOOL collapse = want && !composing;
    if (collapse == gIdleCollapsed) return;
    CGFloat oldH = av.bounds.size.height;
    gIdleCollapsed = collapse;
    CGFloat expect = collapse ? KKEmbedH() : 0;   // 展开时不知道系统原高度，只检查变大了
    KKNudgeHeight(collapse ? -(oldH - KKEmbedH()) : 45);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *a = gAV;
        if (!a.window) return;
        CGFloat h = a.bounds.size.height;
        BOOL ok = collapse ? fabs(h - expect) < 2 : h > oldH + 10;
        if (ok) return;
        // 系统没跟着改：这次进程里不再收起；卡在收起状态的话等打完字恢复
        gAutoHideBroken = YES;
        if (!collapse) gNeedRestore = YES;
        else gIdleCollapsed = NO;
    });
}

// 2.10.0：候选栏展开成整块候选网格时（用户截图 IMG_3456），网格背景是系统灰，不是配色方案 / iOS 26 的键盘底色。
// 展开（高 > 150）时：系统的毛玻璃 / 背景层藏掉，底色换成键盘底色；收起时还原。图片主题、第三方键盘不管
static const void *kKKGridHidKey = &kKKGridHidKey;
static const void *kKKGridPicKey = &kKKGridPicKey;
static void KKGridBG(UIView *v) {
    BOOL pic = gPicTheme && gPicCG;
    BOOL want = KKOn() && (gStyle26 || KKB(@"ColorsEnabled") || pic) && !KKExtKBNow() && v.bounds.size.height > 150;
    // 2.10.1：画面主题也一样：网格后面铺同一张背景图（按窗口位置取图的对应部分）
    UIView *pv = objc_getAssociatedObject(v, kKKGridPicKey);
    if (!(want && pic)) { if (pv) pv.hidden = YES; }
    else {
        if (!pv) { pv = [UIView new]; pv.userInteractionEnabled = NO; pv.layer.contentsGravity = kCAGravityResize; objc_setAssociatedObject(v, kKKGridPicKey, pv, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        if (pv.superview != v) [v insertSubview:pv atIndex:0]; else [v sendSubviewToBack:pv];
        pv.hidden = NO; pv.frame = v.bounds;
        if ((__bridge CGImageRef)pv.layer.contents != gPicCG) pv.layer.contents = (__bridge id)gPicCG;
        pv.alpha = KKPicOpacity();
        if (v.window) pv.layer.contentsRect = KKPicContentsRect([v convertRect:v.bounds toView:nil]);
        CALayer *tl = nil; for (CALayer *l in pv.layer.sublayers) if ([l.name isEqualToString:@"kktint"]) tl = l;
        UIColor *ac = KKPicAccent();
        if (ac) {
            if (!tl) { tl = [CALayer layer]; tl.name = @"kktint"; [pv.layer addSublayer:tl]; }
            [CATransaction begin]; [CATransaction setDisableActions:YES];
            tl.frame = pv.bounds;
            tl.backgroundColor = [(gPicDark ? ac : KKMix(ac, UIColor.whiteColor, 0.6)) colorWithAlphaComponent:0.35].CGColor;
            [CATransaction commit];
        }
    }
    KKFD([NSString stringWithFormat:@"grid h=%.0f want=%d pic=%d cg=%d ext=%d", v.bounds.size.height, want, gPicTheme ? 1 : 0, gPicCG != NULL, KKExtKBNow()]);
    { static CGFloat lastH = -1; CGFloat h = v.bounds.size.height; if (fabs(h - lastH) > 20 && lastH >= 0) KKFDRedump(); lastH = h; }
    if (v.bounds.size.height > 150) KKFDGrid(v);
    NSMutableArray *hid = objc_getAssociatedObject(v, kKKGridHidKey);
    if (!want) {
        if (hid) { for (UIView *h in hid) h.hidden = NO; objc_setAssociatedObject(v, kKKGridHidKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); v.backgroundColor = nil; }
        return;
    }
    if (!hid) { hid = [NSMutableArray array]; objc_setAssociatedObject(v, kKKGridHidKey, hid, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    for (UIView *c in v.subviews) {
        NSString *cn = NSStringFromClass(c.class);
        if ([c isKindOfClass:UIVisualEffectView.class] || [cn containsString:@"Backdrop"]) {
            if (!c.hidden) { c.hidden = YES; [hid addObject:c]; }
        }
    }
    static UIColor *dyn; static NSInteger gen = -1;
    if (!dyn || gen != gPrefsGen) {
        gen = gPrefsGen;
        dyn = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) { return KKBaseColor(tc.userInterfaceStyle == UIUserInterfaceStyleDark); }];
    }
    if (v.backgroundColor != dyn) v.backgroundColor = dyn;
}
// 2.10.19：展开的候选网格是 TUICandidateGrid（390x261），溢出在 TUICandidateView（高 77）外面（2.10.17 诊断）→ 直接给网格上底
%group CandGrid2
%hook TUICandidateGrid
- (void)layoutSubviews {
    %orig;
    @try { KKGridBG((UIView *)self); } @catch (NSException *e) {}
}
%end
%end
%group CandGrid
%hook TUICandidateView
- (void)layoutSubviews {
    %orig;
    @try { KKGridBG((UIView *)self); } @catch (NSException *e) {}
}
%end
%end

%group CandFont
// 2.9.64：候选词的高亮框（第一个候选的圆角底）去掉
%hook UICollectionViewCell
- (void)layoutSubviews { %orig; KKStripCandCell(self); }
- (void)setSelected:(BOOL)v { %orig; KKStripCandCell(self); }
- (void)setHighlighted:(BOOL)v { %orig; KKStripCandCell(self); }
%end
%hook UILabel
// 2.10.1：暗色画面主题（星空等）候选栏 / 拼音行的字是深色，看不见（用户截图 IMG_3458）：强制白字
- (void)setTextColor:(UIColor *)c {
    if (gPicTheme && gPicDark && KKOn()) {
        UIWindow *w = self.window;
        if (w && KKIsKeyboardWindow(w) && self.superview && KKInCandidate(self.superview)) c = UIColor.whiteColor;
    }
    %orig(c);
}
- (void)didMoveToWindow {
    %orig;
    if (gPicTheme && gPicDark && KKOn() && self.window && KKIsKeyboardWindow(self.window) && self.superview && KKInCandidate(self.superview) && ![self.textColor isEqual:UIColor.whiteColor]) self.textColor = UIColor.whiteColor;
}
- (void)setText:(NSString *)t {
    %orig;
    if (gPicTheme && gPicDark && KKOn() && self.window && KKIsKeyboardWindow(self.window) && self.superview && KKInCandidate(self.superview) && ![self.textColor isEqual:UIColor.whiteColor]) self.textColor = UIColor.whiteColor;
    if (!gCandFontOn) return;
    // 先用窗口快速排除：在 App 自己的窗口里的标签直接跳过（绝大多数情况）
    UIWindow *w = self.window;
    if (w && !KKIsKeyboardWindow(w)) return;
    if (!self.superview || !KKInCandidate(self.superview)) return;
    UIFont *f = KKCandFont(self.font.pointSize);
    if (f && ![f isEqual:self.font]) self.font = f;
}
%end
%end

%group Assist
%hook UISystemInputAssistantViewController
- (double)preferredHeightForTraitCollection:(id)tc {
    double h = %orig;
    double r = [self kk_prefH:h];
    { static double lh = -1, lr = -1; if (h != lh || r != lr) { lh = h; lr = r; KKTL([NSString stringWithFormat:@"候选高 %.0f→%.0f ext%d", h, r, KKExtKBNow()]); } }
    return r;
}
%new
- (double)kk_prefH:(double)h {
    if (KKExtKBNow()) return (KKExtHolding() || CFAbsoluteTimeGetCurrent() - gExtSwitchAt < 1.5) ? 0 : h;   // 2.10.36：切换一开始系统候选栏就给 0，系统不先报带候选栏的中间高度（Reynard 的 Done 栏就不会先弹）   // 2.9.76：保持高度期间系统候选栏不算进第三方键盘
    // 系统本来不显示候选栏的输入框（如 Safari 地址栏的英文键盘）：我们强制显示时给工具栏需要的高度
    if (h <= 0 && gForcedAssist && KKEmbedWanted()) return KKSharedMode() ? MAX(KKSharedTargetH(), 30) : KKEmbedH();
    if (h > 0 && KKSharedMode()) {
        // 共用模式没在打字：候选栏压到工具栏需要的高度（去掉上下空白）；一打字就还原系统高度
        // 2.9.17：恢复压低（2.9.15 不压后九宫格工具栏上方空出一大块）。九宫格「按键整片没了」实际是候选视图里的背景被铺了面板，见 KKInCandidateBackdrop
        gSharedOrigH = h;
        // 2.9.36：高度固定为 max(系统高度, 工具栏一行)：打字 / 不打字都一样高，切换时键盘不跳；九宫格组字两行时系统本来更高，照用
        // 2.9.45：再和各输入模式见过的最大系统高度取大（记在本 App 里）：九宫格的候选栏比英文高，统一按最高的来，几种模式键盘一样高
        if (KKEmbedWanted() && !gLastExpanded) {
            CGFloat t = KKSharedTargetH();
            static CGFloat maxH = -1;
            NSString *mk = [NSString stringWithFormat:@"com.hark.keykit.assistmax.%.0f", UIScreen.mainScreen.bounds.size.width];
            if (maxH < 0) maxH = [[NSUserDefaults standardUserDefaults] doubleForKey:mk];
            if (h > maxH + 0.5 && h < 120 && !KKComposing()) { maxH = h; [[NSUserDefaults standardUserDefaults] setDouble:h forKey:mk]; }
            if (t >= 30) return MAX(MAX(h, t), maxH);
        }
        return h;
    }
    if (h > 0 && !KKSharedMode() && KKEmbedWanted()) {
        return gIdleCollapsed ? KKEmbedH() : h + KKEmbedH();
    }
    return h;
}
%end
%end
// 系统不给这个输入框显示候选栏时（英文键盘的网址栏 / 关了预测的输入框），为了放工具栏强制显示（安全模式下不做）
%group AssistShow
%hook UISystemInputAssistantViewController
- (BOOL)shouldBeShownForInputDelegate:(id)d inputViews:(id)views {
    BOOL r = %orig;
    gForcedAssist = NO;
    if (r || gSB || gSafeMode || !KKOn() || KKExtKBNow() || !KKEmbedWanted()) return r;
    id kb = nil;
    @try { kb = [views respondsToSelector:@selector(keyboard)] ? ((id (*)(id, SEL))objc_msgSend)(views, @selector(keyboard)) : nil; } @catch (NSException *e) {}
    if (!kb) return r;   // 没有系统键盘（硬件键盘 / 自定义输入视图）不强制
    gForcedAssist = YES;
    return YES;
}
%end
%end
%group Assist2
%hook TUISystemInputAssistantView
- (void)layoutSubviews {
    %orig;
    KKLayoutEmbedded((UIView *)self);
}
%end
%end

#pragma mark - 按键滑动 / 长按

@interface KKTouchInfo : NSObject
@property CGPoint start;
@property (copy) NSString *key;
@property (strong) NSDictionary *map;
@property BOOL swallowing;     // 已经开始拦截（不再转发移动）
@property BOOL consumed;       // 已执行动作，抬手时取消原按键
@property CFAbsoluteTime t0;   // 按下时间
@property CGPoint anchor;      // 最近一次「明显移动」后的位置
@property CFAbsoluteTime anchorT; // 最近一次明显移动的时间：手指在这里静止超过 kKKHoldStill（系统会弹出变体 ç ć č）就把这次触摸交还系统
@property (strong) NSTimer *timer;
@end
@implementation KKTouchInfo
@end

static NSMapTable *gTouches;
static BOOL gInternalCancel;   // 长按动作自己发的取消：保留触摸信息，抬手时据此吞掉这次触摸

static NSString *KKKeyID(UIKBTree *key) {
    if (!key) return nil;
    NSString *name = [key respondsToSelector:@selector(name)] ? key.name : @"";
    NSString *rep = [key respondsToSelector:@selector(representedString)] ? key.representedString : @"";
    if ([name containsString:@"Space"] || [rep isEqualToString:@" "]) return @"space";
    if ([name containsString:@"Delete"]) return @"delete";
    if ([name containsString:@"Shift"]) return @"shift";
    if ([name containsString:@"Return"] || [name containsString:@"Enter"] || [rep isEqualToString:@"\n"]) return @"return";
    if ([name containsString:@"International"] || [name containsString:@"Globe"]) return @"globe";
    if ([name containsString:@"Emoji"]) return @"emoji";
    if ([name containsString:@"Dictation"]) return @"dictation";
    if ([name containsString:@"More"] || [name containsString:@"Alternate"]) return @"more";
    if ([rep isEqualToString:@"，"]) return @",";
    if ([rep isEqualToString:@"。"]) return @".";
    if (rep.length == 1) return rep.lowercaseString;
    return nil;
}

static NSDictionary *KKMapForKey(NSString *k) {
    if (!k) return nil;
    NSDictionary *all = KKP(@"SwipeMap");
    if (![all isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *m = all[k];
    if (![m isKindOfClass:NSDictionary.class] || !m.count) return nil;
    return m;
}

static NSString *KKDir(CGPoint a, CGPoint b) {
    CGFloat dx = b.x - a.x, dy = b.y - a.y;
    CGFloat th = KKD(@"SwipeThreshold");
    if (th < 8) th = 22;
    if (MAX(fabs(dx), fabs(dy)) < th) return nil;
    if (fabs(dx) > fabs(dy)) return dx > 0 ? @"right" : @"left";
    return dy > 0 ? @"down" : @"up";
}

static BOOL KKSwipeOn(void) { return KKOn() && !gSafeMode && KKB(@"SwipeEnabled"); }

// 区分「快速上滑」和「按住不动等变体弹窗」：
// 手指每移动超过 kKKStillSlop 点就刷新 anchor/anchorT；只有在某处静止（移动 ≤ kKKStillSlop）累计 ≥ kKKHoldStill 秒，
// 才认为是长按（系统已/将弹出 ç 等变体），整个触摸交还系统，之后在弹窗里怎么滑都不触发滑键动作。
// 按下后直接往上滑（即使滑得慢、总时长超过 0.35 秒）只要一直在动，仍算滑键 → 触发 c=复制 等。
static const CGFloat kKKStillSlop = 6.0;
static const CFAbsoluteTime kKKHoldStill = 0.35;
static BOOL KKHeldStill(KKTouchInfo *info, CGPoint p) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - info.anchorT >= kKKHoldStill) return YES;   // 上次明显移动后已静止够久（含刚按下就不动）
    CGPoint a = info.anchor;
    if (hypot(p.x - a.x, p.y - a.y) > kKKStillSlop) { info.anchor = p; info.anchorT = now; }
    return NO;
}

// 上滑提示：在键帽右上角画小字
static const void *kKKHintsKey = &kKKHintsKey;
static void KKUpdateHints(UIKeyboardLayoutStar *ls) {
    gStar = ls;
    UIView *layer = objc_getAssociatedObject(ls, kKKHintsKey);
    if (!KKSwipeOn() || !KKB(@"SwipeHints") || ![ls respondsToSelector:@selector(keyplane)]) { [layer removeFromSuperview]; return; }
    UIKBTree *kp = ls.keyplane;
    NSString *kpName = [kp respondsToSelector:@selector(name)] ? kp.name : @"";
    NSString *sig = [NSString stringWithFormat:@"%@|%@|%ld|%p", kpName, NSStringFromCGRect(ls.bounds), (long)gPrefsGen, kp];
    if (layer && [layer.accessibilityIdentifier isEqualToString:sig] && layer.superview == ls) {
        // 没变化：只确保在最上层，不重建（避免打字卡顿）
        if (ls.subviews.lastObject != layer) [ls bringSubviewToFront:layer];
        return;
    }
    if (!layer) {
        layer = [UIView new];
        layer.userInteractionEnabled = NO;
        objc_setAssociatedObject(ls, kKKHintsKey, layer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    layer.accessibilityIdentifier = sig;
    if (layer.superview != ls) [ls addSubview:layer];
    layer.frame = ls.bounds;
    [ls bringSubviewToFront:layer];
    for (UIView *v in layer.subviews.copy) [v removeFromSuperview];
    NSArray *keys = [kp respondsToSelector:@selector(keys)] ? kp.keys : nil;
    UIColor *tint = [UIColor.secondaryLabelColor colorWithAlphaComponent:0.8];
    if (gPicTheme && !KKExtKB()) { UIColor *pf = KKPicCharFg(); if (pf) tint = [pf colorWithAlphaComponent:0.75]; }   // 2.10.24：画面主题角标跟键字色（IMG_3478 深色主题上看不见）
    for (UIKBTree *key in keys) {
        NSDictionary *m = KKMapForKey(KKKeyID(key));
        NSString *aid = m[@"up"] ?: m[@"down"] ?: m[@"left"] ?: m[@"right"];
        if (!aid) continue;
        CGRect f = key.frame;
        if (CGRectIsEmpty(f)) continue;
        UIView *hv;
        if ([aid hasPrefix:@"txt:"]) {
            UILabel *l = [UILabel new];
            l.text = [aid substringFromIndex:4];
            l.font = [UIFont systemFontOfSize:9 weight:UIFontWeightMedium];
            l.textColor = tint;
            [l sizeToFit];
            if (l.bounds.size.width > f.size.width / 2) l.bounds = CGRectMake(0, 0, f.size.width / 2, l.bounds.size.height);
            hv = l;
        } else {
            NSArray *info = KKActionMap()[aid];
            if (!info) continue;
            UIImageView *iv = [[UIImageView alloc] initWithImage:KKSymbol(info[2], 7, UIImageSymbolWeightSemibold)];
            iv.tintColor = tint;
            [iv sizeToFit];
            hv = iv;
        }
        hv.center = CGPointMake(CGRectGetMaxX(f) - hv.bounds.size.width / 2 - 6, CGRectGetMinY(f) + hv.bounds.size.height / 2 + 7);
        [layer addSubview:hv];
    }
}

// 2.9.6：iOS 26 两侧边距。系统 iPhone 键盘最外侧按键离边只有半个键距（3pt），iOS 26 真机约 7pt（kk-english.jpg）。
// 只在画面上把整块按键（键盘图、按下放大气泡、长按弹窗、滑键提示都在 UIKeyboardLayoutStar 的子层里）横向缩一点：
// sublayerTransform 绕中心缩放，只影响显示、不影响触摸——点击判定仍按系统原来的按键区域（边缘几 pt 的差距只会让边上更好点）
static void KKApplyKeyInset(UIView *star) {
    CGFloat W = star.bounds.size.width;
    BOOL want = KKOn() && !gSafeMode && (gStyle26 || gPicTheme) && !KKExtKB() &&
        UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone && W > 200;
    CATransform3D t = CATransform3DIdentity;
    if (want) {
        CGFloat m0 = 3, m = kKKEdge;
        CGFloat sx = (W - 2 * m) / (W - 2 * m0);
        if (sx > 0.9 && sx < 1) t = CATransform3DMakeScale(sx, 1, 1);
    }
    if (!CATransform3DEqualToTransform(star.layer.sublayerTransform, t)) star.layer.sublayerTransform = t;
}

%group Swipe

%hook UIKeyboardLayoutStar

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    { BOOL was = KKTyping(); gLastKeyAt = CFAbsoluteTimeGetCurrent(); if (!was && KKSharedMode()) [gAV setNeedsLayout]; }   // 2.9.37
    if (KKSwipeOn() && [self respondsToSelector:@selector(keyHitTest:)]) {
        if (!gTouches) gTouches = [NSMapTable weakToStrongObjectsMapTable];
        for (UITouch *t in touches) {
            CGPoint p = [t locationInView:self];
            NSString *k = KKKeyID([self keyHitTest:p]);
            NSDictionary *m = KKMapForKey(k);
            if (!m) continue;
            KKHapticPrepare();
            KKTouchInfo *info = [KKTouchInfo new];
            info.start = p; info.key = k; info.map = m; info.t0 = CFAbsoluteTimeGetCurrent();
            info.anchor = p; info.anchorT = info.t0;
            NSString *longAid = m[@"long"];
            if (longAid.length) {
                double delay = KKD(@"LongPressDelay");
                if (delay < 0.2) delay = 0.45;
                __weak KKTouchInfo *wi = info;
                __weak UIKeyboardLayoutStar *ws = self;
                info.timer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer *tm) {
                    KKTouchInfo *si = wi;
                    if (!si || si.swallowing || si.consumed) return;
                    si.consumed = YES; si.swallowing = YES;
                    // 先取消原按键（避免长按弹出变体字母），再执行
                    if (ws) { gInternalCancel = YES; [ws touchesCancelled:[NSSet setWithObject:t] withEvent:nil]; gInternalCancel = NO; }
                    KKPerform(longAid);
                }];
            }
            [gTouches setObject:info forKey:t];
        }
    }
    %orig;
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!gTouches.count) { %orig; return; }
    NSMutableSet *pass = [NSMutableSet set];
    for (UITouch *t in touches) {
        KKTouchInfo *info = [gTouches objectForKey:t];
        if (!info) { [pass addObject:t]; continue; }
        if (info.swallowing) continue;
        // 没配长按动作、手指静止按住超过 0.35 秒：系统可能已弹出变体（ç ć č），交还系统，不再当滑键处理
        // （一直在动的慢速上滑不算按住，照样触发滑键）
        if (![info.map[@"long"] length] && KKHeldStill(info, [t locationInView:self])) {
            [info.timer invalidate]; [gTouches removeObjectForKey:t]; [pass addObject:t]; continue;
        }
        NSString *d = KKDir(info.start, [t locationInView:self]);
        if (d && [info.map[d] length]) {
            // 进入手势：停掉长按计时，不再把移动交给键盘（避免滑行输入 / 光标拖动）
            info.swallowing = YES;
            [info.timer invalidate];
            continue;
        }
        if (d) [info.timer invalidate];   // 往没配置的方向滑：交给系统
        [pass addObject:t];
    }
    if (pass.count == touches.count) %orig;
    else if (pass.count) %orig(pass, event);
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!gTouches.count) { %orig; return; }
    NSMutableSet *pass = [NSMutableSet set], *cancel = [NSMutableSet set];
    NSMutableArray *todo = [NSMutableArray array];
    for (UITouch *t in touches) {
        KKTouchInfo *info = [gTouches objectForKey:t];
        if (!info) { [pass addObject:t]; continue; }
        [info.timer invalidate];
        [gTouches removeObjectForKey:t];
        if (info.consumed) continue;  // 长按已执行并取消过
        if (!info.swallowing && ![info.map[@"long"] length] && KKHeldStill(info, [t locationInView:self])) { [pass addObject:t]; continue; }
        NSString *d = KKDir(info.start, [t locationInView:self]);
        NSString *aid = d ? info.map[d] : nil;
        if (aid.length) { [cancel addObject:t]; [todo addObject:aid]; }
        else [pass addObject:t];
    }
    if (cancel.count) [self touchesCancelled:cancel withEvent:event];
    if (pass.count == touches.count) %orig;
    else if (pass.count) %orig(pass, event);
    for (NSString *aid in todo) KKPerform(aid);
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!gInternalCancel) for (UITouch *t in touches) { KKTouchInfo *i = [gTouches objectForKey:t]; [i.timer invalidate]; [gTouches removeObjectForKey:t]; }
    %orig;
}

- (void)layoutSubviews {
    %orig;
    KKUpdateHints(self);
    KKApplyKeyInset(self);
}

- (void)setKeyplaneName:(NSString *)name {
    %orig;
    KKUpdateHints(self);
}

%end
%end

#pragma mark - 底部 Dock

static const void *kKKDockKey = &kKKDockKey;

static void KKCollectControls(UIView *v, UIView *skip, NSMutableArray *out) {
    for (UIView *c in v.subviews) {
        if (c == skip) continue;
        if ([c isKindOfClass:UIControl.class] && c.bounds.size.width > 4) { [out addObject:c]; continue; }
        KKCollectControls(c, skip, out);
    }
}

@interface KKDockBox : UIScrollView
@property NSInteger gen;
@property BOOL pillStyle;
@property (strong) UIView *globeBG, *micBG;   // 2.9.6：系统地球 / 麦克风后面垫的按键风格底块
@property (strong) NSMutableArray<UIView *> *buttons;
@property (weak) UIView *globe, *mic;
@property CGFloat lastCY, lastGX;   // 2.9.8：上次对齐用的系统图标位置（排版后复查用）
@property NSInteger recheck;
@end
@implementation KKDockBox
@end

// 系统地球 / 麦克风图标本身的中心（按钮的点击区域比图标高，用它的中心会偏下）；最多看 40 个子视图
static UIView *KKGlyphView(UIView *c) {
    UIView *best = nil;
    NSMutableArray *q = [NSMutableArray arrayWithObject:c];
    NSUInteger i = 0;
    while (i < q.count && i < 40) {
        UIView *v = q[i++];
        if (v != c && !v.hidden && v.bounds.size.width > 4 && v.bounds.size.height > 4 &&
            (([v isKindOfClass:UIImageView.class] && ((UIImageView *)v).image) || v.layer.contents)) { best = v; break; }
        [q addObjectsFromArray:v.subviews];
    }
    return best;
}
// 底栏图标色：同系统地球/麦克风的灰；图片主题 + 键盘配色设了功能键字色时用用户字色（2.9.7）
static UIColor *KKDockColor(void) {
    static UIColor *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        if (KKExtKB()) return tc.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:0.90 alpha:1] : [UIColor colorWithRed:0.36 green:0.37 blue:0.40 alpha:1];   // 2.9.9：第三方键盘下不跟图片主题
        UIColor *u = KKPicUserFuncFg(tc); if (u) return u;
        if (gPicTheme) { UIColor *pc = KKPicGlyphFor(YES); if (pc) return pc; }   // 2.9.9：按底栏那一块图片亮度
        return [KKGlyphColor() resolvedColorWithTraitCollection:tc];
    }]; });
    return c;
}

// 系统按钮后面垫一块按键风格的底
static UIView *KKDockBG(UIView *dock, UIView *cur) {
    UIView *bg = cur ?: [UIView new];
    bg.userInteractionEnabled = NO;
    bg.backgroundColor = KKPillColors()[0];
    KKKeyFace(bg);
    if (bg.superview != dock) [dock insertSubview:bg atIndex:0];
    else [dock sendSubviewToBack:bg];
    return bg;
}
// 2.9.8：系统地球 / 麦克风图标在底栏里的真实位置。UIKeyboardDockItemButton（UIButton 子类）自己重写了
// -imageRectForContentRect:，图标位置由按钮在自己的 layoutSubviews 里算 —— 在底栏 layoutSubviews 里量时按钮可能还没排版，
// 量到的是旧位置（2.9.6/2.9.7 的块比图标高、图标掉到块下面就是这个原因；再加上 transform 后系统重新 setFrame 位置乱掉）。
// 现在先让按钮排版完，再按系统自己的 imageRect 量；不再 transform 系统按钮，改为把我们的块对齐到系统图标
static CGRect KKSysGlyphRect(UIView *btn, UIView *dock) {
    if (!btn) return CGRectNull;
    @try {
        [btn layoutIfNeeded];
        if ([btn isKindOfClass:UIButton.class]) {
            UIButton *b = (UIButton *)btn;
            UIImageView *iv = b.imageView;
            if (iv.image && !iv.hidden && iv.bounds.size.width > 2 && iv.bounds.size.height > 2) return [iv convertRect:iv.bounds toView:dock];
            CGRect ir = [b imageRectForContentRect:[b contentRectForBounds:b.bounds]];
            if (ir.size.width > 2 && ir.size.height > 2) return [b convertRect:ir toView:dock];
        }
    } @catch (NSException *e) {}
    UIView *gv = KKGlyphView(btn) ?: btn;
    return [gv convertRect:gv.bounds toView:dock];
}
static CGFloat KKScreenCornerRadius(void) {
    static CGFloat r = -1;
    if (r < 0) {
        r = 0;
        @try { id v = [UIScreen.mainScreen valueForKey:@"_displayCornerRadius"]; if ([v respondsToSelector:@selector(doubleValue)]) r = [v doubleValue]; } @catch (NSException *e) {}
    }
    return r;
}
// 2.9.95：系统地球 / 右下角按钮的彩色：从工具栏彩色图标同一套颜色里随机挑（每次改设置重新随机，两个不同色）
static UIColor *KKRandIconColor(int which) {
    static NSArray *cols; if (!cols) cols = @[KKRGB(0x5B8DEF), KKRGB(0xD9A23B), KKRGB(0x4FA36B), KKRGB(0x8C7AE6), KKRGB(0xD9667B), KKRGB(0x3BA7B5)];
    static NSInteger gen = -1; static NSUInteger pick[2];
    if (gen != gPrefsGen) {
        gen = gPrefsGen;
        pick[0] = arc4random_uniform((uint32_t)cols.count);
        pick[1] = (pick[0] + 1 + arc4random_uniform((uint32_t)cols.count - 1)) % cols.count;
    }
    return cols[pick[which & 1]];
}
// 2.10.56：系统地球 / 右下角按钮的图标比工具栏、底栏自己的图标大（IMG_3526）：按同字号的 globe 线条图标高度等比缩小，
// 图标中心保持不动（块和复查都按图标中心对齐）
// 2.10.62：按图片里真正有笔画的部分量高度（系统地球图片带透明留白，按图片框量会缩过头，IMG_3531）
// 2.10.67：缩放系统地球三版都对不准（IMG_3542/3547/3548，地球 44 对复制 56）。改成藏掉系统地球图标，
// 在原位置盖一个我们自己画的地球（同一套线条图标，字号 1.25 倍 ≈ 复制/粘贴的高度），点按仍由系统按钮处理
static const void *kKKGlobeOv = &kKKGlobeOv;
static const void *kKKMicOv = &kKKMicOv;
static const void *kKKOvSrc = &kKKOvSrc;
// 2.10.68：右下角系统按钮同样处理（用户：右下角那个呢）。sym 为空时用系统按钮自己的图：符号图按 1.25 倍字号重配，位图按高度放大
static const void *kKKHideSysGlyph = &kKKHideSysGlyph;   // 2.10.94：系统按钮的图标由我们的覆盖图代替，按住时系统别再显示自己的
static void KKSysOverlay(UIView *dock, UIView *sv, CGRect gR, const void *slot, NSString *sym) {
    if (!dock) return;
    UIImageView *ov = objc_getAssociatedObject(dock, slot);
    UIView *gv = nil;
    if (sv) gv = [sv isKindOfClass:UIButton.class] ? (UIView *)((UIButton *)sv).imageView : KKGlyphView(sv);
    BOOL show = sv && !sv.hidden && gv && !CGRectIsNull(gR) && gR.size.height > 2;
    if (!show) { ov.hidden = YES; if (gv) gv.alpha = 1; if (sv) objc_setAssociatedObject(sv, kKKHideSysGlyph, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); return; }
    UIImage *im = nil; CGSize sz = CGSizeZero;
    CGFloat pt = KKToolGlyph() * 1.25;
    if (sym.length) {
        im = KKOutlineSymbol(sym, pt, UIImageSymbolWeightRegular) ?: KKSymbol(sym, pt, UIImageSymbolWeightRegular);
        sz = im.size;
    } else {
        UIImage *src = nil;
        if ([sv isKindOfClass:UIButton.class]) src = ((UIButton *)sv).imageView.image ?: [(UIButton *)sv imageForState:UIControlStateNormal];
        if (!src && [gv isKindOfClass:UIImageView.class]) src = ((UIImageView *)gv).image;
        UIImage *last = objc_getAssociatedObject(dock, kKKOvSrc);
        if (!src && ov.image) src = last;   // 系统图被我们藏着时仍用上次的
        if (!src) { ov.hidden = YES; gv.alpha = 1; return; }
        objc_setAssociatedObject(dock, kKKOvSrc, src, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (src.isSymbolImage) {
            im = [src imageByApplyingSymbolConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:pt weight:UIImageSymbolWeightRegular]] ?: src;
            sz = im.size;
        } else {
            im = src;
            // 2.10.69：位图按框放大在讯飞下过大、冲出方块（IMG_3549）→ 高度直接等于我们画的地球高度
            UIImage *gl = KKOutlineSymbol(@"globe", pt, UIImageSymbolWeightRegular);
            CGFloat h = gl ? gl.size.height : MIN(gR.size.height, 24);
            sz = CGSizeMake(src.size.height > 0 ? h * src.size.width / src.size.height : h, h);
        }
    }
    if (!im) { ov.hidden = YES; gv.alpha = 1; return; }
    if (!ov) {
        ov = [UIImageView new]; ov.userInteractionEnabled = NO; ov.contentMode = UIViewContentModeScaleAspectFit;
        objc_setAssociatedObject(dock, slot, ov, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (ov.superview != dock) [dock addSubview:ov];
    [dock bringSubviewToFront:ov];
    if (ov.image != im) ov.image = [im imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIColor *tc = sv.tintColor ?: UIColor.labelColor;
    if (![ov.tintColor isEqual:tc]) ov.tintColor = tc;
    ov.bounds = CGRectMake(0, 0, sz.width, sz.height);
    ov.center = CGPointMake(CGRectGetMidX(gR), CGRectGetMidY(gR));
    ov.hidden = NO;
    gv.alpha = 0;
    objc_setAssociatedObject(sv, kKKHideSysGlyph, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
static void KKGlobeOverlay(UIView *dock, UIView *globe, CGRect gR) { KKSysOverlay(dock, globe, gR, kKKGlobeOv, @"globe"); }
static void KKMicOverlay(UIView *dock, UIView *mic, CGRect mR) { KKSysOverlay(dock, mic, mR, kKKMicOv, nil); }
static void KKScaleSysDockGlyphs(UIView *dock, UIView *globe, UIView *mic, CGRect gR, CGRect mR) {
    static CGFloat tH = -1; static NSInteger gen = -1;
    if (gen != gPrefsGen || tH <= 0) {
        gen = gPrefsGen;
        UIImage *ref = KKOutlineSymbol(@"globe", KKToolGlyph(), UIImageSymbolWeightRegular) ?: KKSymbol(@"globe", KKToolGlyph(), UIImageSymbolWeightRegular);
        // 2.10.66：2.10.62~65 真机实测地球都只和撤销一样大（IMG_3542/3544，复制 44、地球 32）。不再量笔画，
        // 按图片框对齐同字号地球后再放大 1.3 倍（≈复制/粘贴图标的高度，用户要和它们一样大）
        tH = ref ? ref.size.height * 1.3 : 0;
    }
    if (tH <= 0) return;
    if (globe) globe.transform = CGAffineTransformIdentity;
    KKGlobeOverlay(dock, globe, gR);
    if (mic) mic.transform = CGAffineTransformIdentity;
    KKMicOverlay(dock, mic, mR);
}
static void KKLayoutDockPills(UIView *dock, KKDockBox *box, UIView *globe, UIView *mic, NSInteger per) {
    CGFloat W = dock.bounds.size.width;
    BOOL gOn = globe && !globe.hidden, mOn = mic && !mic.hidden;
    CGRect gR = gOn ? KKSysGlyphRect(globe, dock) : CGRectNull, mR = mOn ? KKSysGlyphRect(mic, dock) : CGRectNull;
    if (gOn && CGRectIsNull(gR)) gOn = NO;
    if (mOn && CGRectIsNull(mR)) mOn = NO;
    // 整行同一个 y：系统图标的中心（地球优先）；都隐藏时按系统按钮（隐藏的也在原位）量
    CGFloat cy = 22;
    if (gOn) cy = CGRectGetMidY(gR);
    else if (mOn) cy = CGRectGetMidY(mR);
    else if (globe) cy = CGRectGetMidY(KKSysGlyphRect(globe, dock));
    else if (mic) cy = CGRectGetMidY(KKSysGlyphRect(mic, dock));
    box.lastCY = cy; box.lastGX = gOn ? CGRectGetMidX(gR) : -1;
    CGFloat bh = KKBtnH();
    CGFloat def = KKDefaultBtnW(W);
    CGFloat bw = gToolbarBtnW > 0 ? MIN(gToolbarBtnW, def * 1.6) : def;   // 和工具栏按钮同宽
    // 两侧边距：7pt，且按钮下沿不被屏幕圆角切到（离屏幕底越近，圆角吃得越多）
    CGFloat side = kKKEdge;
    UIWindow *win = dock.window;
    if (win) {
        CGRect r = [dock convertRect:CGRectMake(0, cy - bh / 2, W, bh) toView:win];
        CGFloat db = win.bounds.size.height - CGRectGetMaxY(r);
        // 2.10.56：首次弹出时键盘还在往上滑，底栏在屏幕外 → 按屏幕圆角算出的边距很大，按钮被挤窄（IMG_3527）。
        // 底栏没贴到屏幕底时，按「底栏最终贴屏幕底」估算
        CGRect dk = [dock convertRect:dock.bounds toView:win];
        if (fabs(CGRectGetMaxY(dk) - win.bounds.size.height) > 1) db = dock.bounds.size.height - (cy + bh / 2);
        side = MAX(side, ceil(KKCornerClear(KKScreenCornerRadius() * 1.1, MAX(0, db), 5.5)) + 1);
        CGFloat lx = CGRectGetMinX(r), rx = win.bounds.size.width - CGRectGetMaxX(r);
        side = MAX(side - MIN(lx, rx), kKKEdge);
    }
    NSUInteger n = box.buttons.count;
    NSUInteger slotsItems = MIN((NSUInteger)MAX(per, 1), MAX(n, (NSUInteger)1));
    if (n == 0) slotsItems = 0;
    NSUInteger N = slotsItems + (gOn ? 1 : 0) + (mOn ? 1 : 0);
    if (N == 0) { box.hidden = YES; box.globeBG.hidden = YES; box.micBG.hidden = YES; return; }
    // 槽位中心：地球槽 = 系统地球图标中心，麦克风槽 = 系统麦克风图标中心（系统按钮不动，块对齐它们）；
    // 没有地球 / 麦克风的一端贴两侧边距；中间均分
    if (N * bw + (N - 1) * 6 > W - side * 2) bw = floor((W - side * 2 - 6 * (N - 1)) / N);
    CGFloat first = gOn ? CGRectGetMidX(gR) : side + bw / 2;
    CGFloat last = mOn ? CGRectGetMidX(mR) : W - side - bw / 2;
    if (N > 1 && last - first < (N - 1) * (bw + 4)) {
        // 系统图标离得太近放不下：块变窄
        bw = MAX(20, floor((last - first) / (N - 1)) - 4);
        if (!gOn) first = side + bw / 2;
        if (!mOn) last = W - side - bw / 2;
    }
    // 地球 / 麦克风贴着屏幕边时，块不出屏
    if (gOn) bw = MIN(bw, MAX(20, 2 * (first - 2)));
    if (mOn) bw = MIN(bw, MAX(20, 2 * (W - last - 2)));
    CGFloat pitch = N > 1 ? (last - first) / (N - 1) : 0;
    CGFloat (^cx)(NSUInteger) = ^CGFloat(NSUInteger k) {
        if (N > 1) return first + k * pitch;
        return gOn ? first : (mOn ? last : W / 2);
    };
    NSUInteger k = 0;
    if (gOn) {
        box.globeBG = KKDockBG(dock, box.globeBG);
        box.globeBG.hidden = NO;
        box.globeBG.frame = CGRectMake(round(cx(0) - bw / 2), round(cy - bh / 2), bw, bh);
        KKGlassLayers(box.globeBG);   // 2.10.88：和其他底栏按钮同款玻璃边
        k = 1;
        globe.tintColor = (KKB(@"ToolColorIcons") && !KKExtKB()) ? KKRandIconColor(0) : KKPillColors()[1];   // 2.9.95：开「彩色图标」时地球随机彩色
    } else box.globeBG.hidden = YES;
    if (mOn) {
        box.micBG = KKDockBG(dock, box.micBG);
        box.micBG.hidden = NO;
        box.micBG.frame = CGRectMake(round(cx(N - 1) - bw / 2), round(cy - bh / 2), bw, bh);
        KKGlassLayers(box.micBG);
        mic.tintColor = (KKB(@"ToolColorIcons") && !KKExtKB()) ? KKRandIconColor(1) : KKPillColors()[1];   // 2.9.95：右下角系统按钮同上
    } else box.micBG.hidden = YES;
    if (!slotsItems) { box.hidden = YES; return; }
    box.hidden = NO;
    // 自己的按钮放在一个横向分页的盒子里：盒子只盖住自己的槽位，不挡地球 / 麦克风的点击
    CGFloat step = N > 1 ? pitch : bw;
    if (step < bw) step = bw;
    CGFloat pad = (step - bw) / 2;
    CGFloat boxW = step * slotsItems;
    box.frame = CGRectMake(round(cx(k) - bw / 2 - pad), round(cy - bh / 2), boxW, bh);
    for (NSUInteger i = 0; i < n; i++) {
        NSUInteger page = i / slotsItems, j = i % slotsItems;
        box.buttons[i].frame = CGRectMake(page * boxW + pad + j * step, 0, bw, bh);
        if ([box.buttons[i] isKindOfClass:KKButton.class]) {   // 2.10.50：切到讯飞时底栏图标回默认色，切回系统键盘再彩色
            KKButton *db = (KKButton *)box.buttons[i];
            UIColor *t = (KKB(@"ToolColorIcons") && !KKExtKB()) ? KKActionTint(db.actionID) : KKPillColors()[1];
            if (![db.tintColor isEqual:t]) { db.tintColor = t; [db setTitleColor:t forState:UIControlStateNormal]; }
        }
    }
    NSUInteger pages = (n + slotsItems - 1) / slotsItems;
    box.contentSize = CGSizeMake(MAX(pages, (NSUInteger)1) * boxW, bh);
    box.scrollEnabled = pages > 1;
    box.pagingEnabled = YES;
    [dock bringSubviewToFront:box];
    KKScaleSysDockGlyphs(dock, globe, mic, gOn ? gR : CGRectNull, mOn ? mR : CGRectNull);
}

%group DockBtn
// 2.10.94：长按地球时系统按钮进高亮、重新排版，把我们藏起来的系统地球又显示出来，和覆盖图重叠（IMG_3572）
%hook UIKeyboardDockItemButton
- (void)layoutSubviews {
    %orig;
    if (objc_getAssociatedObject(self, kKKHideSysGlyph)) { UIImageView *iv = ((UIButton *)self).imageView; if (iv.alpha != 0) iv.alpha = 0; }
}
- (void)setHighlighted:(BOOL)h {
    %orig;
    if (objc_getAssociatedObject(self, kKKHideSysGlyph)) { UIImageView *iv = ((UIButton *)self).imageView; if (iv.alpha != 0) iv.alpha = 0; }
}
%end
%end

%group Dock
// 2.9.8「底栏位置」：整个键盘下移 = 把系统底部留白（底栏区域）缩短 DockOffset pt。
// Face ID 机型键盘高度 = 键盘面板 + +[UIKeyboardImpl deviceSpecificPaddingForInterfaceOrientation:inputMode:] 的 bottom（底栏区），
// Little12 / LittleX / HomeGesture 一类插件都是改这个 bottom 来调底栏区高度。缩短后键盘顶边、按键、工具栏、面板、背景都一起往下，
// 点击区域就是系统真实布局（不是视觉平移）。只在开了底栏、竖屏（或开了横屏显示）、系统本来就有底栏区（bottom > 30）时生效
%hook UIKeyboardImpl
+ (UIEdgeInsets)deviceSpecificPaddingForInterfaceOrientation:(long long)o inputMode:(id)m {
    UIEdgeInsets e = %orig;
    @try {
        BOOL land = (o == 3 || o == 4);
        // 2.9.21：按键上方模式，键盘顶部多留一行给工具栏（竖屏、系统键盘）
        // 2.9.61：切到讯飞时系统先按「新输入法」问这里，当前输入法还没换过来 → 先按系统键盘多给了一行工具栏高度（高度突然加一下）。
        // 优先看传进来的输入法本身是不是第三方
        BOOL mExt = NO;
        if (m && [m respondsToSelector:@selector(isExtensionInputMode)]) mExt = ((BOOL (*)(id, SEL))objc_msgSend)(m, @selector(isExtensionInputMode));
        if (KKOn() && !gSB && KKInKBMode() && KKB(@"ToolbarEnabled") && !land && !mExt && !KKExtKBNow()) e.top += KKEmbedH();
        if (KKOn() && !gSB && !land && (mExt || KKExtKBNow()) && KKExtHolding()) {   // 2.9.76：见 gExtHoldH
            CGFloat ch = KKCompatH();
            NSString *ck = [NSString stringWithFormat:@"com.hark.keykit.extcont.%.0f", UIScreen.mainScreen.bounds.size.width];
            static CGFloat mem = -1; if (mem < 0) mem = [[NSUserDefaults standardUserDefaults] doubleForKey:ck];
            if (ch > 240 && fabs(ch - mem) > 0.5) { mem = ch; [[NSUserDefaults standardUserDefaults] setDouble:ch forKey:ck]; }
            if (ch <= 0) ch = mem > 0 ? mem : -1;   // 第三方容器还没建：按上次见过的第三方内容高度
            gExtExtra = 0;
            if (ch > 0) { CGFloat extra = gExtHoldH - (ch + e.bottom); if (extra > 0.5 && extra < 150) { e.bottom += extra; gExtExtra = extra; } }
            KKTL([NSString stringWithFormat:@"保持 ch%.0f b%.0f", ch, e.bottom]);
            return e;
        }
        if (!KKOn() || !KKB(@"DockEnabled")) return e;
        // 2.9.62：第三方键盘（讯飞）不缩底边距：切过去的头几帧按缩过的排、随后系统又按原高度排，键盘整块往上跳一下
        if (mExt || KKExtKBNow()) return e;
        CGFloat off = MIN(MAX(KKD(@"DockOffset"), 0), 20);
        if (off < 0.5 || e.bottom < 30) return e;
        if (land && !KKB(@"DockLandscape")) return e;
        e.bottom = MAX(e.bottom - off, e.bottom * 0.6);
    } @catch (NSException *ex) {}
    return e;
}
%end
%hook UIKeyboardDockView
// 底栏区缩短后，如果系统底栏视图没跟着变矮而盖住了最下一排按键：底栏空白处的点击不吃掉，交给下面的按键
- (UIView *)hitTest:(CGPoint)pt withEvent:(UIEvent *)ev {
    UIView *r = %orig;
    if (r == self && KKOn() && KKB(@"DockEnabled")) {
        CGFloat off = MIN(MAX(KKD(@"DockOffset"), 0), 20);
        if (off >= 0.5 && pt.y < off) return nil;
    }
    return r;
}
- (void)layoutSubviews {
    // 2.9.8：系统排版前先把旧版本留下的 transform 清掉（带 transform 时系统 setFrame 会算错位置）
    KKDockBox *box0 = objc_getAssociatedObject(self, kKKDockKey);
    if (box0.globe) box0.globe.transform = CGAffineTransformIdentity;
    if (box0.mic) box0.mic.transform = CGAffineTransformIdentity;
    %orig;
    KKDockBox *box = objc_getAssociatedObject(self, kKKDockKey);
    if (!gDocks) gDocks = [NSHashTable weakObjectsHashTable];
    [gDocks addObject:self];
    CGFloat W = self.bounds.size.width;
    BOOL landscape = UIScreen.mainScreen.bounds.size.width > UIScreen.mainScreen.bounds.size.height;
    BOOL on = KKOn() && KKB(@"DockEnabled") && (!landscape || KKB(@"DockLandscape"));
    if (!on && !box) return;
    // 系统地球 / 麦克风按钮：缓存弱引用，还在本视图里就不再递归找
    UIView *globe = box.globe, *mic = box.mic;
    if (!box || (globe && ![globe isDescendantOfView:self]) || (mic && ![mic isDescendantOfView:self]) || (!globe && !mic)) {
        NSMutableArray *ctls = [NSMutableArray array];
        KKCollectControls(self, box, ctls);
        globe = nil; mic = nil;
        for (UIView *c in ctls) {
            CGRect f = [c convertRect:c.bounds toView:self];
            if (CGRectGetMidX(f) < W / 2) globe = c; else mic = c;
        }
    }
    if (!on) {
        // 关掉底栏：系统按钮恢复原样
        if (box) { box.hidden = YES; box.globeBG.hidden = YES; box.micBG.hidden = YES; globe.hidden = NO; mic.hidden = NO; globe.tintColor = nil; mic.tintColor = nil; KKGlobeOverlay(self, globe, CGRectNull); KKMicOverlay(self, mic, CGRectNull); globe.transform = CGAffineTransformIdentity; mic.transform = CGAffineTransformIdentity; }
        return;
    }
    // 底栏模式：0 都隐藏 1 仅地球 2 仅听写 3 都保留
    NSInteger mode = [KKP(@"DockSysMode") integerValue];
    globe.hidden = !(mode == 1 || mode == 3);
    mic.hidden = !(mode == 2 || mode == 3);
    NSArray *items = gDockItems;
    BOOL text = [KKP(@"DockStyle") integerValue] == 1;
    NSInteger per = MIN(MAX([KKP(@"DockPerPage") integerValue], 1), 8);
    BOOL paging = KKB(@"DockPaging");
    // 2.9.6：iOS 26 风格 / 图片主题且不是文字底栏时，底栏和工具栏一样：每个图标一个按键色圆角块，均分排开（地球 / 麦克风也垫同样的块）
    BOOL pillStyle = !text;   // 2.9.78：文字底栏除外；用户改要底栏图标也是字母键同款方块（2.9.35 曾去掉底块）
    if (!box || box.gen != gPrefsGen || box.pillStyle != pillStyle) {
        [box.globeBG removeFromSuperview]; [box.micBG removeFromSuperview];
        [box removeFromSuperview];
        box = [KKDockBox new];
        box.gen = gPrefsGen;
        box.pillStyle = pillStyle;
        box.buttons = [NSMutableArray array];
        box.showsHorizontalScrollIndicator = NO;
        box.showsVerticalScrollIndicator = NO;
        box.delaysContentTouches = NO;
        box.pagingEnabled = YES;
        box.clipsToBounds = YES;
        box.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        NSUInteger n = paging ? items.count : MIN(items.count, (NSUInteger)per);
        UIColor *dockC = KKDockColor();   // 和系统地球/麦克风同一种灰
        for (NSUInteger i = 0; i < n; i++) {
            if (pillStyle) {
                // 和工具栏按钮同一个构造：同底色 / 圆角 5.5 / 无阴影 / 同字号同颜色的线条图标
                KKButton *b = KKMakeButton(items[i], NO, YES, KKBtnH());
                b.isDock = YES;
                [box addSubview:b];
                [box.buttons addObject:b];
                continue;
            }
            KKButton *b = KKMakeButton(items[i], text, NO, 40);
            b.isDock = YES;
            b.tintColor = dockC;
            KKPicGlyphShadow(b);
            [b setTitleColor:dockC forState:UIControlStateNormal];
            b.contentEdgeInsets = UIEdgeInsetsZero;
            b.imageEdgeInsets = UIEdgeInsetsZero; b.titleEdgeInsets = UIEdgeInsetsZero;
            if (text) { [b setImage:nil forState:UIControlStateNormal]; b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium]; b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.6; }
            else { [b setTitle:nil forState:UIControlStateNormal]; [b setImage:KKOutlineSymbol(KKActionMap()[items[i]][2], KKToolGlyph(), UIImageSymbolWeightRegular) forState:UIControlStateNormal]; }
            [box addSubview:b];
            [box.buttons addObject:b];
        }
        objc_setAssociatedObject(self, kKKDockKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self addSubview:box];
    }
    box.globe = globe; box.mic = mic;
    box.hidden = NO;
    {
        // 2.9.96：第三方键盘（讯飞等）时宿主外观常被报成深色，底栏按钮变深灰（用户截图 IMG_3446）。
        // 用户要求和系统键盘时的默认底栏一样：第三方键盘时底栏跟屏幕外观走
        UIUserInterfaceStyle st = KKExtKBNow() ? UIScreen.mainScreen.traitCollection.userInterfaceStyle : UIUserInterfaceStyleUnspecified;
        for (UIView *v in @[box, box.globeBG ?: (UIView *)box, box.micBG ?: (UIView *)box])
            if (v.overrideUserInterfaceStyle != st) v.overrideUserInterfaceStyle = st;
    }
    // 2.9.8：「底栏位置」改为整个键盘下移（缩短系统底栏区，见上面 deviceSpecificPadding），这里不再单独平移底栏；系统按钮也不再 transform
    globe.transform = CGAffineTransformIdentity; mic.transform = CGAffineTransformIdentity;
    if (pillStyle) {
        KKLayoutDockPills(self, box, globe, mic, per);
        // 排版完再复查一次：系统按钮若在本轮之后又被排到别处（图标位置变了），重新对齐（最多连续 3 次，避免来回排版）
        __weak UIView *ws = self; __weak KKDockBox *wb = box;
        dispatch_async(dispatch_get_main_queue(), ^{
            UIView *d = ws; KKDockBox *b = wb;
            if (!d || !b || b.hidden || !d.window) return;
            UIView *g = b.globe, *mc = b.mic;
            CGFloat cy = -1, gx = -1;
            if (g && !g.hidden) { CGRect r = KKSysGlyphRect(g, d); cy = CGRectGetMidY(r); gx = CGRectGetMidX(r); }
            else if (mc && !mc.hidden) cy = CGRectGetMidY(KKSysGlyphRect(mc, d));
            if (cy < 0) return;
            if (fabs(cy - b.lastCY) > 1 || (gx >= 0 && fabs(gx - b.lastGX) > 1)) {
                if (b.recheck++ < 3) [d setNeedsLayout];
            } else b.recheck = 0;
        });
        return;
    }
    KKGlobeOverlay(self, globe, CGRectNull); KKMicOverlay(self, mic, CGRectNull);
    box.globeBG.hidden = YES; box.micBG.hidden = YES;
    CGFloat left = 12, right = W - 12;
    CGFloat cy = 22;
    BOOL haveY = NO;
    if (globe) { CGRect f = [globe convertRect:globe.bounds toView:self]; if (!globe.hidden) left = CGRectGetMaxX(f) + 4; cy = CGRectGetMidY(KKSysGlyphRect(globe, self)); haveY = YES; }
    if (mic && !mic.hidden) { CGRect f = [mic convertRect:mic.bounds toView:self]; right = CGRectGetMinX(f) - 4; if (!haveY) cy = CGRectGetMidY(KKSysGlyphRect(mic, self)); }
    CGFloat avail = MAX(0, right - left);
    NSUInteger n = box.buttons.count;
    NSUInteger slots = MIN((NSUInteger)per, MAX(n, (NSUInteger)1));
    CGFloat bw = avail / slots;
    CGFloat h = 40;
    box.frame = CGRectMake(left, cy - h / 2, avail, h);
    for (NSUInteger i = 0; i < n; i++) box.buttons[i].frame = CGRectMake(i * bw, 0, bw, h);
    // 分页：每页 per 个，左右滑动翻页
    NSUInteger pages = (n + slots - 1) / slots;
    box.contentSize = CGSizeMake(MAX(pages, (NSUInteger)1) * avail, h);
    box.scrollEnabled = pages > 1;
    [self bringSubviewToFront:box];
}
%end
%end

#pragma mark - 外观（玻璃 / 配色 / 圆角）

static BOOL KKIsFuncKey(NSString *k, UIKBTree *key, UIKBTree *kp) {
    static NSSet *funcIDs; static NSArray *cjk;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        funcIDs = [NSSet setWithArray:@[@"shift", @"delete", @"more", @"globe", @"emoji", @"dictation", @"return"]];
        cjk = @[@"Pinyin", @"Chinese", @"Zhuyin", @"Cangjie", @"Stroke", @"Wubi", @"Shuangpin"];
    });
    if (k && [funcIDs containsObject:k]) return YES;
    if ([k isEqualToString:@"space"]) {
        NSString *n = [kp respondsToSelector:@selector(name)] ? kp.name : @"";
        for (NSString *z in cjk) if ([n rangeOfString:z options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
        return NO;
    }
    if (!k) {
        NSString *name = [key respondsToSelector:@selector(name)] ? key.name : @"";
        if ([name containsString:@"Key"] || [name containsString:@"Dismiss"]) return YES;
    }
    return NO;
}

// 2.9.5：旧版纯色主题（薄荷 / 暮光 …）全部移除，改为图片主题（见「图片主题」）；存的旧主题值按默认处理
static UIColor *KKParseRGBA(NSString *s) {
    NSString *in = [[s stringByReplacingOccurrencesOfString:@"rgba(" withString:@""] stringByReplacingOccurrencesOfString:@")" withString:@""];
    NSArray *pc = [in componentsSeparatedByString:@","];
    if (pc.count != 4) return nil;
    return [UIColor colorWithRed:[pc[0] doubleValue] / 255.0 green:[pc[1] doubleValue] / 255.0 blue:[pc[2] doubleValue] / 255.0 alpha:[pc[3] doubleValue]];
}
// FNV-1a 64 位（稳定，跨进程同值）
static unsigned long long KKHash64(NSString *str) {
    const char *u = str.UTF8String; unsigned long long h = 1469598103934665603ULL;
    for (; u && *u; u++) { h ^= (unsigned char)*u; h *= 1099511628211ULL; }
    return h;
}
static NSString *KKRGBAString(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return [NSString stringWithFormat:@"rgba(%d,%d,%d,%f)", (int)lround(r * 255), (int)lround(g * 255), (int)lround(b * 255), a];
}
// 按颜色字符串缓存渐变对象：同一个颜色永远是同一个对象（键盘缓存的 key 才稳定，也不会每次重新建）。
// 2.9.4：回到 2.9.2 的 UIKBColorGradient gradientWithUIColor:（不透明预混色，实测普通按键渲染正确）。
// 2.9.3 的 gradientWithFlatColor:@"rgba(...)" 在 iOS 15 上画成纯黑，已弃用。
// 这种渐变没有颜色名：长按变体弹窗若拿到它的「拷贝」（-[UIKBGradient copyWithZone:] 只拷名字、丢掉 _color）
// 就会 -[UIKBGradient CGGradient] → UIKBGetNamedColor(NULL) → strlen 崩。防护见下面 KKInstallGradientGuards + GradGuard
static const void *kKKFaceKey = &kKKFaceKey;
static UIKBGradient *KKKeyGradient(UIColor *c) {
    if (!c) return nil;
    static NSCache *cache; static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; });
    UIColor *oc = KKOpaque(c);
    NSString *key = KKRGBAString(oc);
    UIKBGradient *g = [cache objectForKey:key];
    if (g) return g;
    Class cgClass = objc_getClass("UIKBColorGradient");
    if (!cgClass || ![cgClass respondsToSelector:@selector(gradientWithUIColor:)]) return nil;   // 没有就不改系统 traits
    @try { g = [cgClass gradientWithUIColor:oc]; } @catch (NSException *e) { g = nil; }
    if (![g isKindOfClass:cgClass]) return nil;
    objc_setAssociatedObject(g, kKKFaceKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // 2.10.81：这是按键面（玻璃感只画在按键上）
    [cache setObject:g forKey:key];
    return g;
}

#pragma mark - 无名颜色渐变防护（长按变体崩溃的双保险）
static Ivar gIvColor, gIvFlat, gIvName, gIvStart, gIvEnd, gIvColors;
// 兜底用的 CGGradient：永不释放；每次返回前多 retain 一次（调用方 release 也平衡，不 release 只是计数涨，不会过度释放）
static CGGradientRef KKFallbackCGGradient(void) {
    static CGGradientRef g; static dispatch_once_t once;
    dispatch_once(&once, ^{
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat comps[8] = {0.5, 0.5, 0.5, 0.0, 0.5, 0.5, 0.5, 0.0};
        CGFloat locs[2] = {0, 1};
        g = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
        CGColorSpaceRelease(cs);
    });
    if (g) CGGradientRetain(g);
    return g;
}
static id KKIvarObj(id o, Ivar iv) { return iv ? object_getIvar(o, iv) : nil; }
// 普通 UIKBGradient：没有任何颜色名、也没有颜色数组 → 系统会拿 NULL 去 UIKBGetNamedColor，必崩
static BOOL KKGradientNameless(id g) {
    if (!gIvFlat && !gIvName && !gIvStart) return NO;   // 拿不到 ivar 就不判断，走系统
    if (KKIvarObj(g, gIvFlat) || KKIvarObj(g, gIvName) || KKIvarObj(g, gIvStart) || KKIvarObj(g, gIvEnd)) return NO;
    id cols = KKIvarObj(g, gIvColors);
    if ([cols isKindOfClass:NSArray.class] && [cols count]) return NO;
    return YES;
}
// UIKBColorGradient 自己没实现 copyWithZone:（iOS 14 / 17 头文件都只有 initWithUIColor: / CGGradient），
// 继承来的拷贝会丢 _color；给它补一个保留 UIColor 的拷贝（+1 返回，符合 copy 语义）
static id KKColorGradientCopy(id self, SEL _cmd, NSZone *zone) __attribute__((ns_returns_retained));
static id KKColorGradientCopy(id self, SEL _cmd, NSZone *zone) {
    UIColor *c = KKIvarObj(self, gIvColor);
    UIKBColorGradient *n = [(UIKBColorGradient *)[[self class] alloc] initWithUIColor:c ?: [UIColor colorWithWhite:0.5 alpha:1]];
    @try {
        if ([self respondsToSelector:@selector(opacity)] && [n respondsToSelector:@selector(setOpacity:)]) [n setOpacity:[(UIKBGradient *)self opacity]];
        if ([self respondsToSelector:@selector(horizontal)] && [n respondsToSelector:@selector(setHorizontal:)]) [n setHorizontal:[(UIKBGradient *)self horizontal]];
    } @catch (NSException *e) {}
    return n;
}
static BOOL gColorCopyAdded;
static void KKInstallGradientGuards(void) {
    Class base = objc_getClass("UIKBGradient"), cg = objc_getClass("UIKBColorGradient");
    if (base) {
        gIvFlat = class_getInstanceVariable(base, "_flatColorName");
        gIvName = class_getInstanceVariable(base, "_gradientName");
        gIvStart = class_getInstanceVariable(base, "_startColorName");
        gIvEnd = class_getInstanceVariable(base, "_endColorName");
        gIvColors = class_getInstanceVariable(base, "_colors");
    }
    if (cg) {
        gIvColor = class_getInstanceVariable(cg, "_color");
        // 只在 UIKBColorGradient 本身没实现 copyWithZone: 时补（class_addMethod 对已实现的类返回 NO，不覆盖系统实现）
        if (gIvColor) gColorCopyAdded = class_addMethod(cg, @selector(copyWithZone:), (IMP)KKColorGradientCopy, "@@:^{_NSZone=}");
    }
}

// 按系统声明的参数类型调用 BOOL/float/整数 设置方法（避免 ABI 不匹配传错值）。调用方已持有 gTraitLock
static void KKSetTraitNumber(id o, SEL s, long long v) {
    if (!o || !s || ![o respondsToSelector:s]) return;
    static CFMutableDictionaryRef types;   // SEL -> 参数类型字符
    if (!types) types = CFDictionaryCreateMutable(NULL, 0, NULL, NULL);
    intptr_t t = (intptr_t)CFDictionaryGetValue(types, s);
    if (!t) {
        NSMethodSignature *sig = nil;
        @try { sig = [o methodSignatureForSelector:s]; } @catch (NSException *e) {}
        const char *ty = (sig && sig.numberOfArguments >= 3) ? [sig getArgumentTypeAtIndex:2] : NULL;
        t = (ty && ty[0]) ? ty[0] : '?';
        CFDictionarySetValue(types, s, (const void *)t);
    }
    switch (t) {
        case 'f': ((void (*)(id, SEL, float))objc_msgSend)(o, s, (float)v); break;
        case 'd': ((void (*)(id, SEL, double))objc_msgSend)(o, s, (double)v); break;
        case 'B': case 'c': case 'C': ((void (*)(id, SEL, BOOL))objc_msgSend)(o, s, v != 0); break;
        case 'i': case 'I': ((void (*)(id, SEL, int))objc_msgSend)(o, s, (int)v); break;
        case 'q': case 'Q': case 'l': case 'L': ((void (*)(id, SEL, long long))objc_msgSend)(o, s, v); break;
        default: break;
    }
}
static void KKSetTraitFlag(id o, SEL s, BOOL on) { KKSetTraitNumber(o, s, on ? 1 : 0); }

// 去掉按键阴影（iOS 26 风格 / 阴影关闭）：本体和变体 traits 都去
static void KKStripShadowOne(UIKBRenderTraits *t) {
    if (!t || ![t respondsToSelector:@selector(renderEffects)] || ![t respondsToSelector:@selector(removeAllRenderEffects)]) return;
    Class sh = %c(UIKBShadowEffect);
    Class ed = (gPicTheme || gStyle26) ? objc_getClass("UIKBEdgeEffect") : Nil;   // 2.10.25：iOS 26 默认主题也去   // 2.10.23：键底那条深色边是 UIKBEdgeEffect（推断，IMG_3476 键下 2px #A0A9B6），画面主题一起去
    NSArray *all = [t.renderEffects copy] ?: @[];
    BOOL has = NO;
    for (id e in all) if ((sh && [e isKindOfClass:sh]) || (ed && [e isKindOfClass:ed])) { has = YES; break; }
    if (!has) return;
    [t removeAllRenderEffects];
    for (id e in all) if (!((sh && [e isKindOfClass:sh]) || (ed && [e isKindOfClass:ed]))) [t addRenderEffect:e];
}
static void KKStripShadow(UIKBRenderTraits *t) { KKStripShadowOne(t); }

// 上色（2.9.4，同 2.9.2）：本体 traits 的底色、分层底色、分层前景（系统的按键面层）都换成同一个不透明颜色渐变。
// 文字（symbolStyle）不动，保持系统黑/白字。变体 / 高亮变体 traits 一律不碰（长按弹窗由系统原样画）
static void KKColorTraitsOne(UIKBRenderTraits *t, UIKBGradient *g) {
    if (!t || !g) return;
    t.backgroundGradient = g;
    if ([t respondsToSelector:@selector(setLayeredBackgroundGradient:)]) t.layeredBackgroundGradient = g;
    if ([t respondsToSelector:@selector(layeredForegroundGradient)] && [t respondsToSelector:@selector(setLayeredForegroundGradient:)] &&
        ((id (*)(id, SEL))objc_msgSend)(t, @selector(layeredForegroundGradient)))
        ((void (*)(id, SEL, id))objc_msgSend)(t, @selector(setLayeredForegroundGradient:), g);
    KKSetTraitFlag(t, NSSelectorFromString(@"setForceOpacity:"), YES);
    KKSetTraitFlag(t, NSSelectorFromString(@"setControlOpacities:"), NO);
    KKSetTraitFlag(t, NSSelectorFromString(@"setBlurBlending:"), NO);
}
// 这份 traits 是不是长按变体弹窗（带变体几何 = 正在画 ç ć č 那一排）：是就整份不改。
// 普通按键的 traits 即使挂着 variantTraits 也只改本体，variantTraits / highlightedVariantTraits 永远不碰
static BOOL KKIsVariantTraits(UIKBRenderTraits *t) {
    @try {
        if ([t respondsToSelector:@selector(variantGeometries)] && [[t variantGeometries] count]) return YES;
    } @catch (NSException *e) { return YES; }
    return NO;
}

// 2.9.88：按键字色。系统按颜色名取字色（UIKBGetNamedColor），iOS 15 认不出 "rgba(...)" → 字一律画成黑（2.9.7 起用户设的字色、
// 图片主题自动白字都没生效，用户截图证实）。改为：textColor 写成 "KKFG|rgba(...)|系统原颜色名"，画字时（_drawKeyString /
// _drawSingleSymbol / _drawKeyImage 钩子）临时换回系统原名让系统照常画出字形，再在透明层里用 source-in 把字形染成我们的颜色
static NSString *const kKKFGPrefix = @"KKFG|";
static NSString *KKFGName(NSString *rgba, NSString *orig) {
    if (![orig isKindOfClass:NSString.class] || !orig.length || [orig hasPrefix:kKKFGPrefix] || [orig hasPrefix:@"rgb"]) orig = @"UIKBColorBlack";
    return [NSString stringWithFormat:@"%@%@|%@", kKKFGPrefix, rgba, orig];
}
// 解析：返回颜色，*orig = 系统原名；不是我们的格式返回 nil
static UIColor *KKFGParse(NSString *n, NSString **orig) {
    if (![n isKindOfClass:NSString.class] || ![n hasPrefix:kKKFGPrefix]) return nil;
    NSArray *pc = [[n substringFromIndex:kKKFGPrefix.length] componentsSeparatedByString:@"|"];
    if (pc.count != 2) return nil;
    if (orig) *orig = pc[1];
    return KKParseRGBA(pc[0]);
}
static void KKFGSet(UIKBTextStyle *ts, NSString *rgba) {
    if (!ts || ![ts respondsToSelector:@selector(setTextColor:)]) return;
    NSString *o = [ts.textColor isKindOfClass:NSString.class] ? ts.textColor : nil;
    NSString *keep = nil;
    if (KKFGParse(o, &keep)) o = keep;
    ts.textColor = KKFGName(rgba, o);
}

// 某类按键的颜色：自定义配色 > iOS 26 风格默认色。底色一律预混成不透明，渐变对象也缓存。每代设置每类只算一次（调用方持锁）
// blue = 系统要画成蓝色的回车键（前往 / 搜索 / 发送 可用时）
static NSDictionary *KKKeyStyle(BOOL light, BOOL func, BOOL space, BOOL blue) {
    NSString *ck = [NSString stringWithFormat:@"%d%d%d%d", light, func, space, blue];
    NSDictionary *hit = gKeyStyleCache[ck];
    if (hit) return hit;
    NSMutableDictionary *st = [NSMutableDictionary dictionary];
    UIColor *base = KKBaseColor(!light);
    UIColor *bg = nil;
    if (blue) {
        // 2.9.8：蓝色回车不再换成我们的 UIKBColorGradient（无颜色名 → 渲染器颜色探测认不出 → 画进灰度位图 = 灰 #7B7B7B，
        // 2.9.5/2.9.6/2.9.7 三次真机都是灰）。保留系统自己的带颜色名的蓝色渐变（系统探测得到 → RGB 位图 → 本来就是系统蓝），
        // 只改圆角 / 去阴影
        bg = nil;
    } else {
        if (KKB(@"ColorsEnabled")) {
            NSString *LD = light ? @"L" : @"D";
            bg = KKHexColor(KKS([NSString stringWithFormat:@"%@Bg%@", func ? @"Func" : @"Char", LD]));
            UIColor *fg = KKHexColor(KKS([NSString stringWithFormat:@"%@Fg%@", func ? @"Func" : @"Char", LD]));
            if (fg) st[@"fg"] = KKRGBAString(fg);
        }
        if (!bg && gStyle26) {
            // iOS 26：功能键和字母键同色（默认）；「功能键颜色：灰色」时功能键用旧的冷灰。空格永远同字母键
            BOOL grey = gFuncGrey && func && !space;
            bg = light ? KKRGB(grey ? 0xAEB3BD : 0xFFFFFF) : KKRGB(grey ? 0x2C2C2E : 0x3E3E40);
        }
    }
    if (bg) {
        UIKBGradient *g = KKKeyGradient(KKBlend(bg, base));
        if (g) st[@"g"] = g;
    }
    if (gKeyStyleCache) gKeyStyleCache[ck] = st;
    return st;
}

// 九宫格这类小键盘：按键少（10~22 个）、正好 5 列。返回最左列 / 最右列的 x，用来把两侧整列算作功能键
static BOOL KKTenKeyColumns(UIKBTree *kp, CGFloat *minX, CGFloat *maxX) {
    NSArray *keys = [kp respondsToSelector:@selector(keys)] ? kp.keys : nil;
    if (keys.count < 10 || keys.count > 22) return NO;
    NSMutableSet *cols = [NSMutableSet set];
    CGFloat lo = CGFLOAT_MAX, hi = -CGFLOAT_MAX;
    for (UIKBTree *k in keys) {
        if (![k respondsToSelector:@selector(frame)]) continue;
        CGRect f = k.frame;
        if (CGRectIsEmpty(f)) continue;
        [cols addObject:@(lround(f.origin.x / 4))];
        lo = MIN(lo, CGRectGetMinX(f)); hi = MAX(hi, CGRectGetMaxX(f));
    }
    if (cols.count < 5 || cols.count > 6) return NO;
    *minX = lo; *maxX = hi;
    return YES;
}
static BOOL KKHasHan(NSString *s) {
    for (NSUInteger i = 0; i < s.length; i++) { unichar c = [s characterAtIndex:i]; if (c >= 0x4E00 && c <= 0x9FFF) return YES; }
    return NO;
}
// 按键分类：0 字符键 1 功能键 2 空格。先看系统的交互类型（字符 / 弹出变体 / 轻扫 都算字符），
// 九宫格两侧整列和带汉字的键（选拼音）算功能键；拿不到交互类型时退回按名字判断
static int KKKeyClass(NSString *kid, UIKBTree *key, UIKBTree *kp) {
    if ([kid isEqualToString:@"space"]) return 2;
    NSString *ds0 = [key respondsToSelector:@selector(displayString)] ? key.displayString : nil;
    if ([ds0 isEqualToString:@"空格"] || [ds0 isEqualToString:@"空 格"]) return 2;   // 九宫格的空格
    int it = [key respondsToSelector:@selector(interactionType)] ? [key interactionType] : -1;
    if (it == 15) return 2;
    if (it < 0) return KKIsFuncKey(kid, key, kp) ? 1 : 0;
    BOOL str = (it == 1 || it == 2 || it == 16);
    if (!str) return 1;
    CGFloat lo = 0, hi = 0;
    if (KKTenKeyColumns(kp, &lo, &hi)) {
        CGRect f = [key respondsToSelector:@selector(frame)] ? key.frame : CGRectZero;
        if (!CGRectIsEmpty(f) && (CGRectGetMinX(f) <= lo + 2 || CGRectGetMaxX(f) >= hi - 2)) return 1;
        NSString *ds = [key respondsToSelector:@selector(displayString)] ? key.displayString : nil;
        if (KKHasHan(ds)) return 1;
    }
    return 0;
}

static BOOL KKLookActive(void) {
    if (!KKOn()) return NO;
    if (gSafeMode) return NO;
    return gStyle26 || gPicTheme || KKB(@"ColorsEnabled") || KKTextureOn();
}

// 系统是不是要把这个回车画成蓝色（前往 / 搜索 / 发送 可用时）：看系统原本给的底色名字 / 颜色。
// 同一份 traits 可能被处理多次：第二次看到的是我们自己的蓝色 UIKBColorGradient，也认得出来
static BOOL KKNameBlue(NSString *n) {
    if (![n isKindOfClass:NSString.class] || !n.length) return NO;
    NSString *l = n.lowercaseString;
    if ([l containsString:@"blue"]) return YES;
    if ([l hasPrefix:@"rgb"]) {
        NSString *in = [[l componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"rgba() "]] componentsJoinedByString:@""];
        NSArray *pc = [in componentsSeparatedByString:@","];
        if (pc.count >= 3) {
            double r = [pc[0] doubleValue], g = [pc[1] doubleValue], b = [pc[2] doubleValue];
            if (r <= 1 && g <= 1 && b <= 1 && ([pc[0] containsString:@"."] || [pc[2] containsString:@"."])) { r *= 255; g *= 255; b *= 255; }
            return b > 180 && r < 90 && g < 190;
        }
    }
    return NO;
}
static BOOL KKGradBlue(id g) {
    if (!g) return NO;
    @try {
        if ([g respondsToSelector:@selector(flatColorName)] && KKNameBlue([g flatColorName])) return YES;
        id cols = KKIvarObj(g, gIvColors);
        if ([cols isKindOfClass:NSArray.class]) for (id c in cols) if (KKNameBlue(c)) return YES;
        if (KKNameBlue(KKIvarObj(g, gIvName)) || KKNameBlue(KKIvarObj(g, gIvStart))) return YES;
        Class cgc = objc_getClass("UIKBColorGradient");
        id uc = (cgc && [g isKindOfClass:cgc]) ? KKIvarObj(g, gIvColor) : nil;   // _color 只在 UIKBColorGradient 上
        if ([uc isKindOfClass:UIColor.class]) {
            CGFloat r = 0, gg = 0, b = 0, a = 1;
            if ([uc getRed:&r green:&gg blue:&b alpha:&a]) return b > 0.75 && r < 0.3 && gg < 0.7 && a > 0.5;
        }
    } @catch (NSException *e) {}
    return NO;
}
static BOOL KKTraitsBlue(UIKBRenderTraits *t, BOOL light) {
    if (KKGradBlue(t.backgroundGradient)) return YES;
    if ([t respondsToSelector:@selector(layeredBackgroundGradient)] && KKGradBlue(t.layeredBackgroundGradient)) return YES;
    // 浅色键盘上回车字是白色 = 系统画成了蓝键
    if (light) {
        NSString *tc = [t.symbolStyle.textColor isKindOfClass:NSString.class] ? t.symbolStyle.textColor.lowercaseString : @"";
        if ([tc containsString:@"white"] || [tc hasPrefix:@"rgba(255,255,255"] || [tc hasPrefix:@"rgb(255,255,255"]) return YES;
    }
    return NO;
}
// iOS 26 圆角：改这份 traits 的几何圆角（普通按键；放大气泡 / 凹角 / 长按弹窗不改）
static void KKRoundGeometry(UIKBRenderTraits *t, double r) {
    @try {
        UIKBRenderGeometry *geo = [t respondsToSelector:@selector(geometry)] ? [t geometry] : nil;
        if (!geo || ![geo respondsToSelector:@selector(roundRectRadius)] || ![geo respondsToSelector:@selector(setRoundRectRadius:)]) return;
        double cur = geo.roundRectRadius;
        if (cur < 0.5 || cur >= r - 0.01) return;
        if ([geo respondsToSelector:@selector(popupBias)] && geo.popupBias != 0) return;
        if ([geo respondsToSelector:@selector(concaveCorner)] && geo.concaveCorner != 0) return;
        if ([geo respondsToSelector:@selector(tallPopup)] && geo.tallPopup) return;
        if ([geo respondsToSelector:@selector(frame)]) {
            CGRect fr = geo.frame;
            if (fr.size.width < 2 * r + 2 || fr.size.height < 2 * r + 2) return;
        }
        geo.roundRectRadius = r;
    } @catch (NSException *e) {}
}

static const void *kKKAccentKey = &kKKAccentKey;
static const void *kKKGrad2Key = &kKKGrad2Key;
static const void *kKKGlassKey = &kKKGlassKey;
// 2.10.21：玻璃键——每个键一个渐变对象（按键位置缓存），挂上键在键盘里的位置；画的时候（_drawLinearGradient）把键正下方那块背景图画进键里，
// 叠主色层、白玻璃、顶部高光、细白边。不透明（预混），不用真透明（iOS 15 透明键会黑）
static UIKBGradient *KKGlassGradient(CGRect kf) {
    static NSMutableDictionary *cache; static dispatch_once_t o; dispatch_once(&o, ^{ cache = [NSMutableDictionary dictionary]; });
    NSArray *gr = KKPicKeyGrad(NO); if (!gr) return nil;
    UIColor *c = KKMix(gr[0], gr[1], 0.5);
    NSString *k = [NSString stringWithFormat:@"%.0f,%.0f,%.0f,%.0f|%@|%d", kf.origin.x, kf.origin.y, kf.size.width, kf.size.height, KKRGBAString(c), gPicDark];
    @synchronized (cache) {
        UIKBGradient *g = cache[k];
        if (g) return g;
        Class cgClass = objc_getClass("UIKBColorGradient");
        if (!cgClass || ![cgClass respondsToSelector:@selector(gradientWithUIColor:)]) return nil;
        @try { g = [cgClass gradientWithUIColor:KKOpaque(c)]; } @catch (NSException *e) { g = nil; }
        if (![g isKindOfClass:cgClass]) return nil;
        objc_setAssociatedObject(g, kKKGlassKey, [NSValue valueWithCGRect:kf], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (cache.count > 400) [cache removeAllObjects];
        cache[k] = g;
        return g;
    }
}
// 2.10.81：iOS 26 液态玻璃（默认主题，用户按预览图选定）：按键色往键盘底色混一点（假透明，iOS 15 真透明会黑）、
// 顶部柔光、上亮下弱的镜面边，无阴影。图片键只加柔光和边
static void KKDrawGlass26(CGContextRef cx, CGRect r, UIColor *c, BOOL image) {
    CGRect cb = CGRectIntersection(r, CGContextGetClipBoundingBox(cx));
    if (!CGRectIsNull(cb) && cb.size.width > 4 && cb.size.height > 4) r = cb;
    CGFloat cr = 1, cg = 1, cbl = 1, ca = 1; [c getRed:&cr green:&cg blue:&cbl alpha:&ca];
    BOOL dk = (0.299 * cr + 0.587 * cg + 0.114 * cbl) < 0.45;
    if (!image) {
        // 2.10.82：22% 在纯色页面上几乎看不出（IMG_3565），加深；2.10.86：深色往底色混会和底色糊成一片（IMG_3569 键 55 底 43），深色改为稍微提亮
        // 2.10.91：彩色键（多彩方案 / 单键色）不往底色混 38%，否则配色方案的底色（奶茶、樱花等）把彩色冲淡，看着像多彩没生效
        CGFloat mx = MAX(cr, MAX(cg, cbl)), mn = MIN(cr, MIN(cg, cbl));
        BOOL tinted = mx > 0.01 && (mx - mn) / mx > 0.12;
        UIColor *m = tinted ? KKMix(c, UIColor.whiteColor, dk ? 0.06 : 0.0) : (dk ? KKMix(c, UIColor.whiteColor, 0.08) : KKMix(c, KKBaseColor(gKBLight == 0), 0.38));
        CGContextSetFillColorWithColor(cx, m.CGColor); CGContextFillRect(cx, r);
    }
    CGFloat rad = 8.5;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    // 顶部柔光
    CGFloat g0 = dk ? 0.16 : 0.75;
    CGFloat c1[8] = {1, 1, 1, g0, 1, 1, 1, 0}, l1[2] = {0, 1};
    CGGradientRef hg = CGGradientCreateWithColorComponents(cs, c1, l1, 2);
    if (hg) {
        CGContextSaveGState(cx); CGContextClipToRect(cx, r);
        CGContextDrawLinearGradient(cx, hg, CGPointMake(CGRectGetMidX(r), CGRectGetMinY(r)), CGPointMake(CGRectGetMidX(r), CGRectGetMinY(r) + r.size.height * 0.5), 0);
        CGContextRestoreGState(cx); CGGradientRelease(hg);
    }
    // 镜面边：描边后用上亮下弱的渐变填进描边路径
    CGFloat e0 = dk ? 0.38 : 0.95, e1 = dk ? 0.08 : 0.25;
    CGFloat c2[8] = {1, 1, 1, e0, 1, 1, 1, e1}, l2[2] = {0, 1};
    CGGradientRef eg = CGGradientCreateWithColorComponents(cs, c2, l2, 2);
    CGColorSpaceRelease(cs);
    if (eg && r.size.width > 6 && r.size.height > 6) {
        CGRect in = CGRectInset(r, 0.75, 0.75);
        CGPathRef rp = CGPathCreateWithRoundedRect(in, MAX(1, rad - 0.75), MAX(1, rad - 0.75), NULL);
        CGContextSaveGState(cx);
        CGContextAddPath(cx, rp); CGContextSetLineWidth(cx, 1.5); CGContextReplacePathWithStrokedPath(cx); CGContextClip(cx);
        CGContextDrawLinearGradient(cx, eg, CGPointMake(CGRectGetMidX(r), CGRectGetMinY(r)), CGPointMake(CGRectGetMidX(r), CGRectGetMaxY(r)), 0);
        CGContextRestoreGState(cx);
        CGPathRelease(rp);
    }
    if (eg) CGGradientRelease(eg);
    // 2.10.82：外圈一条极淡的暗边，下半更明显（玻璃厚度感），白键在浅底上才看得出轮廓
    if (r.size.width > 6 && r.size.height > 6) {
        CGPathRef op = CGPathCreateWithRoundedRect(CGRectInset(r, 0.25, 0.25), rad, rad, NULL);
        CGColorSpaceRef cs2 = CGColorSpaceCreateDeviceRGB();
        CGFloat d0 = dk ? 0.0 : 0.04, d1 = dk ? 0.25 : 0.16;
        CGFloat c3[8] = {0, 0, 0, d0, 0, 0, 0, d1}, l3[2] = {0.4, 1};
        CGGradientRef dg = CGGradientCreateWithColorComponents(cs2, c3, l3, 2);
        CGColorSpaceRelease(cs2);
        if (dg) {
            CGContextSaveGState(cx);
            CGContextAddPath(cx, op); CGContextSetLineWidth(cx, 1.0); CGContextReplacePathWithStrokedPath(cx); CGContextClip(cx);
            CGContextDrawLinearGradient(cx, dg, CGPointMake(CGRectGetMidX(r), CGRectGetMinY(r)), CGPointMake(CGRectGetMidX(r), CGRectGetMaxY(r)), kCGGradientDrawsBeforeStartLocation);
            CGContextRestoreGState(cx);
            CGGradientRelease(dg);
        }
        CGPathRelease(op);
    }
}
// 2.10.25：Liquid Glass（用户按预览图 C 选定）：键下底图外扩一圈压进键里（透镜折射）+ 微糊（缩小再放大，不用 CoreImage），
// 白玻璃层、内发光一圈、上亮下弱的镜面边；无暗边、无阴影
static void KKDrawGlass(CGContextRef cx, CGRect r, CGRect kf, UIColor *fallback) {
    CGContextSetFillColorWithColor(cx, KKBaseColor(gPicDark).CGColor); CGContextFillRect(cx, r);
    CGRect U, KB; KKPicAreas(&U, &KB);
    CGRect D = KKPicDrawRect(U);
    if (gPicCG && D.size.width > 1 && D.size.height > 1) {
        const CGFloat m = 4;   // 折射：多取 4pt 一圈压进键里
        CGRect k = CGRectMake(KB.origin.x + kf.origin.x - m, KB.origin.y + kf.origin.y - m, kf.size.width + 2 * m, kf.size.height + 2 * m);
        size_t iw = CGImageGetWidth(gPicCG), ih = CGImageGetHeight(gPicCG);
        CGRect px = CGRectMake((k.origin.x - D.origin.x) / D.size.width * iw, (k.origin.y - D.origin.y) / D.size.height * ih, k.size.width / D.size.width * iw, k.size.height / D.size.height * ih);
        px = CGRectIntersection(CGRectIntegral(px), CGRectMake(0, 0, iw, ih));
        CGImageRef crop = CGRectIsEmpty(px) ? NULL : CGImageCreateWithImageInRect(gPicCG, px);
        if (crop) {
            // 微糊：缩到约 1/3 再画回去（线性插值）
            UIImage *src = [UIImage imageWithCGImage:crop];
            CGSize sm = CGSizeMake(MAX(3, round(r.size.width / 10)), MAX(3, round(r.size.height / 10)));   // 2.10.28：磨砂果冻，键下更糊
            UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat]; fm.scale = 1; fm.opaque = YES;
            UIImage *small = nil;
            @try { small = [[[UIGraphicsImageRenderer alloc] initWithSize:sm format:fm] imageWithActions:^(UIGraphicsImageRendererContext *c) {
                CGContextSetInterpolationQuality(c.CGContext, kCGInterpolationMedium);
                [src drawInRect:CGRectMake(0, 0, sm.width, sm.height)];
            }]; } @catch (NSException *e) { small = nil; }
            UIGraphicsPushContext(cx);
            CGContextSaveGState(cx);
            CGContextSetInterpolationQuality(cx, kCGInterpolationHigh);
            [(small ?: src) drawInRect:r blendMode:kCGBlendModeNormal alpha:KKPicOpacity()];
            CGContextRestoreGState(cx);
            UIGraphicsPopContext();
            CGImageRelease(crop);
        } else if (fallback) { CGContextSetFillColorWithColor(cx, fallback.CGColor); CGContextFillRect(cx, r); }
    } else if (fallback) { CGContextSetFillColorWithColor(cx, fallback.CGColor); CGContextFillRect(cx, r); }
    UIColor *ac = KKPicAccent();
    if (ac) { CGContextSetFillColorWithColor(cx, [(gPicDark ? ac : KKMix(ac, UIColor.whiteColor, 0.6)) colorWithAlphaComponent:0.25].CGColor); CGContextFillRect(cx, r); }
    CGContextSetFillColorWithColor(cx, [UIColor colorWithWhite:1 alpha:gPicDark ? 0.22 : 0.62].CGColor); CGContextFillRect(cx, r);   // 2.10.28：奶白磨砂（IMG_3486 参考）
    // 键的可见形状（2.10.24：r 可能比键大，按裁剪区外框）
    CGRect cb = CGRectIntersection(r, CGContextGetClipBoundingBox(cx));
    if (!CGRectIsNull(cb) && cb.size.width > 4 && cb.size.height > 4) r = cb;
    CGFloat rad = 8.5;
    // 2.10.28 磨砂果冻（IMG_3486）：边缘 10pt 柔和白色羽化（无硬边线）+ 上部柔光
    CGFloat g0 = gPicDark ? 0.28 : 0.40;
    for (int i = 0; i < 10; i++) {
        CGFloat in = 0.5 + i;
        if (r.size.width < 2 * in + 4 || r.size.height < 2 * in + 4) break;
        CGPathRef rp = CGPathCreateWithRoundedRect(CGRectInset(r, in, in), MAX(1, rad - in), MAX(1, rad - in), NULL);
        CGContextAddPath(cx, rp);
        CGContextSetStrokeColorWithColor(cx, [UIColor colorWithWhite:1 alpha:g0 * (1 - i / 10.0)].CGColor);
        CGContextSetLineWidth(cx, 1.0);
        CGContextStrokePath(cx);
        CGPathRelease(rp);
    }
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGFloat h0 = gPicDark ? 0.14 : 0.30;
    CGFloat comps[8] = {1, 1, 1, h0, 1, 1, 1, 0}; CGFloat locs[2] = {0, 1};
    CGGradientRef hg = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
    CGColorSpaceRelease(cs);
    if (hg) {
        CGContextSaveGState(cx);
        CGContextClipToRect(cx, r);
        CGContextDrawLinearGradient(cx, hg, CGPointMake(CGRectGetMidX(r), CGRectGetMinY(r)), CGPointMake(CGRectGetMidX(r), CGRectGetMinY(r) + r.size.height * 0.45), 0);
        CGContextRestoreGState(cx);
        CGGradientRelease(hg);
    }
}
// 2.10.58：字母键配色（英文 / 全键盘拼音的 26 个字母键分别上色）。返回 nil = 不改；*fgOut 给字色
static UIColor *KKSchemeColorAt(NSInteger sc, NSString *kid, CGFloat x, CGFloat y, BOOL light, UIColor **fgOut);
static UIColor *KKLetterColor(NSString *kid, BOOL light, UIColor **fgOut) {
    NSInteger sc = [KKP(@"LetterScheme") integerValue];   // 2.10.70：存的是数字，KKS 只认字符串 → 一直读成 0，字母配色从没生效
    if (sc <= 0 || kid.length != 1) return nil;
    unichar ch = [kid characterAtIndex:0];
    if (sc == 7 && ch >= '0' && ch <= '9') return KKSchemeColorAt(7, kid, 0, 0, light, fgOut);   // 2.10.74：数字键逐个自定义
    if (ch < 'a' || ch > 'z') return nil;
    static NSDictionary *pos;
    if (!pos) {
        NSMutableDictionary *m = [NSMutableDictionary dictionary];
        NSArray *rows = @[@"qwertyuiop", @"asdfghjkl", @"zxcvbnm"];
        CGFloat offs[] = {0, 0.5, 1.5};
        for (NSInteger r = 0; r < 3; r++) for (NSInteger i = 0; i < (NSInteger)[rows[r] length]; i++)
            m[[rows[r] substringWithRange:NSMakeRange(i, 1)]] = @[@(i + offs[r]), @(r)];
        pos = m;
    }
    NSArray *p = pos[kid]; if (!p) return nil;
    CGFloat x = [p[0] doubleValue], y = [p[1] doubleValue];
    return KKSchemeColorAt(sc, kid, x, y, light, fgOut);
}
// 2.10.71：用户要白色的功能键（shift/删除/123/空格/句点/回车）也跟字母一起上色：按它们在键盘上的大致位置取同一套颜色。逐个自定义不管功能键
static UIColor *KKFuncSchemeColor(NSString *kid, BOOL light, UIColor **fgOut) {
    NSInteger sc = [KKP(@"LetterScheme") integerValue];
    if (sc == 7) {   // 2.10.75：逐个自定义里功能键单独设的颜色
        NSString *K = KKSingleKeyName(kid); if (!K || K.length == 1) return nil;
        UIColor *c = KKHexColor(KKS([@"Let" stringByAppendingString:K])); if (!c) return nil;
        if (!light) c = KKMix(c, UIColor.blackColor, 0.48);
        CGFloat r = 0, g = 0, b = 0, a = 1; [c getRed:&r green:&g blue:&b alpha:&a];
        if (fgOut) *fgOut = (0.299 * r + 0.587 * g + 0.114 * b > 0.6) ? KKRGB(0x1C1C1E) : UIColor.whiteColor;
        return c;
    }
    if (sc <= 0 || sc >= 7 || !kid) return nil;
    static NSDictionary *pos;
    if (!pos) pos = @{@"shift": @[@0, @2], @"delete": @[@9, @2], @"more": @[@0, @2], @"globe": @[@1, @2], @"emoji": @[@1, @2],
                      @"dictation": @[@2, @2], @"space": @[@4.5, @2], @".": @[@7, @2], @",": @[@7, @2], @"return": @[@9, @2]};
    NSArray *p = pos[kid]; if (!p) return nil;
    if (sc == 5) return nil;   // 元音高亮：功能键不涂
    return KKSchemeColorAt(sc, kid, [p[0] doubleValue], [p[1] doubleValue], light, fgOut);
}
// 2.10.73：九宫格等非 26 键（IMG_3551 只有删除/空格/发送上了色）：按键在键盘里的位置取色，所有键一起上色
static UIColor *KKPosSchemeColor(NSString *kid, UIKBTree *key, UIKBTree *kp, BOOL light, UIColor **fgOut) {
    NSInteger sc = [KKP(@"LetterScheme") integerValue];
    if (sc == 7) return KKFuncSchemeColor(kid, light, fgOut);   // 2.10.75
    if (sc <= 0 || sc >= 7 || sc == 5) return nil;
    CGRect kf = [key respondsToSelector:@selector(frame)] ? key.frame : CGRectZero;
    CGRect pf = [kp respondsToSelector:@selector(frame)] ? kp.frame : CGRectZero;
    if (CGRectIsEmpty(kf) || CGRectIsEmpty(pf)) return KKFuncSchemeColor(kid, light, fgOut);
    CGFloat fx = MIN(1, MAX(0, (CGRectGetMidX(kf) - CGRectGetMinX(pf)) / pf.size.width));
    CGFloat fy = MIN(1, MAX(0, (CGRectGetMidY(kf) - CGRectGetMinY(pf)) / pf.size.height));
    CGFloat y = (sc == 3) ? MIN(2, floor(fy * 3)) : fy * 2;
    return KKSchemeColorAt(sc, kid ?: @"", fx * 9.5, y, light, fgOut);
}
static UIColor *KKSchemeColorAt(NSInteger sc, NSString *kid, CGFloat x, CGFloat y, BOOL light, UIColor **fgOut) {
    unichar ch = kid.length == 1 ? [kid characterAtIndex:0] : 'a';
    UIColor *c = nil, *fg = nil;
    switch (sc) {
        case 1: c = [UIColor colorWithHue:(x / 9.0) * 0.80 saturation:0.50 brightness:0.98 alpha:1]; break;   // 彩虹：按列 红→紫
        case 2: { NSArray *pal = @[@"FFC8DD", @"CDB4DB", @"B9E4C9", @"FFE5A5", @"A2D2FF"]; c = KKHexColor(pal[((NSInteger)floor(x) + (NSInteger)y) % 5]); break; }   // 马卡龙
        case 3: c = KKHexColor(@[@"9CCBFF", @"A8E6BF", @"FFCB99"][(NSInteger)y]); break;   // 三排三色
        case 4: { CGFloat t = MIN(1, MAX(0, (x / 9.5 + y / 2.0) / 2.0)); c = KKMix(KKHexColor(@"6A9BF4"), KKHexColor(@"D27BE0"), t); break; }   // 渐变：左上蓝 → 右下紫
        case 5: if ([@"aeiou" rangeOfString:kid].location != NSNotFound) c = KKHexColor(@"FFB067"); break;   // 元音高亮
        case 6: c = KKHexColor([@"etaon" rangeOfString:kid].location != NSNotFound ? @"E6D5AE" : @"F4EBD6"); fg = KKHexColor(@"4A3426"); break;   // 复古打字机
        case 7: c = KKHexColor(KKS([NSString stringWithFormat:@"Let%c", (char)((ch >= 'a' && ch <= 'z') ? ch - 32 : ch)])); break;   // 逐个自定义（2.10.74 含数字）
    }
    if (!c) return nil;
    if (!light) { c = KKMix(c, UIColor.blackColor, 0.48); if (sc == 6) fg = KKHexColor(@"F1E6D2"); }
    if (!fg) {
        CGFloat r = 0, g = 0, b = 0, a = 1; [c getRed:&r green:&g blue:&b alpha:&a];
        fg = (0.299 * r + 0.587 * g + 0.114 * b > 0.6) ? KKRGB(0x1C1C1E) : UIColor.whiteColor;
    }
    if (fgOut) *fgOut = fg;
    return c;
}
// 2.10.74：单键配图（逐个自定义时，字母 / 数字键用用户选的图片当底）。图片在 jbroot /Library/KeyKit/keyimg-<键>.jpg，设置页写、App 读
static const void *kKKImgKey = &kKKImgKey;
static UIImage *KKSingleKeyImage(NSString *kid, UIColor **avgOut, NSString **tagOut) {
    if ([KKP(@"LetterScheme") integerValue] != 7) return nil;
    NSString *K = KKSingleKeyName(kid); if (!K) return nil;
    id st = KKP([@"LetImg" stringByAppendingString:K]);
    if (![st respondsToSelector:@selector(longLongValue)] || [st longLongValue] <= 0) return nil;
    NSString *ck = [NSString stringWithFormat:@"%@|%lld", K, [st longLongValue]];
    static NSMutableDictionary *cache; static dispatch_once_t o; dispatch_once(&o, ^{ cache = [NSMutableDictionary dictionary]; });
    NSArray *e;
    @synchronized (cache) { e = cache[ck]; }
    if (!e) {
        UIImage *img = [UIImage imageWithContentsOfFile:jbroot([NSString stringWithFormat:@"/Library/KeyKit/keyimg-%@.jpg", K])];
        if (!img.CGImage) return nil;
        // 平均色（缩到 1×1）：定字色黑/白
        unsigned char px[4] = {0};
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef bc = CGBitmapContextCreate(px, 1, 1, 8, 4, cs, kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(cs);
        if (bc) { CGContextSetInterpolationQuality(bc, kCGInterpolationMedium); CGContextDrawImage(bc, CGRectMake(0, 0, 1, 1), img.CGImage); CGContextRelease(bc); }
        UIColor *avg = [UIColor colorWithRed:px[0] / 255.0 green:px[1] / 255.0 blue:px[2] / 255.0 alpha:1];
        e = @[img, avg];
        @synchronized (cache) { if (cache.count > 80) [cache removeAllObjects]; cache[ck] = e; }
    }
    if (avgOut) *avgOut = e[1];
    if (tagOut) *tagOut = [@"I" stringByAppendingString:ck];
    return e[0];
}
static UIKBGradient *KKImageGradient(UIImage *img, UIColor *avg, NSString *tag) {
    static NSMutableDictionary *cache; static dispatch_once_t o; dispatch_once(&o, ^{ cache = [NSMutableDictionary dictionary]; });
    @synchronized (cache) {
        UIKBGradient *g = cache[tag];
        if (g) return g;
        Class cgClass = objc_getClass("UIKBColorGradient");
        if (!cgClass || ![cgClass respondsToSelector:@selector(gradientWithUIColor:)]) return nil;
        @try { g = [cgClass gradientWithUIColor:KKOpaque(avg)]; } @catch (NSException *ex) { g = nil; }
        if (![g isKindOfClass:cgClass]) return nil;
        objc_setAssociatedObject(g, kKKImgKey, img, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(g, kKKFaceKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (cache.count > 80) [cache removeAllObjects];
        cache[tag] = g;
        return g;
    }
}
// 2.10.95：内置图片多彩方案。8 = 动漫小镇（整图按键在键盘里的位置切）；9 动漫人物 / 10 猫咪 / 11 水果（每键一张贴纸：
// 淡色底 + 小图放右下，不挡字）。全键盘、九宫格都按键的位置取，功能键也有。素材在 jbroot /Library/KeyKit/schemes
static NSString *KKSchemeSet(NSInteger sc) {
    switch (sc) { case 9: return @"animechar"; case 10: return @"cat"; case 11: return @"fruit"; case 13: return @"winter"; default: return nil; }
}
static UIImage *KKSchemeFull(NSInteger sc) {   // 2.10.96：12 = 雪花
    NSString *f = sc == 8 ? @"anime" : sc == 12 ? @"snowflake" : nil;
    if (!f) return nil;
    static NSMutableDictionary *cache; static dispatch_once_t o; dispatch_once(&o, ^{ cache = [NSMutableDictionary dictionary]; });
    @synchronized (cache) {
        UIImage *img = cache[f];
        if (!img) { img = [UIImage imageWithContentsOfFile:jbroot([NSString stringWithFormat:@"/Library/KeyKit/schemes/%@.jpg", f])]; if (img) cache[f] = img; }
        return img;
    }
}
static NSArray *KKSchemeTiles(NSString *set) {   // @[ @[UIImage 图标, UIColor 底色], ... ]
    static NSMutableDictionary *cache; static dispatch_once_t o; dispatch_once(&o, ^{ cache = [NSMutableDictionary dictionary]; });
    @synchronized (cache) {
        NSArray *a = cache[set];
        if (a) return a.count ? a : nil;
        NSString *dir = jbroot([@"/Library/KeyKit/schemes/" stringByAppendingString:set]);
        NSArray *cols = [[NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:@"colors.txt"] encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
        NSMutableArray *m = [NSMutableArray array];
        for (NSInteger i = 0; i < 30; i++) {
            UIImage *ic = [UIImage imageWithContentsOfFile:[dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%ld.png", (long)i]]];
            UIColor *bg = (i < (NSInteger)cols.count) ? KKHexColor(cols[i]) : nil;
            if (!ic || !bg) break;
            [m addObject:@[ic, bg]];
        }
        cache[set] = m.count == 30 ? m : @[];
        return m.count == 30 ? m : nil;
    }
}
static UIImage *KKSchemeKeyImage(NSInteger sc, NSString *kid, UIKBTree *key, UIKBTree *kp, BOOL light, UIColor **avgOut, NSString **tagOut) {
    if (sc < 8 || sc > 13 || gPicTheme) return nil;
    CGRect kf = [key respondsToSelector:@selector(frame)] ? key.frame : CGRectZero;
    CGRect pf = [kp respondsToSelector:@selector(frame)] ? kp.frame : CGRectZero;
    if (kf.size.width < 4 || kf.size.height < 4 || pf.size.width < 20 || pf.size.height < 20) return nil;
    NSString *tag = [NSString stringWithFormat:@"S%ld|%d|%.0f,%.0f,%.0f,%.0f|%.0f,%.0f", (long)sc, light, kf.origin.x - pf.origin.x, kf.origin.y - pf.origin.y, kf.size.width, kf.size.height, pf.size.width, pf.size.height];
    static NSCache *cache; static dispatch_once_t o; dispatch_once(&o, ^{ cache = [NSCache new]; });
    NSArray *hit = [cache objectForKey:tag];
    if (hit) { if (avgOut) *avgOut = hit[1]; if (tagOut) *tagOut = tag; return hit[0]; }
    CGFloat sc3 = 3;
    CGSize ks = kf.size;
    UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat]; fm.scale = sc3; fm.opaque = YES;
    UIImage *out = nil; UIColor *avg = nil;
    UIImage *full = KKSchemeFull(sc);
    if (full) {
        // 整图铺满键盘（等比填满 pf），取这个键那一块
        CGSize is = full.size; CGFloat s0 = MAX(pf.size.width / MAX(is.width, 1), pf.size.height / MAX(is.height, 1));
        CGRect D = CGRectMake((pf.size.width - is.width * s0) / 2, (pf.size.height - is.height * s0) / 2, is.width * s0, is.height * s0);
        CGRect k = CGRectMake(kf.origin.x - pf.origin.x, kf.origin.y - pf.origin.y, ks.width, ks.height);
        @try { out = [[[UIGraphicsImageRenderer alloc] initWithSize:ks format:fm] imageWithActions:^(UIGraphicsImageRendererContext *c) {
            CGContextSetInterpolationQuality(c.CGContext, kCGInterpolationHigh);
            [full drawInRect:CGRectOffset(D, -k.origin.x, -k.origin.y)];
            if (!light) { CGContextSetFillColorWithColor(c.CGContext, [UIColor colorWithWhite:0 alpha:0.35].CGColor); CGContextFillRect(c.CGContext, CGRectMake(0, 0, ks.width, ks.height)); }
        }]; } @catch (NSException *e) { out = nil; }
        if (out.CGImage) {   // 平均色：缩到 1×1
            unsigned char px[4] = {0};
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            CGContextRef bc = CGBitmapContextCreate(px, 1, 1, 8, 4, cs, kCGImageAlphaPremultipliedLast);
            CGColorSpaceRelease(cs);
            if (bc) { CGContextSetInterpolationQuality(bc, kCGInterpolationMedium); CGContextDrawImage(bc, CGRectMake(0, 0, 1, 1), out.CGImage); CGContextRelease(bc); }
            avg = [UIColor colorWithRed:px[0] / 255.0 green:px[1] / 255.0 blue:px[2] / 255.0 alpha:1];
        }
    } else {
        NSArray *T = KKSchemeTiles(KKSchemeSet(sc));
        if (!T) return nil;
        NSMutableArray *pick = [NSMutableArray array];
        NSString *k1 = kid.length == 1 ? kid.lowercaseString : nil;
        NSRange lr = k1 ? [@"qwertyuiopasdfghjklzxcvbnm" rangeOfString:k1] : NSMakeRange(NSNotFound, 0);
        if (lr.location != NSNotFound) [pick addObject:T[lr.location]];
        else if ([kid isEqualToString:@"shift"]) [pick addObject:T[26]];
        else if ([kid isEqualToString:@"delete"]) [pick addObject:T[27]];
        else if ([kid isEqualToString:@"more"]) [pick addObject:T[28]];
        else if ([kid isEqualToString:@"return"]) [pick addObject:T[29]];
        else if (ks.width > ks.height * 2.6) { [pick addObject:T[2]]; [pick addObject:T[13]]; [pick addObject:T[24]]; }   // 空格这种长键：三张
        else {   // 九宫格 / 数字 / 其它：按位置轮流取
            CGFloat fx = (CGRectGetMidX(kf) - pf.origin.x) / pf.size.width, fy = (CGRectGetMidY(kf) - pf.origin.y) / pf.size.height;
            NSInteger pos = (NSInteger)floor(MIN(0.999, MAX(0, fy)) * 5) * 6 + (NSInteger)floor(MIN(0.999, MAX(0, fx)) * 6);
            [pick addObject:T[(pos * 7 + 3) % 30]];
        }
        UIColor *bg = pick.firstObject[1];
        if (!light) bg = KKMix(bg, UIColor.blackColor, 0.55);
        avg = bg;
        CGFloat side = MIN(ks.width, ks.height / 0.74) * (sc == 9 ? 0.6 : 0.42);
        if (pick.count > 1) side = MIN(ks.width, ks.height / 0.74) * 0.5;
        @try { out = [[[UIGraphicsImageRenderer alloc] initWithSize:ks format:fm] imageWithActions:^(UIGraphicsImageRendererContext *c) {
            CGContextSetFillColorWithColor(c.CGContext, bg.CGColor); CGContextFillRect(c.CGContext, CGRectMake(0, 0, ks.width, ks.height));
            CGFloat x = ks.width * 0.95;
            for (NSArray *e in pick) {
                UIImage *ic = e[0]; CGSize is = ic.size; CGFloat s1 = side / MAX(1, MAX(is.width, is.height));
                CGSize d = CGSizeMake(is.width * s1, is.height * s1);
                x -= d.width;
                [ic drawInRect:CGRectMake(x, ks.height * 0.94 - d.height, d.width, d.height)];
                x -= side * 0.25;
            }
        }]; } @catch (NSException *e) { out = nil; }
    }
    if (!out || !avg) return nil;
    [cache setObject:@[out, avg] forKey:tag];
    if (avgOut) *avgOut = avg; if (tagOut) *tagOut = tag;
    return out;
}
// 2.10.89：长按变体气泡跟按键颜色（多彩按键 / 单键色 / 单键图片平均色）。只改气泡本体的底色，
// variantTraits / highlightedVariantTraits（每个候选格、选中蓝）照旧不碰（2.9.3 碰过闪退）。
// 2.9.3 的闪退是无名渐变被拷贝后丢颜色；现在 UIKBColorGradient 有保留颜色的 copyWithZone:（KKColorGradientCopy）
static UIKBGradient *KKPopupGradient(UIColor *c) {
    static NSCache *cache; static dispatch_once_t once; dispatch_once(&once, ^{ cache = [NSCache new]; });
    UIColor *oc = KKOpaque(c); NSString *k = KKRGBAString(oc);
    UIKBGradient *g = [cache objectForKey:k];
    if (g) return g;
    Class cgClass = objc_getClass("UIKBColorGradient");
    if (!gColorCopyAdded || !cgClass || ![cgClass respondsToSelector:@selector(gradientWithUIColor:)]) return nil;   // 没补上拷贝就不改，免得重演 2.9.3
    @try { g = [cgClass gradientWithUIColor:oc]; } @catch (NSException *e) { g = nil; }
    if (![g isKindOfClass:cgClass]) return nil;
    [cache setObject:g forKey:k];   // 不打 kKKFaceKey：气泡形状不是圆角矩形，不画玻璃边
    return g;
}
// 2.10.98：图片方案下长按气泡也铺图：整图方案铺整张图，贴纸方案淡色底 + 这个键的小图（右侧居中）；
// 叠一层白（浅色）/ 黑（深色）让系统候选字看得清。不打 kKKFaceKey（气泡不是圆角矩形，不画玻璃边）
static UIKBGradient *KKPopupImageGradient(NSInteger sc, NSString *kid, UIKBTree *key, UIKBTree *kp, BOOL light) {
    if (sc < 8 || sc > 13) return nil;
    NSString *tag = [NSString stringWithFormat:@"P%ld|%d|%@", (long)sc, light, kid ?: @""];
    static NSMutableDictionary *cache; static dispatch_once_t o; dispatch_once(&o, ^{ cache = [NSMutableDictionary dictionary]; });
    @synchronized (cache) { UIKBGradient *hit = cache[tag]; if (hit) return hit; }
    if (!gColorCopyAdded) return nil;
    UIColor *avg = nil; NSString *st = nil;
    if (!KKSchemeKeyImage(sc, kid, key, kp, light, &avg, &st) || !avg) return nil;
    CGSize ps = CGSizeMake(240, 150);
    UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat]; fm.scale = 3; fm.opaque = YES;
    UIImage *full = KKSchemeFull(sc);
    NSArray *T = full ? nil : KKSchemeTiles(KKSchemeSet(sc));
    UIImage *img = nil;
    @try { img = [[[UIGraphicsImageRenderer alloc] initWithSize:ps format:fm] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGContextRef cx = c.CGContext;
        if (full) {
            CGSize is = full.size; CGFloat s0 = MAX(ps.width / MAX(is.width, 1), ps.height / MAX(is.height, 1));
            [full drawInRect:CGRectMake((ps.width - is.width * s0) / 2, (ps.height - is.height * s0) / 2, is.width * s0, is.height * s0)];
        } else {
            UIColor *bg = avg;
            CGContextSetFillColorWithColor(cx, bg.CGColor); CGContextFillRect(cx, CGRectMake(0, 0, ps.width, ps.height));
            NSString *k1 = kid.length == 1 ? kid.lowercaseString : nil;
            NSRange lr = k1 ? [@"qwertyuiopasdfghjklzxcvbnm" rangeOfString:k1] : NSMakeRange(NSNotFound, 0);
            NSInteger idx = lr.location != NSNotFound ? (NSInteger)lr.location : (NSInteger)(KKHash64(kid ?: @"") % 30);
            UIImage *ic = T.count == 30 ? T[idx][0] : nil;
            if (ic) {
                CGFloat side = ps.height * 0.55, s1 = side / MAX(1, MAX(ic.size.width, ic.size.height));
                CGSize d = CGSizeMake(ic.size.width * s1, ic.size.height * s1);
                [ic drawInRect:CGRectMake(ps.width * 0.94 - d.width, (ps.height - d.height) / 2, d.width, d.height) blendMode:kCGBlendModeNormal alpha:light ? 0.9 : 0.75];
            }
        }
        CGContextSetFillColorWithColor(cx, [UIColor colorWithWhite:light ? 1 : 0 alpha:full ? 0.5 : 0.25].CGColor);
        CGContextFillRect(cx, CGRectMake(0, 0, ps.width, ps.height));
    }]; } @catch (NSException *e) { img = nil; }
    if (!img) return nil;
    Class cgClass = objc_getClass("UIKBColorGradient");
    UIKBGradient *g = nil;
    UIColor *base = light ? KKMix(avg, UIColor.whiteColor, 0.5) : KKMix(avg, UIColor.blackColor, 0.5);
    @try { g = [cgClass gradientWithUIColor:KKOpaque(base)]; } @catch (NSException *e) { g = nil; }
    if (![g isKindOfClass:cgClass]) return nil;
    objc_setAssociatedObject(g, kKKImgKey, img, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    @synchronized (cache) { if (cache.count > 60) [cache removeAllObjects]; cache[tag] = g; }
    return g;
}
static void KKColorVariantPopup(UIKBRenderFactory *f, UIKBRenderTraits *t, UIKBTree *key, UIKBTree *kp) {
    if (gPicTheme || KKExtKB() || !gTraitLock) return;   // 2.10.90：开关去掉，一直生效
    @synchronized (gTraitLock) {
    @try {
        BOOL light = [f respondsToSelector:@selector(renderConfig)] ? f.renderConfig.lightKeyboard : YES;
        NSString *kid = KKKeyID(key);
        if (![kid isKindOfClass:NSString.class] || !kid.length) kid = [key respondsToSelector:@selector(name)] ? key.name : nil;   // 2.10.99：九宫格标点键等没有键名的也铺图
        if (![kid isKindOfClass:NSString.class] || !kid.length) return;
        UIKBGradient *pig = KKPopupImageGradient([KKP(@"LetterScheme") integerValue], kid, key, kp, light);   // 2.10.98
        if (pig) {
            t.backgroundGradient = pig;
            if ([t respondsToSelector:@selector(setLayeredBackgroundGradient:)]) t.layeredBackgroundGradient = pig;
            if ([t respondsToSelector:@selector(setHashString:)]) {
                NSString *hs = t.hashString ?: @""; NSRange rr = [hs rangeOfString:@"|kk"];
                if (rr.location != NSNotFound) hs = [hs substringToIndex:rr.location];
                t.hashString = [NSString stringWithFormat:@"%@|kk%016llx", hs, KKHash64([NSString stringWithFormat:@"popimg%@%d%@", kid, light, gLookSig])];
            }
            return;
        }
        UIColor *fgc = nil, *c = nil;
        UIColor *avg = nil; NSString *itag = nil;
        if (KKSingleKeyImage(kid, &avg, &itag) && avg) c = avg;
        if (!c) c = KKLetterColor(kid.lowercaseString, light, &fgc);
        if (!c) { NSString *st = nil; if (KKSchemeKeyImage([KKP(@"LetterScheme") integerValue], kid, key, kp, light, &avg, &st) && avg) c = avg; }   // 2.10.97：图片方案取这个键图的主色
        if (!c) return;
        CGFloat r = 0, g = 0, b = 0, a = 1; [KKOpaque(c) getRed:&r green:&g blue:&b alpha:&a];
        CGFloat lum = 0.299 * r + 0.587 * g + 0.114 * b;
        // 候选格里的字是系统色（浅色键盘黑字、深色键盘白字），不改字色 → 底色往能看清的方向调
        if (light && lum < 0.62) c = KKMix(c, UIColor.whiteColor, 0.55);
        if (!light && lum > 0.42) c = KKMix(c, UIColor.blackColor, 0.5);
        UIKBGradient *pg = KKPopupGradient(c);
        if (!pg) return;
        t.backgroundGradient = pg;
        if ([t respondsToSelector:@selector(setLayeredBackgroundGradient:)]) t.layeredBackgroundGradient = pg;
        if ([t respondsToSelector:@selector(setHashString:)]) {
            NSString *hs = t.hashString ?: @"";
            NSRange rr = [hs rangeOfString:@"|kk"];
            if (rr.location != NSNotFound) hs = [hs substringToIndex:rr.location];
            t.hashString = [NSString stringWithFormat:@"%@|kk%016llx", hs, KKHash64([NSString stringWithFormat:@"pop%@%@", KKRGBAString(c), gLookSig])];
        }
    } @catch (NSException *e) {}
    }
}
static void KKApplyKeyTraits(UIKBRenderFactory *f, UIKBRenderTraits *t, UIKBTree *key, UIKBTree *kp) {
    if (!t || !key || !KKLookActive() || gSafeMode) return;
    if (![t isKindOfClass:%c(UIKBRenderTraits)]) return;
    if (KKIsVariantTraits(t)) { KKColorVariantPopup(f, t, key, kp); return; }   // 长按变体弹窗：2.10.89 起只改气泡底色
    if (!gTraitLock) return;
    @synchronized (gTraitLock) {
    @try {
        BOOL colors = KKB(@"ColorsEnabled"), texture = KKTextureOn();
        BOOL light = [f respondsToSelector:@selector(renderConfig)] ? f.renderConfig.lightKeyboard : YES;
        gKBLight = light ? 1 : 0;
        NSString *LD = light ? @"L" : @"D";
        NSString *kid = KKKeyID(key);
        int cls = KKKeyClass(kid, key, kp);
        BOOL space = cls == 2;
        // 自定义配色里，中文键盘的空格按功能键配色；iOS 26 默认色里空格永远同字母键
        BOOL func = cls == 1 || (space && KKIsFuncKey(@"space", key, kp));
        // 2.10.54：用户要英文键盘的空格和最下排的「.」也跟 123 一样按功能键配色
        if (space) func = YES;
        else if (!func && ([kid isEqualToString:@"."] || [kid isEqualToString:@","])) {
            CGRect kf = [key respondsToSelector:@selector(frame)] ? key.frame : CGRectZero;
            CGRect pf = [kp respondsToSelector:@selector(frame)] ? kp.frame : CGRectZero;
            if (!CGRectIsEmpty(kf) && !CGRectIsEmpty(pf) && CGRectGetMaxY(kf) > CGRectGetMaxY(pf) - kf.size.height * 0.8) func = YES;   // 最下排（和空格同排）
        }
        BOOL ret = [kid isEqualToString:@"return"];
        BOOL blue = ret && !gPicTheme && gStyle26 && KKTraitsBlue(t, light);   // 2.10.18：画面主题回车也走字母键同款（用户要）   // 2.10.16：画面主题所有回车（换行/前往）都用主色
        UIKBGradient *g = nil; NSString *fg = nil; BOOL pic = NO; NSString *tag = @"";
        // 2.10.80：图片主题下，逐个自定义里单独设了颜色/图片的键也生效
        UIKBGradient *sg = nil; UIColor *sgf = nil; NSString *sgt = nil;
        if (gPicTheme && !blue && [KKP(@"LetterScheme") integerValue] == 7) {
            UIColor *iavg = nil; NSString *itag = nil;
            UIImage *simg = KKSingleKeyImage(space ? @"space" : kid, &iavg, &itag);
            if (simg && (sg = KKImageGradient(simg, iavg, itag))) {
                CGFloat r0 = 0, g0 = 0, b0 = 0, a0 = 1; [iavg getRed:&r0 green:&g0 blue:&b0 alpha:&a0];
                sgf = (0.299 * r0 + 0.587 * g0 + 0.114 * b0 > 0.6) ? KKRGB(0x1C1C1E) : UIColor.whiteColor; sgt = itag;
            } else {
                UIColor *sc = (!func && !space) ? KKLetterColor(kid, light, &sgf) : KKFuncSchemeColor(space ? @"space" : kid, light, &sgf);
                if (sc && (sg = KKKeyGradient(sc))) sgt = [@"L" stringByAppendingString:KKRGBAString(sc)];
            }
        }
        if (sg) { g = sg; fg = KKRGBAString(sgf); tag = sgt; pic = YES; }
        else if (gPicTheme && !blue) {   /* 2.10.8 诊断：恢复彩色键以复现灰度 */   // 2.10.7：用户要画面主题按键像默认（白 / 深色 #3E3E40）：彩色键会被画进灰度位图变灰（IMG_3463）
            // 图片主题：按键 = 正下方图片平均色 + 白玻璃，预混成不透明（每个键颜色不同，缓存 key 带颜色）
            CGRect kf = [key respondsToSelector:@selector(frame)] ? key.frame : CGRectZero;
            UIColor *c = KKPicKeyColor(kf, cls == 1 && gFuncGrey);
            NSArray *gr = KKPicKeyGrad(cls == 1);   // 2.10.3 奶油配色（单色；两色渐变钩子 2.10.4 起关闭，待确认不崩后再开）
            UIKBGradient *gg = (gr && kf.size.width > 1) ? KKGlassGradient(kf) : nil;   // 2.10.21：玻璃键（用户选 preview6）
            if (gg) {
                g = gg; pic = YES;
                tag = [NSString stringWithFormat:@"gl%.0f,%.0f,%.0f,%.0f", kf.origin.x, kf.origin.y, kf.size.width, kf.size.height];
            } else if (gr) {
                c = KKMix(gr[0], gr[1], 0.5);
                g = KKKeyGradient(c);
                // 2.10.13：两色只给我们自己的 _drawLinearGradient 填充用（不再从 CGGradient 钩子返回；hashString 定长，不受影响）
                if (g) objc_setAssociatedObject(g, kKKGrad2Key, gr, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                tag = [NSString stringWithFormat:@"g%@%@", KKRGBAString(gr[0]), KKRGBAString(gr[1])]; pic = g != nil;
            } else if (c) { g = KKKeyGradient(c); tag = KKRGBAString(c); pic = YES; }
            // 字色（2.9.7）：开了键盘配色且给当前浅/深外观设了字符键 / 功能键文字颜色 → 用用户字色；
            // 否则自动：暗图白字、亮图深字（回车在亮图上保持系统字色，禁用时的灰字不受影响）
            if (pic) {
                UIColor *uf = colors ? KKHexColor(KKS([NSString stringWithFormat:@"%@Fg%@", func ? @"Func" : @"Char", LD])) : nil;
                if (uf) fg = KKRGBAString(uf);
                else if (gr) fg = KKRGBAString(KKPicCharFg());
                else if (!ret || gPicDark) fg = gPicDark ? @"rgba(255,255,255,1.000000)" : @"rgba(20,20,22,1.000000)";
                if (fg) tag = [tag stringByAppendingFormat:@"f%@", fg];   // 字色进缓存 key，改字色就重画
            }
        } else {
            NSDictionary *st = KKKeyStyle(light, func, space, blue);
            g = st[@"g"]; fg = st[@"fg"];
            if (!blue) {   // 2.10.58 字母键配色；2.10.71 功能键；2.10.73 九宫格等按位置
                UIColor *lf = nil, *lc = nil;
                UIColor *iavg = nil; NSString *itag = nil;
                UIImage *kimg = KKSingleKeyImage(space ? @"space" : kid, &iavg, &itag);   // 2.10.75 功能键也可配图
                if (!kimg) kimg = KKSchemeKeyImage([KKP(@"LetterScheme") integerValue], space ? @"space" : kid, key, kp, light, &iavg, &itag);   // 2.10.95 内置图片方案
                UIKBGradient *ig = kimg ? KKImageGradient(kimg, iavg, itag) : nil;
                if (ig) {   // 2.10.74：单键配图
                    CGFloat r0 = 0, g0 = 0, b0 = 0, a0 = 1; [iavg getRed:&r0 green:&g0 blue:&b0 alpha:&a0];
                    g = ig; fg = (0.299 * r0 + 0.587 * g0 + 0.114 * b0 > 0.6) ? @"rgba(28,28,30,1.000000)" : @"rgba(255,255,255,1.000000)";
                    tag = itag;
                }
                if (!ig && !func && !space) lc = KKLetterColor(kid, light, &lf);
                if (!lc) lc = KKPosSchemeColor(space ? @"space" : kid, key, kp, light, &lf);
                if (lc) {
                    UIKBGradient *lg = KKKeyGradient(lc);
                    if (lg) { g = lg; fg = KKRGBAString(lf); tag = [NSString stringWithFormat:@"L%@", KKRGBAString(lc)]; }
                }
            }
        }
        if (g) { KKColorTraitsOne(t, g); gDiagColored++; }
        // 2.10.14：蓝色回车（前往 / 搜索 / 发送 / 确定）：换成我们的颜色渐变（主色 / 方案强调色），由 _drawLinearGradient 钩子自己填色。
        // 以前换了变灰（2.9.5–2.9.7）、只打标记不生效（2.9.98）——同一个原因：系统画 UIKBColorGradient 只画亮度（2.10.12 诊断）
        if (blue) {
            UIColor *ac = gPicTheme ? KKPicAccent() : (colors ? KKHexColor(KKS(light ? @"AccentL" : @"AccentD")) : nil);
            // 2.10.52：没选配色方案（手动调色）时，蓝色回车跟「功能键底色」走，字色用功能键文字色，没设就按底色深浅自动黑/白
            BOOL useFunc = NO;
            UIColor *schemeFg = nil;
            if (!gPicTheme) {   // 2.10.72：用户要蓝回车也跟字母键配色方案走
                UIColor *sc = KKPosSchemeColor(@"return", key, kp, light, &schemeFg);
                if (sc) ac = sc; else schemeFg = nil;
            }
            if (!ac && !gPicTheme && colors) {
                ac = KKHexColor(KKS(light ? @"FuncBgL" : @"FuncBgD"));
                if (!ac) ac = light ? KKRGB(0xFFFFFF) : KKRGB(0x3E3E40);   // 2.10.53：功能键底色「跟随系统」时用系统功能键色（iOS 26 浅白 / 深 #3E3E40），不留蓝
                useFunc = YES;
            }
            UIKBGradient *ag = ac ? KKKeyGradient(ac) : nil;
            if (!gPicTheme) {   // 2.10.75：逐个自定义里回车配了图
                UIColor *iavg = nil; NSString *itag = nil;
                UIImage *kimg = KKSingleKeyImage(@"return", &iavg, &itag);
                if (!kimg) kimg = KKSchemeKeyImage([KKP(@"LetterScheme") integerValue], @"return", key, kp, light, &iavg, &itag);   // 2.10.95
                UIKBGradient *ig = kimg ? KKImageGradient(kimg, iavg, itag) : nil;
                if (ig) {
                    ag = ig; ac = iavg;
                    CGFloat r0 = 0, g0 = 0, b0 = 0, a0 = 1; [iavg getRed:&r0 green:&g0 blue:&b0 alpha:&a0];
                    schemeFg = (0.299 * r0 + 0.587 * g0 + 0.114 * b0 > 0.6) ? KKRGB(0x1C1C1E) : UIColor.whiteColor;
                }
            }
            if (ag) {
                if (gPicTheme) objc_setAssociatedObject(ag, kKKGrad2Key, @[KKMix(ac, UIColor.whiteColor, 0.15), KKMix(ac, UIColor.blackColor, 0.15)], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                KKColorTraitsOne(t, ag);
                fg = @"rgba(255,255,255,1.000000)";
                if (schemeFg) fg = KKRGBAString(schemeFg);
                else if (useFunc) {
                    UIColor *ff = KKHexColor(KKS(light ? @"FuncFgL" : @"FuncFgD"));
                    CGFloat r = 0, g2 = 0, b = 0, a = 1; [ac getRed:&r green:&g2 blue:&b alpha:&a];
                    if (ff) fg = KKRGBAString(ff);
                    else if (0.299 * r + 0.587 * g2 + 0.114 * b > 0.6) fg = @"rgba(20,20,22,1.000000)";
                }
                tag = [tag stringByAppendingFormat:@"acc%@%@", KKRGBAString(ac), objc_getAssociatedObject(ag, kKKImgKey) ? @"img" : @""];
            }
        }
        // 2.10.80：逐个自定义里单独设的字色
        if ([KKP(@"LetterScheme") integerValue] == 7) {
            NSString *K = KKSingleKeyName(space ? @"space" : kid);
            UIColor *uf = K ? KKHexColor(KKS([@"LetFg" stringByAppendingString:K])) : nil;
            if (uf) { fg = KKRGBAString(uf); tag = [tag stringByAppendingFormat:@"F%@", fg]; }
        }
        if (fg) {
            KKFGSet(t.symbolStyle, fg);
            if (!ret) t.symbolStyle.textOpacity = 1;
            KKFGSet(t.fallbackSymbolStyle, fg);
            for (UIKBTextStyle *ts in [t.secondarySymbolStyles copy] ?: @[]) KKFGSet(ts, fg);
        }
        // iOS 26：按键圆角 8.5pt（iOS 26 真机截图量得 ≈8.5pt）；「键盘圆角」开着时也用同样圆角
        if (gStyle26 || gPicTheme || KKB(@"KeyRound")) KKRoundGeometry(t, 8.5);
        NSInteger sm = 1;   // 2.10.31：iOS 26 一律无阴影（阴影/描边设置已删）
        // iOS 26 风格 / 图片主题：除非自定义了阴影，一律无阴影
        if ((gStyle26 || pic) && sm != 2) KKStripShadow(t);
        // 阴影：0 跟随系统 1 关闭 2 自定义；质感按键默认加一点描边和阴影（图片主题时不改）
        if (!pic) {
            double sw = 0;
            if (texture && sw <= 0) sw = 0.5;
            if (sm != 0 || sw > 0 || texture) {
                NSArray *all = [t.renderEffects copy] ?: @[];
                NSMutableArray *keep = [NSMutableArray array];
                for (id e in all) {
                    BOOL isShadow = [e isKindOfClass:%c(UIKBShadowEffect)];
                    BOOL isEdge = [e isKindOfClass:%c(UIKBEdgeEffect)];
                    if (isShadow && sm != 0) continue;
                    if (isEdge && sw > 0) continue;
                    [keep addObject:e];
                }
                [t removeAllRenderEffects];
                for (id e in keep) [t addRenderEffect:e];
                if (sm == 2) {
                    NSString *sc = KKKBColorString(KKS([@"ShadowCol" stringByAppendingString:LD])) ?: (light ? @"rgba(142,142,147,1.000000)" : @"rgba(0,0,0,0.600000)");
                    double h = KKD(@"ShadowH");
                    if (h > 0) { id se = [%c(UIKBShadowEffect) effectWithColor:sc offset:CGSizeMake(0, h) insets:UIEdgeInsetsZero weight:1]; if (se) [t addRenderEffect:se]; }
                }
                if (sw > 0) {
                    NSString *ec = KKKBColorString(KKS([@"StrokeCol" stringByAppendingString:LD])) ?: (light ? @"rgba(142,142,147,0.450000)" : @"rgba(255,255,255,0.250000)");
                    id ee = [%c(UIKBEdgeEffect) effectWithColor:ec edges:15 inset:0 weight:sw];
                    if (ee) [t addRenderEffect:ee];
                }
            }
        }
        // 键盘缓存按 hashString 存图：带上浅深色、按键类别和外观指纹；同一个 traits 被处理多次时不重复追加
        if ([t respondsToSelector:@selector(setHashString:)]) {
            NSString *hs = t.hashString ?: @"";
            NSRange r = [hs rangeOfString:@"|kk"];
            if (r.location != NSNotFound) hs = [hs substringToIndex:r.location];
            // 2.10.6：我们的后缀压成固定 16 位十六进制。.ips 全崩在 UIKBCacheToken stringForConstruction 的 malloc：
            // 2.10.3 让 tag 变长约 25 字符就崩、2.10.2 不崩（用户实测）→ 推断系统拼缓存键时按定长缓冲写，hashString 太长会写越界
            NSString *sfx = [NSString stringWithFormat:@"%@%d%d%d%@_%@%@", LD, func, space, blue, tag, gLookSig, gPicTheme ? gPicGeo : @""];
            t.hashString = [NSString stringWithFormat:@"%@|kk%016llx", hs, KKHash64(sfx)];
        }
    } @catch (NSException *e) {}
    }
}

// 缓存 key 带上外观指纹：键盘图片缓存（整块键盘图 / 单键图）是按这些 key 存的，
// 不带的话改了外观、换了版本还会拿到旧图（之前的系统灰键、带阴影的图）
static NSString *KKSigSuffixed(NSString *k) {
    if (![k isKindOfClass:NSString.class] || !KKOn() || gSafeMode) return k;
    // 2.10.6：后缀压成定长（缓存键过长疑似让系统写越界，见 hashString 处）
    NSString *suf = [NSString stringWithFormat:@"_k%016llx", KKHash64([NSString stringWithFormat:@"%@%@", gLookSig, gPicTheme ? gPicGeo : @""])];
    if ([k hasSuffix:suf]) return k;
    return [k stringByAppendingString:suf];
}

// 有的渲染工厂子类自己重写了 traitsForKey:onKeyplane:（可能在父类之后又改颜色 / 加阴影），
// 只钩父类不够：把 UIKitCore 里所有自己实现了这个方法的 UIKBRenderFactory 子类都钩上，保证我们最后改
static void KKHookFactorySubclasses(void) {
    Class base = objc_getClass("UIKBRenderFactory");
    if (!base) return;
    Dl_info info;
    Method bm = class_getInstanceMethod(base, @selector(traitsForKey:onKeyplane:));
    if (!bm || !dladdr((void *)method_getImplementation(bm), &info) || !info.dli_fname) return;
    unsigned int n = 0;
    const char **names = objc_copyClassNamesForImage(info.dli_fname, &n);
    if (!names) return;
    SEL sel = @selector(traitsForKey:onKeyplane:), hsel = NSSelectorFromString(@"hashStringElement");
    for (unsigned int i = 0; i < n; i++) {
        if (strncmp(names[i], "UIKBRenderFactory", 17) != 0 || strcmp(names[i], "UIKBRenderFactory") == 0) continue;
        Class c = objc_getClass(names[i]);
        if (!c) continue;
        BOOL sub = NO;
        for (Class s = class_getSuperclass(c); s; s = class_getSuperclass(s)) if (s == base) { sub = YES; break; }
        if (!sub) continue;
        unsigned int mc = 0;
        Method *ms = class_copyMethodList(c, &mc);
        Method own = NULL, ownH = NULL;
        for (unsigned int j = 0; j < mc; j++) {
            if (method_getName(ms[j]) == sel) own = ms[j];
            else if (method_getName(ms[j]) == hsel) ownH = ms[j];
        }
        free(ms);
        if (own) {
            IMP *slot = (IMP *)calloc(1, sizeof(IMP));
            IMP rep = imp_implementationWithBlock(^id(id me, id key, id kp) {
                id t = ((id (*)(id, SEL, id, id))*slot)(me, sel, key, kp);
                KKApplyKeyTraits((UIKBRenderFactory *)me, t, key, kp);
                return t;
            });
            *slot = method_setImplementation(own, rep);
        }
        if (ownH) {
            IMP *slot = (IMP *)calloc(1, sizeof(IMP));
            IMP rep = imp_implementationWithBlock(^id(id me) { return KKSigSuffixed(((id (*)(id, SEL))*slot)(me, hsel)); });
            *slot = method_setImplementation(ownH, rep);
        }
    }
    free(names);
}

// 外观变了：让已经画好的键盘重新取图（缓存 key 已变，会重新渲染）
static void KKRedrawKeyplanes(void) {
    Class kpv = objc_getClass("UIKBKeyplaneView"), star = objc_getClass("UIKeyboardLayoutStar");
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (!KKIsKeyboardWindow(w)) continue;
            NSMutableArray *q = [w.subviews mutableCopy];
            NSUInteger i = 0;
            while (i < q.count && i < 800) {
                UIView *v = q[i++];
                if ((kpv && [v isKindOfClass:kpv]) || (star && [v isKindOfClass:star])) {
                    @try {
                        if ([v respondsToSelector:@selector(purgeLayerContents)]) ((void (*)(id, SEL))objc_msgSend)(v, @selector(purgeLayerContents));
                    } @catch (NSException *e) {}
                    [v.layer setNeedsDisplay]; [v setNeedsDisplay]; [v setNeedsLayout];
                    if (kpv && [v isKindOfClass:kpv]) continue;
                }
                [q addObjectsFromArray:v.subviews];
            }
        }
    }
}

// 双保险：无名渐变（没有颜色名的 UIKBGradient / 丢了 _color 的 UIKBColorGradient）不让系统拿 NULL 去 UIKBGetNamedColor
// 两色竖向渐变（上→下），按颜色缓存，永不释放；返回前多 retain 一次
static CGGradientRef KKTwoCGGradient(UIColor *a, UIColor *b) {
    static NSMutableDictionary *cache; static NSObject *lk;
    static dispatch_once_t o; dispatch_once(&o, ^{ cache = [NSMutableDictionary dictionary]; lk = [NSObject new]; });
    NSString *k = [KKRGBAString(a) stringByAppendingString:KKRGBAString(b)];
    @synchronized (lk) {
        NSValue *v = cache[k];
        CGGradientRef gr = v ? (CGGradientRef)v.pointerValue : NULL;
        if (!gr) {
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            CGFloat r1 = 0, g1 = 0, b1 = 0, a1 = 1, r2 = 0, g2 = 0, b2 = 0, a2 = 1;
            [a getRed:&r1 green:&g1 blue:&b1 alpha:&a1]; [b getRed:&r2 green:&g2 blue:&b2 alpha:&a2];
            CGFloat comps[8] = {r1, g1, b1, 1, r2, g2, b2, 1}; CGFloat locs[2] = {0, 1};
            gr = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
            CGColorSpaceRelease(cs);
            if (gr) cache[k] = [NSValue valueWithPointer:gr];
        }
        if (gr) CGGradientRetain(gr);
        return gr;
    }
}
// 强调色渐变（两端同色），按颜色缓存，永不释放
static CGGradientRef KKAccentCGGradient(UIColor *c) {
    static NSMutableDictionary *cache; static NSObject *lk;
    static dispatch_once_t o; dispatch_once(&o, ^{ cache = [NSMutableDictionary dictionary]; lk = [NSObject new]; });
    NSString *k = KKRGBAString(c);
    @synchronized (lk) {
        NSValue *v = cache[k];
        if (v) { CGGradientRef cg = (CGGradientRef)v.pointerValue; CGGradientRetain(cg); return cg; }
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat r = 0, g = 0, b = 0, a = 1; [c getRed:&r green:&g blue:&b alpha:&a];
        CGFloat comps[8] = {r, g, b, a, r, g, b, a}; CGFloat locs[2] = {0, 1};
        CGGradientRef gr = CGGradientCreateWithColorComponents(cs, comps, locs, 2);
        CGColorSpaceRelease(cs);
        if (gr) cache[k] = [NSValue valueWithPointer:gr];
        if (gr) CGGradientRetain(gr);   // 和 KKFallbackCGGradient 一样多 retain 一次（调用方可能 release）
        return gr;
    }
}
%group GradGuard
%hook UIKBGradient
- (CGGradientRef)CGGradient {
    // 2.9.99：挂了方案强调色的系统蓝回车渐变：位图格式已按系统蓝探测成 RGB，这里直接给强调色的渐变
    UIColor *ac = objc_getAssociatedObject(self, kKKAccentKey);
    if (ac) { CGGradientRef ag = KKAccentCGGradient(ac); if (ag) return ag; }
    if (object_getClass(self) == objc_getClass("UIKBGradient") && KKGradientNameless(self)) return KKFallbackCGGradient();
    return %orig;
}
- (id)copyWithZone:(NSZone *)z {
    id c = %orig;
    @try { id ac = objc_getAssociatedObject(self, kKKAccentKey); if (ac && c) objc_setAssociatedObject(c, kKKAccentKey, ac, OBJC_ASSOCIATION_RETAIN_NONATOMIC); } @catch (NSException *e) {}
    return c;
}
%end
%hook UIKBColorGradient
// 2.9.5：UIKBColorGradient 没有颜色名，系统把它当「非 RGB 渐变」→ 按键画在灰度位图里，冷灰功能键变成中性灰（用户截图 #B3B3B3 = #AEB3BD 的亮度）。
// 它本来就是 UIColor（RGB）渐变：如实回答 YES，按键按 RGB 画
- (BOOL)usesRGBColors { return YES; }
- (CGGradientRef)CGGradient {
    NSArray *g2 = objc_getAssociatedObject(self, kKKGrad2Key);
    (void)g2;
    if (gIvColor && !object_getIvar(self, gIvColor)) {
        if (KKGradientNameless(self)) return KKFallbackCGGradient();
    }
    return %orig;
}
%end
// 2.9.8：位图颜色格式。iOS 15 UIKBRenderer（class-dump）有 _forceColorFormat / -forceColorFormat: / contentColorFormat /
// +imageContextWithSize:scale:colorFormat:opaque:invert:，位图格式按颜色探测结果选（灰度 / RGB / 只有 alpha），
// 也可以由调用方强制。格式枚举值头文件里没有，所以不猜：用系统自己的 +imageContextWithSize:… 各建一个 1x1 位图，
// 看它的色彩空间（Monochrome / RGB / 无 = 只有 alpha）就知道哪个值是 RGB。每个 App 每个系统版本只探一次，结果存 App 自己的偏好；
// 探测前写标记，若探测中崩了，下次看到标记就永不再探（不强制，退回系统行为）。
// 只在图片主题 / 自定义键盘配色时（会有任意 RGB 颜色的无名渐变），对自己建位图的渲染器（context 参数为 NULL）调 forceColorFormat:RGB，
// 让系统自己的路径（建位图 + 缓存记录格式）保持一致；不替换系统建好的 context，不改 contentColorFormat 的返回值
static long long gRGBFmt = -2;   // -2 未探测 -1 探测失败
static long long gMonoFmt = -1;  // 2.9.9：灰度位图格式的值（探测时一起记下）
static BOOL gFmtProbing;          // 探测时自己调 imageContext…，不走下面的升级钩子
static NSString *KKFmtDefaultsKey(void) { return [@"KKRGBFmt-" stringByAppendingString:UIDevice.currentDevice.systemVersion ?: @"?"]; }
static int KKCtxKind(CGContextRef c) {
    if (!c) return -1;
    if (CGBitmapContextGetBitsPerPixel(c) == 0) return 0;
    CGColorSpaceRef cs = CGBitmapContextGetColorSpace(c);
    if (!cs) return 3;   // 只有 alpha
    CGColorSpaceModel m = CGColorSpaceGetModel(cs);
    if (m == kCGColorSpaceModelMonochrome) return 1;
    if (m == kCGColorSpaceModelRGB) return CGBitmapContextGetBitsPerComponent(c) == 8 ? 2 : 4;
    return 0;
}
static BOOL KKFmtForceWanted(void) {
    return KKLookActive() && (gPicTheme || KKB(@"ColorsEnabled") || KKB(@"GlassKeys") || [KKP(@"LetterScheme") integerValue] > 0);   // 2.10.81 玻璃感   // 2.10.67：字母键配色也要 RGB 位图，否则彩色字母被画成灰（几乎白）
}
static long long KKRGBFormat(void) {
    if (gRGBFmt != -2) return gRGBFmt;
    static NSObject *lk; static dispatch_once_t once; dispatch_once(&once, ^{ lk = [NSObject new]; });
    @synchronized (lk) {
        if (gRGBFmt != -2) return gRGBFmt;
        NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
        NSString *k = KKFmtDefaultsKey();
        id saved = [ud objectForKey:k];
        id savedMono = [ud objectForKey:[k stringByAppendingString:@"-mono"]];
        if ([saved isKindOfClass:NSNumber.class] && [savedMono isKindOfClass:NSNumber.class]) { gRGBFmt = [saved longLongValue]; gMonoFmt = [savedMono longLongValue]; return gRGBFmt; }
        if ([ud boolForKey:@"KKFmtProbing"]) { gRGBFmt = -1; return gRGBFmt; }   // 上次探测没跑完（崩了）：不再探
        Class r = objc_getClass("UIKBRenderer");
        SEL s = NSSelectorFromString(@"imageContextWithSize:scale:colorFormat:opaque:invert:");
        if (!r || ![r respondsToSelector:s]) { gRGBFmt = -1; return gRGBFmt; }
        [ud setBool:YES forKey:@"KKFmtProbing"]; [ud synchronize];
        long long best = -1, wide = -1;
        gFmtProbing = YES;
        for (long long v = 0; v <= 3; v++) {
            // 1x1 小位图，故意不释放（不确定该方法返回 +1 还是 +0；漏 4 个 1x1 无所谓，过度释放会崩）
            CGContextRef c = ((CGContextRef (*)(id, SEL, CGSize, double, long long, BOOL, BOOL))objc_msgSend)(r, s, CGSizeMake(1, 1), 1, v, NO, NO);
            int kind = KKCtxKind(c);
            if (kind == 2 && best < 0) best = v;
            if (kind == 1 && gMonoFmt < 0) gMonoFmt = v;
            if (kind == 4 && wide < 0) wide = v;
        }
        gFmtProbing = NO;
        gRGBFmt = best >= 0 ? best : wide;
        [ud setObject:@(gRGBFmt) forKey:k];
        [ud setObject:@(gMonoFmt) forKey:[k stringByAppendingString:@"-mono"]];
        [ud removeObjectForKey:@"KKFmtProbing"]; [ud synchronize];
        return gRGBFmt;
    }
}
// 2.9.91：用户截图（IMG_3434，默认主题+樱花）：功能键 #E8BCC6 画成灰、字色画成黑 = 按键位图仍是灰度格式（推断）。
// 颜色探测钩子里给渲染器打标记「有我们的彩色」，系统建位图前（ensureContext）若格式还是灰度，就把渲染器自己的
// _contentColorFormat 改成探测出的 RGB 值：位图由系统按这个格式建、读写也按这个格式，前后一致（2.9.9 崩是只换了位图没换格式）
static const void *kKKHasColorKey = &kKKHasColorKey;
static void KKMarkColor(id r) { if (r) objc_setAssociatedObject(r, kKKHasColorKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
static void KKUpgradeFormat(id r) {
    if (!r || !objc_getAssociatedObject(r, kKKHasColorKey)) return;
    long long rgb = KKRGBFormat();
    if (rgb < 0 || gMonoFmt < 0) return;
    static Ivar iv; static dispatch_once_t o;
    dispatch_once(&o, ^{ Class c = objc_getClass("UIKBRenderer"); if (c) iv = class_getInstanceVariable(c, "_contentColorFormat"); });
    if (!iv) return;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || (enc[0] != 'q' && enc[0] != 'l')) return;
    long long *pv = (long long *)((uint8_t *)(__bridge void *)r + ivar_getOffset(iv));
    if (*pv == gMonoFmt) *pv = rgb;
}
static BOOL KKRendererDetecting(id r) {
    SEL s = NSSelectorFromString(@"colorDetectMode");
    if (![r respondsToSelector:s]) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(r, s);
}
static CGContextRef KKRendererCtx(id r) {
    // 2.9.90：字是用 NSString / UIImage 画进「当前上下文」的，优先拿当前上下文；颜色探测阶段不换名字（让探测看到我们的颜色）
    if (KKRendererDetecting(r)) return NULL;
    CGContextRef cur = UIGraphicsGetCurrentContext();
    if (!cur) {
        SEL s = NSSelectorFromString(@"context");
        if ([r respondsToSelector:s]) cur = ((CGContextRef (*)(id, SEL))objc_msgSend)(r, s);
    }
    // 2.9.93：只在彩色（RGB）位图里染色。空格 / 句号 / 九宫格两侧等键画在只有 alpha（可能反相）的遮罩位图里，
    // 染色会把整个键填满（用户截图 IMG_3442/3444 深红整块）；这些键由系统按探测到的颜色（我们报的字色）上色
    int k = KKCtxKind(cur);
    return (k == 2 || k == 4) ? cur : NULL;
}
static void KKTintBegin(CGContextRef ctx) {
    CGContextSaveGState(ctx);
    CGContextBeginTransparencyLayer(ctx, NULL);
}
static void KKTintEnd(CGContextRef ctx, UIColor *c, CGRect r) {
    CGContextSaveGState(ctx);
    if (!CGRectIsEmpty(r) && !CGRectIsInfinite(r)) CGContextClipToRect(ctx, CGRectInset(r, -3, -3));
    CGContextSetBlendMode(ctx, kCGBlendModeSourceIn);
    CGContextSetFillColorWithColor(ctx, c.CGColor);
    CGContextFillRect(ctx, CGContextGetClipBoundingBox(ctx));
    CGContextRestoreGState(ctx);
    CGContextEndTransparencyLayer(ctx);
    CGContextRestoreGState(ctx);
}
// 2.10.8 诊断：画面主题按键被画成灰度——记录每个渲染器：探测到我们颜色没有、建位图前后格式、最终位图类型
static NSMutableDictionary *gFD; static NSObject *gFDLock; static BOOL gFDScheduled;
static void KKFD(NSString *k) {
    return;   // 2.10.20：诊断关闭（用户要求）
    static dispatch_once_t o; dispatch_once(&o, ^{ gFD = [NSMutableDictionary dictionary]; gFDLock = [NSObject new]; });
    @synchronized (gFDLock) { gFD[k] = @([gFD[k] intValue] + 1); }
}
static long long KKFmtIvar(id r, const char *name) {
    Ivar iv = class_getInstanceVariable(object_getClass(r), name);
    if (!iv) return -99;
    const char *enc = ivar_getTypeEncoding(iv);
    if (!enc || (enc[0] != 'q' && enc[0] != 'l' && enc[0] != 'i')) return -98;
    uint8_t *base = (uint8_t *)(__bridge void *)r + ivar_getOffset(iv);
    return enc[0] == 'i' ? *(int *)base : *(long long *)base;
}
static void KKFDDraw(id r, NSString *what) {
    return;
    @try {
        CGContextRef cur = UIGraphicsGetCurrentContext();
        KKFD([NSString stringWithFormat:@"draw %@ cur=%d fmt=%lld force=%lld marked=%d", what, KKCtxKind(cur), KKFmtIvar(r, "_contentColorFormat"), KKFmtIvar(r, "_forceColorFormat"), objc_getAssociatedObject(r, kKKHasColorKey) != nil]);
    } @catch (NSException *e) {}
}
static void KKFDSchedule(void);
static void KKFDRedump(void) { gFDScheduled = NO; KKFDSchedule(); }
static BOOL gFDGridDone;
static void KKFDGrid(UIView *v) {
    if (gFDGridDone) return; gFDGridDone = YES;
    NSMutableString *ch = [NSMutableString string];
    for (UIView *p = v; p && ch.length < 1500; p = p.superview) {
        CGFloat w = -1, a = 0; if (p.backgroundColor) [p.backgroundColor getWhite:&w alpha:&a];
        [ch appendFormat:@"%@ %.0fx%.0f%@%@ | ", NSStringFromClass(p.class), p.bounds.size.width, p.bounds.size.height, p.hidden ? @" H" : @"", a > 0.01 ? [NSString stringWithFormat:@" bg%.2f/%.2f", w, a] : @""];
    }
    NSMutableString *sub = [NSMutableString string];
    for (UIView *c in v.subviews) [sub appendFormat:@"%@%@ %.0fx%.0f, ", NSStringFromClass(c.class), c.hidden ? @"(H)" : @"", c.bounds.size.width, c.bounds.size.height];
    KKFD([NSString stringWithFormat:@"gridchain %@", ch]);
    KKFD([NSString stringWithFormat:@"gridsubs %@", sub]);
    gFDScheduled = NO; KKFDSchedule();
}
static void KKFDSchedule(void) {
    return;
    if (gFDScheduled || gSB || ![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.mobilesafari"]) return; gFDScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSMutableString *d = [NSMutableString stringWithFormat:@"KeyKit %@ 诊断 %@\nPic=%ld PicDark=%d Colors=%d Force=%d RGBFmt=%lld MonoFmt=%lld\n", KKVERSION, NSBundle.mainBundle.bundleIdentifier, (long)gPicTheme, gPicDark, KKB(@"ColorsEnabled"), KKFmtForceWanted(), KKRGBFormat(), gMonoFmt];
        @try {   // 各格式值实际建出的位图类型（1x1，同启动探测）
            Class rc = objc_getClass("UIKBRenderer"); SEL ps = NSSelectorFromString(@"imageContextWithSize:scale:colorFormat:opaque:invert:");
            if (rc && [rc respondsToSelector:ps]) for (long long v = 0; v <= 3; v++) {
                CGContextRef c = ((CGContextRef (*)(id, SEL, CGSize, double, long long, BOOL, BOOL))objc_msgSend)(rc, ps, CGSizeMake(1, 1), 1, v, NO, NO);
                [d appendFormat:@"fmt%lld kind=%d bpp=%zu ", v, KKCtxKind(c), c ? CGBitmapContextGetBitsPerPixel(c) : 0];
            }
            [d appendString:@"\n"];
        } @catch (NSException *e) {}
        @try {   // 2.10.12：屏幕上键盘各层的位图颜色类型 / 合成滤镜（找颜色在哪一步变灰）
            UIView *root = (UIView *)gStar;
            __block int n = 0;
            __block void (^walk)(CALayer *, int);
            void (^impl)(CALayer *, int) = ^(CALayer *l, int dep) {
                if (n > 60 || dep > 14) return;
                id ct = l.contents; NSString *info = nil;
                if (ct && CFGetTypeID((__bridge CFTypeRef)ct) == CGImageGetTypeID()) {
                    CGImageRef im = (__bridge CGImageRef)ct; CGColorSpaceRef cs = CGImageGetColorSpace(im);
                    info = [NSString stringWithFormat:@"img %zux%zu model=%d bpp=%zu", CGImageGetWidth(im), CGImageGetHeight(im), cs ? (int)CGColorSpaceGetModel(cs) : -1, CGImageGetBitsPerPixel(im)];
                } else if (ct) info = [NSString stringWithFormat:@"contents=%@", NSStringFromClass([ct class])];
                id cf = l.compositingFilter;
                if (info || cf || l.filters.count || l.mask) {
                    n++;
                    [d appendFormat:@"%d %@ %.0fx%.0f %@%@%@%@ op%.2f\n", dep, NSStringFromClass(l.delegate ? [(id)l.delegate class] : l.class), l.bounds.size.width, l.bounds.size.height, info ?: @"", cf ? [NSString stringWithFormat:@" cf=%@", cf] : @"", l.filters.count ? [NSString stringWithFormat:@" filters=%@", [l.filters valueForKey:@"name"]] : @"", l.mask ? @" mask" : @"", l.opacity];
                }
                for (CALayer *c in l.sublayers) walk(c, dep + 1);
            };
            walk = impl;
            if (root) impl(root.layer, 0); else [d appendString:@"no star\n"];
            walk = nil;
        } @catch (NSException *e) {}
        @try {   // 2.10.17：所有窗口里类名带 Candidate 的视图（找展开的候选网格是哪个类）
            int cn = 0;
            NSMutableArray *stack = [NSMutableArray array];
            for (UIWindow *w in UIApplication.sharedApplication.windows) [stack addObject:w];
            Class tw = NSClassFromString(@"UIRemoteKeyboardWindow"); (void)tw;
            while (stack.count && cn < 40) {
                UIView *x = stack.lastObject; [stack removeLastObject];
                NSString *nm = NSStringFromClass(x.class);
                if ([nm rangeOfString:@"Candidate"].location != NSNotFound || [nm rangeOfString:@"Grid"].location != NSNotFound) {
                    CGRect r = [x convertRect:x.bounds toView:nil];
                    CGFloat w = -1, a = 0; if (x.backgroundColor) [x.backgroundColor getWhite:&w alpha:&a];
                    [d appendFormat:@"C %@ %.0f,%.0f %.0fx%.0f%@%@\n", nm, r.origin.x, r.origin.y, r.size.width, r.size.height, x.hidden ? @" H" : @"", a > 0.01 ? [NSString stringWithFormat:@" bg%.2f/%.2f", w, a] : @""];
                    cn++;
                }
                for (UIView *c in x.subviews) [stack addObject:c];
            }
        } @catch (NSException *e) {}
        @synchronized (gFDLock) { for (NSString *k in [gFD.allKeys sortedArrayUsingSelector:@selector(compare:)]) [d appendFormat:@"%@=%@\n", k, gFD[k]]; }
        UIPasteboard.generalPasteboard.string = d;
        KKToast(@"KeyKit 诊断已复制，粘贴发给我");
    });
}
%hook UIKBRenderer
// 2.9.10：2.9.9 在 +imageContextWithSize:… 里把灰度位图改成 RGB，渲染器仍按灰度格式读写像素 → SpringBoard 崩溃进安全模式。已撤掉
- (id)initWithContext:(CGContextRef)ctx withSize:(CGSize)sz withScale:(double)sc opaque:(BOOL)op renderFlags:(long long)rf assetIdiom:(long long)ai {
    id r = %orig;
    @try { KKFD([NSString stringWithFormat:@"init ctx=%@ kind=%d", ctx ? @"有" : @"无", KKCtxKind(ctx)]); KKFDSchedule(); } @catch (NSException *e) {}
    if (!r || ctx || !KKFmtForceWanted()) return r;
    @try {
        long long f = KKRGBFormat();
        SEL fs = NSSelectorFromString(@"forceColorFormat:");
        if (f >= 0 && [r respondsToSelector:fs]) ((void (*)(id, SEL, long long))objc_msgSend)(r, fs, f);
    } @catch (NSException *e) {}
    return r;
}
// 2.9.6：回车「前往」蓝色被画成灰 #7B7B7B（用户截图取色，= #007AFF 的亮度），2.9.5 钩 usesRGBColors 没用。
// 根因：UIKBRenderer 先走一遍「颜色探测」（detectColorsForGradient: → 按颜色名 detectColorsForNamedColor:），
// 按探测到的颜色决定位图格式（灰度 / RGB）。UIKBColorGradient 没有颜色名 → 什么都没探测到 → 灰度位图。
// 修：探测到 UIKBColorGradient 时把它的 UIColor 也报给渲染器（_addDetectedColor:，系统自己的入口），位图按 RGB 画
- (void)detectColorsForGradient:(id)g {
    %orig;
    @try {
        Class cgc = objc_getClass("UIKBColorGradient");
        if (!g || !gIvColor || !cgc || ![g isKindOfClass:cgc]) return;
        UIColor *c = object_getIvar(g, gIvColor);
        if (![c isKindOfClass:UIColor.class]) return;
        SEL add = NSSelectorFromString(@"_addDetectedColor:"), named = NSSelectorFromString(@"detectColorsForNamedColor:");
        gDiagDetect++;
        KKFD([NSString stringWithFormat:@"detectGrad add=%d named=%d", [self respondsToSelector:add], [self respondsToSelector:named]]);
        KKMarkColor(self);
        if ([self respondsToSelector:add]) {
            CGColorRef cg = c.CGColor;
            ((void (*)(id, SEL, CGColorRef))objc_msgSend)(self, add, cg);
        } else if ([self respondsToSelector:named]) {
            ((void (*)(id, SEL, id))objc_msgSend)(self, named, KKRGBAString(c));
        }
    } @catch (NSException *e) {}
}
- (void)_drawLinearGradient:(id)g inRect:(CGRect)r {
    if (!KKRendererDetecting(self)) KKFDDraw(self, [NSString stringWithFormat:@"grad%@", [g isKindOfClass:objc_getClass("UIKBColorGradient")] ? @"C" : @"S"]);
    // 2.10.13：诊断（2.10.11/12）证实：按键底色画进的是 RGB 位图、上屏各层也是 RGB、无滤镜，
    // 但画出来是颜色的亮度（灰）→ 系统画 UIKBColorGradient 时丢了颜色。改为我们自己用颜色填（RGB 位图里），画面主题按上浅下深两色渐变
    @try {
        Class cgc = objc_getClass("UIKBColorGradient");
        if (g && cgc && gIvColor && [g isKindOfClass:cgc] && !KKRendererDetecting(self)) {
            UIColor *c = object_getIvar(g, gIvColor);
            SEL cs = NSSelectorFromString(@"context");
            CGContextRef cx = [c isKindOfClass:UIColor.class] && [self respondsToSelector:cs] ? ((CGContextRef (*)(id, SEL))objc_msgSend)(self, cs) : NULL;
            int kind = KKCtxKind(cx);
            if (cx && (kind == 2 || kind == 4)) {
                NSArray *g2 = objc_getAssociatedObject(g, kKKGrad2Key);
                NSValue *gv = gPicTheme ? objc_getAssociatedObject(g, kKKGlassKey) : nil;
                CGContextSaveGState(cx);
                UIImage *kimg = objc_getAssociatedObject(g, kKKImgKey);
                if (kimg) {   // 2.10.74：单键配图，铺满键（等比裁切）
                    CGRect kr = r, cb = CGRectIntersection(r, CGContextGetClipBoundingBox(cx));
                    if (!CGRectIsNull(cb) && cb.size.width > 4 && cb.size.height > 4) kr = cb;
                    CGContextSetFillColorWithColor(cx, c.CGColor); CGContextFillRect(cx, r);
                    CGSize is = kimg.size; CGFloat s0 = MAX(kr.size.width / MAX(is.width, 1), kr.size.height / MAX(is.height, 1));
                    CGRect dr = CGRectMake(CGRectGetMidX(kr) - is.width * s0 / 2, CGRectGetMidY(kr) - is.height * s0 / 2, is.width * s0, is.height * s0);
                    CGContextClipToRect(cx, kr);
                    UIGraphicsPushContext(cx);
                    CGContextSetInterpolationQuality(cx, kCGInterpolationHigh);
                    [kimg drawInRect:dr];
                    UIGraphicsPopContext();
                    if (!gPicTheme && KKB(@"GlassKeys") && objc_getAssociatedObject(g, kKKFaceKey)) { CGContextRestoreGState(cx); CGContextSaveGState(cx); KKDrawGlass26(cx, r, c, YES); }   // 2.10.98：长按气泡的图片不画按键玻璃边
                } else if (gv) {
                    KKDrawGlass(cx, r, gv.CGRectValue, c);
                } else if (g2.count == 2 && gPicTheme) {
                    CGGradientRef gg = KKTwoCGGradient(g2[0], g2[1]);
                    if (gg) {
                        CGContextClipToRect(cx, r);
                        CGContextDrawLinearGradient(cx, gg, CGPointMake(CGRectGetMidX(r), CGRectGetMinY(r)), CGPointMake(CGRectGetMidX(r), CGRectGetMaxY(r)), kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
                        CGGradientRelease(gg);
                    } else { CGContextSetFillColorWithColor(cx, c.CGColor); CGContextFillRect(cx, r); }
                } else if (!gPicTheme && KKB(@"GlassKeys") && objc_getAssociatedObject(g, kKKFaceKey)) {
                    KKDrawGlass26(cx, r, c, NO);   // 2.10.81
                } else { CGContextSetFillColorWithColor(cx, c.CGColor); CGContextFillRect(cx, r); }
                CGContextRestoreGState(cx);
                KKFD(@"ourfill");
                return;
            }
        }
    } @catch (NSException *e) {}
    UIColor *ac = g ? objc_getAssociatedObject(g, kKKAccentKey) : nil;
    CGContextRef ctx = ac ? UIGraphicsGetCurrentContext() : NULL;
    if (!ctx) { SEL s = NSSelectorFromString(@"context"); if (ac && [self respondsToSelector:s]) ctx = ((CGContextRef (*)(id, SEL))objc_msgSend)(self, s); }
    if (!ac || !ctx || KKRendererDetecting(self)) { %orig; return; }
    CGContextSaveGState(ctx);
    CGContextSetFillColorWithColor(ctx, ac.CGColor);
    CGContextFillRect(ctx, r);
    CGContextRestoreGState(ctx);
}
- (void)forceColorFormat:(long long)f {
    KKFD([NSString stringWithFormat:@"forceColorFormat:%lld", f]);
    %orig;
}
- (void)ensureContext {
    long long f0 = -97, f1 = -97, ff = -97; BOOL marked = NO;
    @try { f0 = KKFmtIvar(self, "_contentColorFormat"); ff = KKFmtIvar(self, "_forceColorFormat"); marked = objc_getAssociatedObject(self, kKKHasColorKey) != nil; } @catch (NSException *e) {}
    @try { if (KKFmtForceWanted()) KKUpgradeFormat(self); } @catch (NSException *e) {}
    @try { f1 = KKFmtIvar(self, "_contentColorFormat"); } @catch (NSException *e) {}
    %orig;
    @try {
        // 2.10.10：不能调 -context（它内部会再调 ensureContext → 无限递归，2.10.8 闪退）；直接读 _context ivar
        int kind = -1; Ivar civ = class_getInstanceVariable(object_getClass(self), "_context");
        if (civ) { const char *e = ivar_getTypeEncoding(civ); if (e && e[0] == '^') kind = KKCtxKind(*(CGContextRef *)((uint8_t *)(__bridge void *)self + ivar_getOffset(civ))); }
        KKFD([NSString stringWithFormat:@"ensure marked=%d fmt %lld->%lld force=%lld kind=%d", marked, f0, f1, ff, kind]);
    } @catch (NSException *e) {}
}
// 2.9.88：字色（见 KKFGName）。颜色探测：报我们的颜色（位图按 RGB），不把 "KKFG|…" 交给系统解析
- (void)detectColorsForNamedColor:(id)n {
    NSString *orig = nil;
    UIColor *c = KKFGParse(n, &orig);
    if (!c) { %orig; return; }
    KKMarkColor(self);
    @try {
        SEL add = NSSelectorFromString(@"_addDetectedColor:");
        if ([self respondsToSelector:add]) ((void (*)(id, SEL, CGColorRef))objc_msgSend)(self, add, c.CGColor);
        else %orig(orig);
    } @catch (NSException *e) {}
}
- (BOOL)_drawKeyString:(id)str inRect:(CGRect)r withStyle:(id)st {
    if (!KKRendererDetecting(self)) KKFDDraw(self, @"str");
    UIColor *c = nil; NSString *orig = nil, *saved = nil;
    if ([st respondsToSelector:@selector(textColor)]) { saved = ((UIKBTextStyle *)st).textColor; c = KKFGParse(saved, &orig); }
    CGContextRef ctx = c ? KKRendererCtx(self) : NULL;
    if (!ctx) { if (c && !KKRendererDetecting(self)) [(UIKBTextStyle *)st setTextColor:orig]; BOOL ok = %orig; if (c) [(UIKBTextStyle *)st setTextColor:saved]; return ok; }
    [(UIKBTextStyle *)st setTextColor:orig];
    KKTintBegin(ctx);
    BOOL ok = %orig;
    KKTintEnd(ctx, c, r);
    [(UIKBTextStyle *)st setTextColor:saved];
    return ok;
}
- (BOOL)_drawSingleSymbol:(id)str inRect:(CGRect)r withStyle:(id)st {
    UIColor *c = nil; NSString *orig = nil, *saved = nil;
    if ([st respondsToSelector:@selector(textColor)]) { saved = ((UIKBTextStyle *)st).textColor; c = KKFGParse(saved, &orig); }
    CGContextRef ctx = c ? KKRendererCtx(self) : NULL;
    if (!ctx) { if (c && !KKRendererDetecting(self)) [(UIKBTextStyle *)st setTextColor:orig]; BOOL ok = %orig; if (c) [(UIKBTextStyle *)st setTextColor:saved]; return ok; }
    [(UIKBTextStyle *)st setTextColor:orig];
    KKTintBegin(ctx);
    BOOL ok = %orig;
    KKTintEnd(ctx, c, r);
    [(UIKBTextStyle *)st setTextColor:saved];
    return ok;
}
- (void)_drawKeyImage:(id)img inRect:(CGRect)r withStyle:(id)st force1xImages:(BOOL)f1 flipHorizontally:(BOOL)fh {
    // 2.9.92：图片（含九宫格功能键整块底图）不染色（2.9.91 染成了整块深红，用户截图 IMG_3438），只把名字换回系统原名
    NSString *orig = nil, *saved = nil; UIColor *c = nil;
    if ([st respondsToSelector:@selector(textColor)]) { saved = ((UIKBTextStyle *)st).textColor; c = KKFGParse(saved, &orig); }
    if (c && !KKRendererDetecting(self)) [(UIKBTextStyle *)st setTextColor:orig];
    // 2.10.92：shift / 删除这类小图标也染字色（IMG_3570 配色方案字是粉、这俩还是黑）；整块底图（比键框大）照旧不染
    BOOL glyph = NO;
    if (c && [img isKindOfClass:UIImage.class] && r.size.width > 4 && r.size.height > 4) {
        CGSize is = ((UIImage *)img).size;
        glyph = is.width > 0 && is.width < r.size.width * 0.8 && is.height < r.size.height * 0.8;
    }
    CGContextRef ctx = (glyph && !KKRendererDetecting(self)) ? KKRendererCtx(self) : NULL;
    if (ctx) { KKTintBegin(ctx); %orig; KKTintEnd(ctx, c, r); }
    else %orig;
    if (c) [(UIKBTextStyle *)st setTextColor:saved];
}
%end
%end

%group Look
%hook UIKBRenderFactory
- (id)traitsForKey:(id)key onKeyplane:(id)kp {
    id t = %orig;
    KKApplyKeyTraits((UIKBRenderFactory *)self, t, key, kp);
    return t;
}
- (id)hashStringElement { return KKSigSuffixed(%orig); }
- (double)keyCornerRadius {
    double r = %orig;
    if (gSafeMode) return r;
    if (gStyle26 || gPicTheme) return MAX(r, 8.5);   // iOS 26：更圆的按键（8.5pt）
    if (KKOn() && KKB(@"KeyRound")) return MAX(r, 8.5);
    return r;
}
%end
%hook UIKBKeyplaneView
- (id)cacheKey { return KKSigSuffixed(%orig); }
- (id)cacheIdentifierForKey:(id)key withState:(int)state { return KKSigSuffixed(%orig); }
- (id)cacheKeysForRenderFlags:(id)flags {
    id r = %orig;
    if (![r isKindOfClass:NSArray.class] || !KKOn() || gSafeMode) return r;
    NSMutableArray *a = [NSMutableArray arrayWithCapacity:[r count]];
    for (id k in r) [a addObject:KKSigSuffixed(k) ?: k];
    return a;
}
%end
%hook UIKBKeyView
- (id)cacheKey { return KKSigSuffixed(%orig); }
%end

// 键盘背后的宿主视图：直角模式铺键盘同色；圆角模式铺「键盘后面 App 的颜色」，圆角处不会露出宿主默认的黑底
static UIColor *KKSquareHostColor(void) {
    static UIColor *c;
    if (!c) c = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
        return tc.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:0.17 alpha:1] : [UIColor colorWithRed:0.82 green:0.835 blue:0.86 alpha:1];
    }];
    return c;
}
// 取键盘左上角正后方 App 画面的颜色（只看视图的背景色，不截图）
// 2.9.35：取某个视图在某点真实画出来的颜色
static UIColor *KKPixelOf(UIView *view, CGPoint lp) {
    if (!view) return nil;
    @try {
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
        fmt.scale = 1; fmt.opaque = NO;   // 2.9.38：不透明格式下画不出来的（模糊栏、远程视图）会变成黑色 → 圆角后面 / 信息输入栏一片黑
        UIGraphicsImageRenderer *rr = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1, 1) format:fmt];
        __block BOOL drew = NO;
        UIImage *img = [rr imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            CGContextTranslateCTM(ctx.CGContext, -lp.x, -lp.y);
            drew = [view drawViewHierarchyInRect:view.bounds afterScreenUpdates:NO];
        }];
        if (!drew || !img.CGImage) return nil;
        unsigned char px[4] = {0};
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef c = CGBitmapContextCreate(px, 1, 1, 8, 4, cs, kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(cs);
        if (!c) return nil;
        CGContextDrawImage(c, CGRectMake(0, 0, 1, 1), img.CGImage);
        CGContextRelease(c);
        if (px[3] < 235) return nil;   // 半透明 / 没画出来：不用
        // 2.9.52：App 不在前台（切 App 回来那一下）画出来的是黑 / 变暗的快照：不用
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return nil;
        return [UIColor colorWithRed:px[0] / 255.0 green:px[1] / 255.0 blue:px[2] / 255.0 alpha:1];
    } @catch (NSException *e) {}
    return nil;
}
static UIColor *KKSampleBehind(CGPoint screenPt, UITraitCollection *tc) {
    UIWindow *app = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (w.hidden || w.alpha < 0.01 || KKIsKeyboardWindow(w)) continue;
            if (!CGRectContainsPoint(w.frame, screenPt)) continue;
            if (!app || w.windowLevel >= app.windowLevel) app = w;
        }
    }
    if (!app) return nil;
    // 2.9.34：先按屏幕上真实画出来的像素取（网页是 WKWebView，没有 backgroundColor，按视图取会取成白色）
    { UIColor *pc = KKPixelOf(app, [app convertPoint:screenPt fromWindow:nil]); if (pc) return pc; }
    // 手动往下找最深的可见视图（不调用 App 的 hitTest，避免副作用）
    UIView *v = app;
    for (int depth = 0; depth < 40; depth++) {
        UIView *next = nil;
        for (UIView *c in v.subviews.reverseObjectEnumerator) {
            if (c.hidden || c.alpha < 0.01) continue;
            if (CGRectContainsPoint(c.bounds, [c convertPoint:screenPt fromView:nil])) { next = c; break; }
        }
        if (!next) break;
        v = next;
    }
    for (UIView *a = v; a; a = a.superview) {
        UIColor *c = [a.backgroundColor resolvedColorWithTraitCollection:tc];
        if (c && CGColorGetAlpha(c.CGColor) > 0.5) return KKOpaque(c);
    }
    return nil;
}

@interface KKBDState : NSObject
@property CGRect kb;
@property CGFloat top;
@property CGSize size;
@property NSInteger gen;
@property BOOL tb, dark, appAcc;
@property CGFloat accTop;   // 2.9.12：贴在键盘顶上那条（App 栏 / 候选栏）的顶边（窗口坐标），没有 = 极大
@property CGFloat avTop, avH;
@property (strong) UIColor *hostColor;
@end
@implementation KKBDState
@end

// 键盘背景：玻璃质感 = 圆角半透明面板；配色里设了键盘底色 = 纯色背景
static const void *kKKPanelKey = &kKKPanelKey;
static const void *kKKBDStateKey = &kKKBDStateKey;
static Class gHostClass;
static UIView *KKHostOf(UIView *v) {
    for (UIView *h = v.superview; h; h = h.superview) {
        if (gHostClass) { if ([h isKindOfClass:gHostClass]) return h; continue; }
        if ([NSStringFromClass(h.class) containsString:@"InputSetHostView"]) { gHostClass = h.class; return h; }
    }
    return nil;
}
// 2.9.9：候选栏自己的 backdropView 也是 UIKBInputBackdropView，以前也被铺了一块圆角面板（iOS 26 风格还上抬 10pt），
// 和候选栏底叠成「两层圆角、颜色不一」。只给键盘面板画，候选栏里的不画
static BOOL KKInAssist(UIView *v) {
    for (UIView *a = v.superview; a; a = a.superview) {
        if (a == gAV) return YES;
        if ([NSStringFromClass(a.class) containsString:@"InputAssistant"]) return YES;
    }
    return NO;
}
// 2.9.17：九宫格组字时系统在键盘区域盖一层候选视图，它自己也有一个 UIKBInputBackdropView（平时透明）。
// 以前给它也铺了不透明面板 → 按键整片被盖住、只剩候选行（就是「九宫格打字按键没了」）。候选视图里的背景一律不画
static BOOL KKInCandidateBackdrop(UIView *v) {
    int i = 0;
    for (UIView *a = v.superview; a && i < 14; a = a.superview, i++) if ([NSStringFromClass(a.class) containsString:@"Candidate"]) return YES;
    return NO;
}
// 2.9.30：键格高 = 键盘树（keyplane）里最上一排键的高度，不用等键盘铺好；量不到就用这个 App 上次记下的
// 2.9.31：看得见的键（不含键间空隙）：UIKBTree / UIKBShape 的 frame、paddedFrame 里最小的那个
static CGRect KKRectOf(id o, SEL sel) {
    if (!o || ![o respondsToSelector:sel]) return CGRectNull;
    NSMethodSignature *sig = [o methodSignatureForSelector:sel];
    if (!sig || strcmp(sig.methodReturnType, @encode(CGRect)) != 0) return CGRectNull;
    return ((CGRect (*)(id, SEL))objc_msgSend)(o, sel);
}
static CGFloat gKeyVisInsetX = 3;
static CGFloat KKTreeKeyCellH(void) {
    @try {
        UIKeyboardLayoutStar *ls = gStar;
        UIKBTree *kp = [ls respondsToSelector:@selector(keyplane)] ? ls.keyplane : nil;
        NSArray *keys = [kp respondsToSelector:@selector(keys)] ? kp.keys : nil;
        CGFloat W = ls.bounds.size.width > 0 ? ls.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
        CGFloat topY = CGFLOAT_MAX, h = 0;
        for (UIKBTree *k in keys) { if (![k respondsToSelector:@selector(frame)]) continue; CGRect kf = k.frame; if (CGRectIsEmpty(kf) || kf.size.width > W / 2) continue; if (kf.origin.y < topY) { topY = kf.origin.y; h = kf.size.height; } }
        // 2.9.34：第二排的顶 → 行距。diag：全键盘键 frame 39×46、y=7，行距约 54（frame 之间本身留了 8pt）；
        // 九宫格 frame 就是整格（行距 ≈ frame 高）。看得见的键：全键盘 frame 上下各缩 2、左右各缩 3.5；九宫格上下各缩 4、左右各缩 3
        CGFloat y2 = CGFLOAT_MAX;
        for (UIKBTree *k in keys) { if (![k respondsToSelector:@selector(frame)]) continue; CGRect kf = k.frame; if (CGRectIsEmpty(kf) || kf.size.width > W / 2) continue; if (kf.origin.y > topY + 10 && kf.origin.y < y2) y2 = kf.origin.y; }
        CGFloat F = round(h), P = y2 < CGFLOAT_MAX ? round(y2 - topY) : F + 8;
        if (F >= 30 && F <= 80 && P >= F - 1 && P <= 90) {
            BOOL gapped = F < P - 2;
            CGFloat insY = gapped ? 2 : 4;
            gKeyVisH = MAX(28, F - insY * 2);
            gKeyVisInsetX = gapped ? 3.5 : 3;
            gKeyGapY = P - gKeyVisH;                          // 上下两排看得见的键之间的空隙
            gKeyVisTop = topY + insY;                         // 最上一排看得见的键离键盘顶多远
            if (P >= 36) return P;
        }
    } @catch (NSException *e) {}
    return 0;
}
static NSString *KKKeyHCacheKey(void) { return [NSString stringWithFormat:@"com.hark.keykit.keycellh.%.0f", UIScreen.mainScreen.bounds.size.width]; }
static void KKPrimeKeyH(void) {
    CGFloat h = [[NSUserDefaults standardUserDefaults] doubleForKey:KKKeyHCacheKey()];   // 2.9.44：先用记下的全键盘尺寸
    if (h < 36) h = KKTreeKeyCellH();
    if (h >= 36 && h <= 90) {
        gKeyCellH = h;
        if (gKeyGapY < 0) {
            NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
            NSString *b = KKKeyHCacheKey();
            if ([ud objectForKey:[b stringByAppendingString:@".gap"]]) {
                gKeyGapY = [ud doubleForKey:[b stringByAppendingString:@".gap"]];
                gKeyVisTop = [ud doubleForKey:[b stringByAppendingString:@".top"]];
                CGFloat ix = [ud doubleForKey:[b stringByAppendingString:@".ix"]]; if (ix > 0) gKeyVisInsetX = ix;
            }
        }
        if (gKeyVisH < 28 || gKeyVisH > h) { CGFloat v = [[NSUserDefaults standardUserDefaults] doubleForKey:[KKKeyHCacheKey() stringByAppendingString:@".vis"]]; gKeyVisH = (v >= 28 && v <= h) ? v : h - 8; }
    }
}
// 2.9.22：工具栏按钮个数、位置和键盘最上一排的键对齐（全键盘 10 个、九宫格 5 个）
static void KKAlignToTopRow(KKToolbar *tb) {
    if (!tb) return;
    // 键盘最上一排的键：按钮个数、位置和它对齐
    NSMutableArray<NSValue *> *cols = nil;
    @try {
        UIKeyboardLayoutStar *ls = gStar;
        UIKBTree *kp = (ls.window && [ls respondsToSelector:@selector(keyplane)]) ? ls.keyplane : nil;
        NSArray *keys = [kp respondsToSelector:@selector(keys)] ? kp.keys : nil;
        CGFloat topY = CGFLOAT_MAX;
        for (UIKBTree *k in keys) { if (![k respondsToSelector:@selector(frame)]) continue; CGRect kf = k.frame; if (CGRectIsEmpty(kf) || kf.size.width > ls.bounds.size.width / 2) continue; topY = MIN(topY, kf.origin.y); }
        NSMutableArray *row = [NSMutableArray array];
        for (UIKBTree *k in keys) { if (![k respondsToSelector:@selector(frame)]) continue; CGRect kf = k.frame; if (CGRectIsEmpty(kf) || kf.size.width > ls.bounds.size.width / 2) continue; if (fabs(kf.origin.y - topY) < 3) [row addObject:[NSValue valueWithCGRect:kf]]; }
        [row sortUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) { return a.CGRectValue.origin.x < b.CGRectValue.origin.x ? NSOrderedAscending : NSOrderedDescending; }];
        if (row.count >= 3 && row.count <= 14) {
            cols = [NSMutableArray array];
            // 2.9.28：键的 frame 是整格（含键间空隙），往里缩 3pt 才是看得见的键，按钮之间留出和按键一样的空隙
            if (row.count >= 8 || gKeyCellH < 36) {   // 2.9.44：尺寸只按全键盘量（九宫格 / 中英文都用同一套，键盘高度一致）
                CGFloat oldVis = gKeyVisH, oldGap = gKeyGapY, oldTop = gKeyVisTop;
                CGFloat ch = KKTreeKeyCellH();   // 顺带算出 gKeyVisH / gKeyVisInsetX / 空隙
                if (ch >= 36 && ch <= 90 && (fabs(ch - gKeyCellH) > 0.5 || fabs(oldVis - gKeyVisH) > 0.5 || fabs(oldGap - gKeyGapY) > 0.5 || fabs(oldTop - gKeyVisTop) > 0.5)) {
                    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
                    [ud setDouble:gKeyGapY forKey:[KKKeyHCacheKey() stringByAppendingString:@".gap"]];
                    [ud setDouble:gKeyVisTop forKey:[KKKeyHCacheKey() stringByAppendingString:@".top"]];
                    [ud setDouble:gKeyVisInsetX forKey:[KKKeyHCacheKey() stringByAppendingString:@".ix"]];
                    gKeyCellH = ch;
                    [[NSUserDefaults standardUserDefaults] setDouble:ch forKey:KKKeyHCacheKey()];
                    [[NSUserDefaults standardUserDefaults] setDouble:gKeyVisH forKey:[KKKeyHCacheKey() stringByAppendingString:@".vis"]];
                    gPrefsGen++;   // 工具栏、底栏按新高度重建
                    dispatch_async(dispatch_get_main_queue(), ^{ KKRefreshAssistHeight(); for (UIView *d in gDocks.allObjects) [d setNeedsLayout]; });
                }
            }
            // 2.9.33：键的 frame 是 UIKBKeyplaneView 里的坐标（全键盘它在 LayoutStar 里右移 4pt），从它换算才和看到的键上下对齐
            UIView *kpv = nil;
            { NSMutableArray *q = [ls.subviews mutableCopy]; NSUInteger qi = 0; Class kc = objc_getClass("UIKBKeyplaneView");
              while (qi < q.count && qi < 60) { UIView *x = q[qi++]; if (kc && [x isKindOfClass:kc] && !x.hidden) { kpv = x; break; } [q addObjectsFromArray:x.subviews]; } }
            UIView *src = kpv ?: ls;
            if (row.count < 8) {
                // 2.9.35：九宫格不跟自己的 5 个键对齐，按全键盘的 10 列排（键盘面左右各留 4pt，十等分，每格缩 3.5pt）
                // 2.9.40：直接按工具栏自己的宽度算（九宫格的 LayoutStar 坐标和全键盘不一样，换算后整排左移贴到屏幕边）
                CGFloat W = tb.bounds.size.width > 0 ? tb.bounds.size.width : ls.bounds.size.width, pitch = (W - 8) / 10;
                for (NSUInteger c = 0; c < 10; c++) { CGRect r = CGRectInset(CGRectMake(4 + c * pitch, 0, pitch, 10), 3.5, 0); [cols addObject:[NSValue valueWithCGRect:CGRectMake(round(r.origin.x), 0, round(r.size.width), 0)]]; }
                row = [NSMutableArray array];
            }
            for (NSValue *v in row) { CGRect r = [src convertRect:v.CGRectValue toView:tb]; r = CGRectInset(r, gKeyVisInsetX, 0); [cols addObject:[NSValue valueWithCGRect:CGRectMake(round(r.origin.x), 0, round(r.size.width), 0)]]; }
        }
    } @catch (NSException *e) {}
    if (![cols isEqualToArray:tb.cols ?: @[]] && !(cols == nil && tb.cols == nil)) { tb.cols = cols; tb.builtGen = -1; [tb setNeedsLayout]; }
}
static const void *kKKInKBKey = &kKKInKBKey;
static void KKLayoutInKB(UIView *bdv, BOOL ext) {
    KKToolbar *tb = objc_getAssociatedObject(bdv, kKKInKBKey);
    UIView *sup = bdv.superview;
    BOOL land = bdv.window && bdv.window.bounds.size.width > bdv.window.bounds.size.height;
    BOOL on = KKOn() && KKInKBMode() && KKB(@"ToolbarEnabled") && !ext && !gToolbarHidden && !land && sup && bdv.bounds.size.height > 120;
    if (!on) { tb.hidden = YES; return; }
    if (!tb) {
        gMakeEmbedded = YES;
        tb = [KKToolbar new];
        gMakeEmbedded = NO;
        objc_setAssociatedObject(bdv, kKKInKBKey, tb, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (tb.superview != sup) [sup addSubview:tb];
    CGRect f = bdv.frame;
    CGRect nf = CGRectMake(f.origin.x, f.origin.y + 2, f.size.width, KKEmbedH());
    if (!CGRectEqualToRect(tb.frame, nf)) tb.frame = nf;
    tb.hidden = NO;
    KKAlignToTopRow(tb);
    if (sup.subviews.lastObject != tb) [sup bringSubviewToFront:tb];
}
// 2.9.62：圆角旁边的颜色按 App 记住（浅色 / 深色各一个，存在本 App 的偏好里，冷启动也有）
static CFAbsoluteTime gSettleUntil;
static UIColor *gGoodHCL, *gGoodHCD;
static UIColor *KKGoodHC(BOOL dark) {
    UIColor *c = dark ? gGoodHCD : gGoodHCL;
    if (c) return c;
    static BOOL loaded[2];
    if (loaded[dark]) return nil;
    loaded[dark] = YES;
    NSArray *a = [NSUserDefaults.standardUserDefaults arrayForKey:dark ? @"KKHostColorD" : @"KKHostColorL"];
    if (a.count == 3) c = [UIColor colorWithRed:[a[0] doubleValue] green:[a[1] doubleValue] blue:[a[2] doubleValue] alpha:1];
    if (c && !dark && [a[0] doubleValue] + [a[1] doubleValue] + [a[2] doubleValue] < 0.09) c = nil;   // 2.10.42：浅色下记成纯黑的作废（见 KKSetGoodHC）
    if (dark) gGoodHCD = c; else gGoodHCL = c;
    return c;
}
static void KKSetGoodHC(UIColor *c, BOOL dark) {
    CGFloat r = 0, g = 0, b = 0, al = 0;
    if (![c getRed:&r green:&g blue:&b alpha:&al]) return;
    // 2.10.42：浅色外观下取到纯黑不记：那是取色点落到网页区（Reynard 网页后面垫着一块纯黑 UIView，网页本身截不到），
    // 多半发生在切讯飞前后 Done 栏还没回位时。记下来以后每次弹键盘，动画期间圆角两边就是两块黑
    if (!dark && r + g + b < 0.09) return;
    if (CFAbsoluteTimeGetCurrent() - gModeSwitchAt < 1.2 || KKExtKBNow()) return;   // 刚换过输入法不记（Done 栏等可能还没回位）
    UIColor *old = KKGoodHC(dark);
    CGFloat r0 = -1, g0 = -1, b0 = -1, a0 = 0;
    if (old) [old getRed:&r0 green:&g0 blue:&b0 alpha:&a0];
    if (dark) gGoodHCD = c; else gGoodHCL = c;
    if (fabs(r - r0) + fabs(g - g0) + fabs(b - b0) > 0.01)
        [NSUserDefaults.standardUserDefaults setObject:@[@(r), @(g), @(b)] forKey:dark ? @"KKHostColorD" : @"KKHostColorL"];
}
static void KKRetryHC(void) {
    static CFAbsoluteTime last;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - last < 0.3) return;
    last = now;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gPrefsGen++;
        for (UIView *v in gBackdrops.allObjects) [v setNeedsLayout];
    });
}
// 进入「先用记住的颜色」的一段时间，到点重新取色
static void KKSettle(double secs) {
    gSettleUntil = CFAbsoluteTimeGetCurrent() + secs;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((secs + 0.05) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (CFAbsoluteTimeGetCurrent() < gSettleUntil) return;
        gPrefsGen++;
        for (UIView *v in gBackdrops.allObjects) [v setNeedsLayout];
    });
}
// 2.10.93：长按地球弹出的输入法列表（UIInputSwitcherView）里也有 UIKBInputBackdropView，被当成键盘背景铺了方案底色（IMG_3572）
static BOOL KKInSwitcherMenu(UIView *v) {
    Class sw = objc_getClass("UIInputSwitcherView");
    for (UIView *p = v.superview; p; p = p.superview) {
        if (sw && [p isKindOfClass:sw]) return YES;
        NSString *n = NSStringFromClass(p.class);
        if ([n containsString:@"Switcher"] || [n containsString:@"KeyboardMenu"]) return YES;
    }
    return NO;
}
// 2.10.96 一次性诊断：九宫格左侧标点滚动列表是什么视图（要给它铺图）。开着图片多彩方案（≥8）时，
// 键盘窗口里找到「窄而高」的滚动视图就把类名链和格子类名放进剪贴板，每次 App 启动只做一次
static void KKDiagLeftList(UIView *anyInKB) {
    static BOOL done; if (done) return;
    if ([KKP(@"LetterScheme") integerValue] < 8) return;
    UIWindow *w = anyInKB.window; if (!w) return;
    CGFloat W = w.bounds.size.width;
    NSMutableString *o = [NSMutableString stringWithString:@"KeyKit诊断 左侧列表\n"];
    NSMutableArray *q = [NSMutableArray arrayWithObject:w]; BOOL found = NO;
    while (q.count) {
        UIView *v = q.firstObject; [q removeObjectAtIndex:0];
        if ([v isKindOfClass:UIScrollView.class] && v.bounds.size.height > 90) {
            CGRect f = [v convertRect:v.bounds toView:w];
            if (f.size.width < W * 0.3) {
                found = YES;
                NSMutableString *chain = [NSMutableString string];
                UIView *p = v; for (int i = 0; i < 6 && p; i++, p = p.superview) [chain appendFormat:@"%@%@", i ? @" < " : @"", NSStringFromClass(p.class)];
                [o appendFormat:@"%@ %@\n", chain, NSStringFromCGRect(f)];
                NSMutableSet *cells = [NSMutableSet set];
                for (UIView *c in v.subviews) { [cells addObject:NSStringFromClass(c.class)]; for (UIView *c2 in c.subviews) [cells addObject:[@"  " stringByAppendingString:NSStringFromClass(c2.class)]]; }
                [o appendFormat:@"  子视图: %@\n", [cells.allObjects componentsJoinedByString:@", "]];
            }
        }
        [q addObjectsFromArray:v.subviews];
    }
    if (!found) return;
    done = YES;
    dispatch_async(dispatch_get_main_queue(), ^{ UIPasteboard.generalPasteboard.string = o; });
}
static void KKLayoutBackdrop(UIView *bdv) {
    UIView *panel = objc_getAssociatedObject(bdv, kKKPanelKey);
    if (bdv.window) { UIView *bv = bdv; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ @try { KKDiagLeftList(bv); } @catch (NSException *e) {} }); }
    if (KKInSwitcherMenu(bdv)) {
        if (panel) { [panel removeFromSuperview]; objc_setAssociatedObject(bdv, kKKPanelKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        for (UIView *v in bdv.subviews) if (v.alpha != 1) v.alpha = 1;
        return;
    }
    // 2.9.66：每块背景一开始就登记。候选栏宿主级系统背景（0,476 390x77）以前总在下面提前返回、从没进 gBackdrops，
    // 冷启动它先排版（那时面板还没铺上来 → 不藏），之后主键盘想顺手藏它也找不到 → 一直不透明、方方正正盖住圆角（diag 证实 a=1）
    if (!gBackdrops) gBackdrops = [NSHashTable weakObjectsHashTable];
    [gBackdrops addObject:bdv];
    if (KKInCandidateBackdrop(bdv)) {
        if (panel) { [panel removeFromSuperview]; objc_setAssociatedObject(bdv, kKKPanelKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        // 2.9.62：候选行右边展开箭头那一格自带一块系统灰底（方的，盖住右上圆角）：面板铺到候选栏顶时藏掉；整页候选（很高）照旧
        CGFloat al = (KKOn() && gPanelUp > 0 && (gStyle26 || gPicTheme || KKB(@"Glass")) && !KKExtKBNow() && bdv.bounds.size.height < 120 && bdv.bounds.size.width < 150) ? 0 : 1;
        for (UIView *v in bdv.subviews) if (v.alpha != al) v.alpha = al;
        return;
    }
    BOOL inAssist = KKInAssist(bdv);
    // 2.9.25：候选栏的系统背景（和候选栏同位置、同高，但挂在宿主下不在候选栏里）：不再单独铺一块直角面板，
    // 键盘面板已经铺到候选栏顶了；它自己的系统底也藏掉，只剩一层
    if (!inAssist && bdv.window) {
        UIView *av2 = gAV;
        if (av2.window == bdv.window && av2.bounds.size.height > 20) {
            CGRect a = [av2 convertRect:av2.bounds toView:nil], m = [bdv convertRect:bdv.bounds toView:nil];
            // 2.9.43：从第三方键盘切回来时这块背景还留着上一个键盘的高度（顶比候选栏高、底对齐）：同样藏掉，不然候选栏上方多一条灰带
            BOOL sameBottom = fabs(CGRectGetMaxY(a) - CGRectGetMaxY(m)) < 1.5 && m.origin.y <= a.origin.y + 1.5 && m.size.height < 400;
            // 2.9.62：冷启动 / 切回 App 时候选栏还没排好（底边暂时和键盘底对齐），主键盘背景被误当成候选栏的残留背景 → 面板撤掉、
            // 露出系统直角灰底（弹出全程直角）。包着按键的主键盘背景永远不算；残留带也不会比候选栏高出 150pt 以上
            if (sameBottom) {
                UIKeyboardLayoutStar *ls0 = gStar;
                if (m.size.height > a.size.height + 150) sameBottom = NO;
                else if (ls0.window == bdv.window) { CGRect sr = [ls0 convertRect:ls0.bounds toView:nil]; if (sr.size.height > 100 && m.origin.y <= sr.origin.y + 1 && CGRectGetMaxY(m) >= CGRectGetMaxY(sr) - 1) sameBottom = NO; }
            }
            if ((fabs(a.origin.y - m.origin.y) < 1.5 && fabs(a.size.height - m.size.height) < 1.5) || sameBottom) {
                KKTL([NSString stringWithFormat:@"当候选底 bd%@ av%@ sb%d up%.0f", NSStringFromCGRect(m), NSStringFromCGRect(a), sameBottom, gPanelUp]);
                if (panel) { [panel removeFromSuperview]; objc_setAssociatedObject(bdv, kKKPanelKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
                CGFloat al = (gPanelUp > 0 && KKOn()) ? 0 : 1;
                for (UIView *v in bdv.subviews) if (v.alpha != al) v.alpha = al;
                return;
            }
        }
    }
    if (inAssist && (gStyle26 || gPicTheme)) {   // 候选栏有我们自己的底（KKAssistBackground），这里不再画
        if (panel) { [panel removeFromSuperview]; objc_setAssociatedObject(bdv, kKKPanelKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); for (UIView *v in bdv.subviews) v.alpha = 1; }
        for (UIView *v in bdv.subviews) if (v.tag == 0x6B6B) v.hidden = YES;   // 2.9.71：圆角外色条也藏（切讯飞时它露在讯飞圆角外，左右上角各一块黑）
        return;
    }
    // 2.9.16：切到第三方键盘的那一刻缓存（0.25s）还没更新，会先按系统键盘画一下白色圆角面板 / 宿主底色再撤掉（弹出时闪一块白底）。
    // 这里每次现查，顺便刷新缓存
    BOOL ext = KKExtKBNow();
    if (ext != gExtKB) { gPrefsGen++; if (!ext) KKSettle(0.45); dispatch_async(dispatch_get_main_queue(), ^{ for (UIView *d in gDocks.allObjects) [d setNeedsLayout]; [gAV setNeedsLayout]; }); }
    gExtKB = ext; gExtKBAt = CFAbsoluteTimeGetCurrent();
    if (!inAssist) KKLayoutInKB(bdv, ext);
    BOOL glass = KKOn() && !ext && (KKB(@"Glass") || gStyle26 || gPicTheme);
    BOOL dark = bdv.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    UIColor *bg = (KKOn() && !ext && KKB(@"ColorsEnabled")) ? KKHexColor(KKS(dark ? @"KbBgD" : @"KbBgL")) : nil;
    if (!glass && !bg) {
        KKTL([NSString stringWithFormat:@"不画 on%d ext%d", KKOn(), ext]);
        if (panel) { [panel removeFromSuperview]; objc_setAssociatedObject(bdv, kKKPanelKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); for (UIView *v in bdv.subviews) v.alpha = 1; }
        for (UIView *v in bdv.subviews) if (v.tag == 0x6B6B) v.hidden = YES;   // 2.9.71：圆角外色条也藏（切讯飞时它露在讯飞圆角外，左右上角各一块黑）
        objc_setAssociatedObject(bdv, kKKBDStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        KKRestoreSystemViews();   // 关掉外观：改过的圆角、宿主底色都还原
        UIView *mv = gMaskView;   // 2.9.16：顶部圆角遮罩也撤掉
        if (mv && [[mv.layer.mask valueForKey:@"kkMask"] boolValue]) mv.layer.mask = nil;
        gMaskView = nil;
        return;
    }
    bdv.clipsToBounds = NO;
    if (!panel) {
        panel = [UIView new];
        panel.userInteractionEnabled = NO;
        panel.clipsToBounds = YES;
        panel.layer.cornerCurve = kCACornerCurveContinuous;
        UIVisualEffectView *ev = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
        ev.tag = 1; ev.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [panel addSubview:ev];
        UIView *tint = [UIView new];
        tint.tag = 2; tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [panel addSubview:tint];
        objc_setAssociatedObject(bdv, kKKPanelKey, panel, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (panel.superview != bdv) [bdv addSubview:panel];
    if (!gBackdrops) gBackdrops = [NSHashTable weakObjectsHashTable];
    [gBackdrops addObject:bdv];
    for (UIView *v in bdv.subviews) if (v != panel && v.tag != 0x6B6B) v.alpha = 0;   // 藏起系统背景
    [bdv bringSubviewToFront:panel];
    CGRect b = bdv.bounds;
    UIView *ev = [panel viewWithTag:1], *tint = [panel viewWithTag:2];
    ev.hidden = !glass;
    if (!glass) {
        panel.frame = b; panel.layer.cornerRadius = 0;
        ev.frame = panel.bounds; tint.frame = panel.bounds;
        tint.backgroundColor = bg;
        return;
    }
    // 整块圆角玻璃：上方有工具栏 / 候选栏 / App 的附件栏时顶部直角接上去，底部贴屏幕边
    UIView *host = KKHostOf(bdv);
    BOOL round = KKTopRound() && !inAssist;   // 候选栏里的面板不切圆角（候选栏本身已切）
    CGRect mine = bdv.window ? [bdv convertRect:bdv.bounds toView:nil] : CGRectZero;
    BOOL tbOn = gToolbarShowing && !gToolbarHidden;
    KKBDState *st = objc_getAssociatedObject(bdv, kKKBDStateKey);
    // 候选栏（工具栏共用的那一行）在不在键盘面板正上方：直接看它的位置
    // 2.9.46：切换键盘后系统换了一个新的候选栏视图、gAV 还指着旧的（不在窗口里）：在宿主里找现在的那个
    if (host && !(gAV.window)) {
        static Class tav; if (!tav) tav = objc_getClass("TUISystemInputAssistantView");
        NSMutableArray *q = [host.subviews mutableCopy]; NSUInteger qi = 0;
        while (tav && qi < q.count && qi < 80) { UIView *x = q[qi++]; if ([x isKindOfClass:tav] && x.window) { gAV = x; break; } [q addObjectsFromArray:x.subviews]; }
    }
    UIView *av = gAV;
    BOOL avOK = av && av.window && av.window == bdv.window && !av.hidden && av.bounds.size.height > 20 && ![bdv isDescendantOfView:av];   // 2.9.55：候选栏淡入时（alpha 还小）也算，冷启动直接圆角
    CGRect avf = avOK ? [av convertRect:av.bounds toView:nil] : CGRectZero;
    BOOL fresh = st && st.gen == gPrefsGen && st.dark == dark && st.tb == tbOn && fabs(st.top - mine.origin.y) < 0.5 &&
                 CGSizeEqualToSize(st.size, b.size) && CGRectEqualToRect(st.kb, gKBFrame) &&
                 fabs(st.avTop - avf.origin.y) < 0.5 && fabs(st.avH - avf.size.height) < 0.5;
    if (!fresh) {
        // 位置 / 大小 / 设置变了才重新判断（BFS + 取色只在这里做）
        if (!st) { st = [KKBDState new]; objc_setAssociatedObject(bdv, kKKBDStateKey, st, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        st.gen = gPrefsGen; st.dark = dark; st.tb = tbOn; st.top = mine.origin.y; st.size = b.size; st.kb = gKBFrame;
        st.avTop = avf.origin.y; st.avH = avf.size.height;
        BOOL appAcc = NO;
        st.accTop = CGFLOAT_MAX;
        // 候选栏贴在面板上方（或和面板上沿重叠）：面板顶部直角接上，圆角交给候选栏
        if (avOK && CGRectGetMaxY(avf) > mine.origin.y - 3 && avf.origin.y < mine.origin.y - 3) appAcc = YES;
        // 在键盘窗口里找：有没有别的条（App 的附件栏）正好贴在键盘顶上
        UIView *accV = nil;
        if (host && bdv.window) {
            CGFloat top = avOK ? MIN(avf.origin.y, mine.origin.y) : mine.origin.y;   // 2.9.35：面板铺到候选栏顶时按候选栏顶找
            NSMutableArray *q = [host.subviews mutableCopy];
            NSUInteger i = 0;
            while (i < q.count && i < 200) {
                UIView *v = q[i++];
                if (v.hidden || v.alpha < 0.05 || [v isDescendantOfView:bdv]) continue;
                { static Class tav2; if (!tav2) tav2 = objc_getClass("TUISystemInputAssistantView"); if (tav2 && [v isKindOfClass:tav2]) continue; }   // 2.9.46：系统候选栏不是 App 的附件栏
                // 2.9.48：信息等 App 的输入栏画在 App 自己的窗口里，键盘窗口里只是个透明占位：不算附件栏
                { static Class rph; if (!rph) rph = objc_getClass("_UIRemoteKeyboardPlaceholderView"); if (rph && [v isKindOfClass:rph]) continue; }
                // 2.9.53：候选栏自己的系统背景（和候选栏一样大、挂在宿主下）也不是 App 的附件栏（冷启动候选栏还没显示时被当成附件栏 → 直角）
                { static Class ibd; if (!ibd) ibd = objc_getClass("UIKBInputBackdropView"); if (ibd && [v isKindOfClass:ibd]) continue; }
                if (![bdv isDescendantOfView:v]) {
                    CGRect f = [v convertRect:v.bounds toView:nil];
                    if (f.size.height > 20 && f.size.width > 100 && fabs(CGRectGetMaxY(f) - top) < 3) { appAcc = YES; st.accTop = f.origin.y; accV = v; break; }
                }
                [q addObjectsFromArray:v.subviews];   // 附件栏常包在一个大容器里，要往里找
            }
        }
        // 再用系统给的键盘整体位置兜底：键盘整体顶边比这块面板高，说明上面还有别的条（候选栏等）
        if (!appAcc && !CGRectIsEmpty(gKBFrame) && bdv.window) {
            if (gKBFrame.origin.y < mine.origin.y - 3 && !tbOn) appAcc = YES;
            if (KKEmbedMode() && avOK && gKBFrame.origin.y < mine.origin.y - 3) appAcc = YES;   // 2.9.42：候选栏不在位（切换键盘中、gKBFrame 还是上一个键盘的）不算
        }
        st.appAcc = appAcc;
        // 圆角模式：取键盘最上沿左角正后方 App 的颜色，铺到宿主上
        st.hostColor = nil;
        BOOL settling = round && bdv.window && (CFAbsoluteTimeGetCurrent() < gSettleUntil || gKBAnimating) && KKGoodHC(dark);   // 2.9.70：动画期间也用记住的
        if (settling) st.hostColor = KKGoodHC(dark);   // 2.9.62：刚弹出 / 刚切回 / 刚换输入法：App 的栏还没到位，先用这个 App 上次取对的颜色，稳了再取
        else if (round && bdv.window) {
            BOOL sampled = NO;
            CGFloat kbTop = CGRectIsEmpty(gKBFrame) ? mine.origin.y : MIN(gKBFrame.origin.y, mine.origin.y);
            // 2.9.35：上面贴着 App 的附件栏（网页的「完成」栏等）：圆角后面用这条栏的颜色，不透出后面的网页（黑白来回变）
            if (accV) st.hostColor = KKPixelOf(accV, CGPointMake(4, MAX(0, accV.bounds.size.height - 3)));
            // 2.9.49：App 自己画在键盘后面的栏（信息输入栏 + App 图标行、网页「完成」栏）：在 App 的窗口里取面板顶上 2pt 那一点
            if (!st.hostColor) {
                CGFloat pt = avOK ? MIN(avf.origin.y, mine.origin.y) : mine.origin.y;
                CGPoint sp = CGPointMake(CGRectGetMinX(mine) + 6, pt - 2);
                NSArray *ws = [UIApplication.sharedApplication.windows sortedArrayUsingComparator:^NSComparisonResult(UIWindow *a, UIWindow *b) { return a.windowLevel > b.windowLevel ? NSOrderedAscending : (a.windowLevel < b.windowLevel ? NSOrderedDescending : NSOrderedSame); }];
                for (UIWindow *w in ws) {
                    if (w == bdv.window || w.hidden || w.alpha < 0.05) continue;
                    // 2.9.58：信息的输入栏 / App 图标行在 UITextEffectsWindow 里，不能跳过；取不到（透明）就往下一层窗口找
                    CGPoint lp = [w convertPoint:sp fromWindow:nil];
                    if (!CGRectContainsPoint(w.bounds, lp)) continue;
                    st.hostColor = KKPixelOf(w, lp);
                    if (st.hostColor) break;
                }
            }
            // 2.9.40：网页「完成」栏不一定在宿主里（BFS 找不到）：键盘整体顶边比面板高，就直接取键盘窗口里面板顶上 2pt 那一点画出来的颜色
            if (!st.hostColor && !CGRectIsEmpty(gKBFrame)) {
                CGFloat topEdge = avOK ? MIN(avf.origin.y, mine.origin.y) : mine.origin.y;
                if (gKBFrame.origin.y < topEdge - 3) st.hostColor = KKPixelOf(bdv.window, [bdv.window convertPoint:CGPointMake(CGRectGetMinX(mine) + 6, topEdge - 2) fromWindow:nil]);
            }
            sampled = st.hostColor != nil;
            // 2.9.70：只在键盘停稳、App 的栏都到位后记（Reynard 的完成栏比键盘晚到，弹出时取到的是后面网页的深色，记下来下次滑动时圆角旁就是黑的）
            if (sampled && !gKBAnimating && CFAbsoluteTimeGetCurrent() >= gSettleUntil) KKSetGoodHC(st.hostColor, dark);
            else if (KKGoodHC(dark)) { st.hostColor = KKGoodHC(dark); KKRetryHC(); }   // 2.9.62：取不到不再直接用白底，先用记住的，过一会儿再取
            if (!st.hostColor) st.hostColor = KKSampleBehind(CGPointMake(CGRectGetMinX(mine) + 6, kbTop + 6), bdv.traitCollection);
            if (!st.hostColor) { st.hostColor = [UIColor.systemBackgroundColor resolvedColorWithTraitCollection:bdv.traitCollection]; KKRetryHC(); }
            (void)sampled;
        }
    }
    BOOL joined = (tbOn && avOK) || st.appAcc;   // 2.9.42：切换键盘时候选栏（工具栏在里面）还没到位：面板自己切圆角，不先显示直角
    if (gDebug) gDiagBD = [NSString stringWithFormat:@"面板顶%.0f 键盘顶%.0f 宿主%d 接上%d 圆角%d", mine.origin.y, gKBFrame.origin.y, host != nil, joined, round];
    // iOS 26 风格、上面没有别的行：面板顶边往上抬 10pt，最外侧按键不会戳出圆角
    // 2.9.18：一层背景。候选栏 / 工具栏那一行就贴在面板正上方时，面板直接往上铺到它的顶边，候选栏自己不再有底；
    // 圆角只切在这一层的顶上（不再分别切候选栏、面板，也不再在宿主上加遮罩）
    CGFloat up = 0;
    BOOL mainKB = NO;
    {
        UIView *av2 = gAV;
        // 候选展开成整页时候选栏盖在按键上（很高）：面板同样铺到它的顶，整页候选下面还是这一层，不会再出现第二道圆角
        if (!inAssist && !ext && bdv.window && av2 && av2.window && !av2.hidden && av2.bounds.size.height > 20 && ![bdv isDescendantOfView:av2]) {
            CGRect a2 = [av2 convertRect:av2.bounds toView:nil];
            if (CGRectGetMaxY(a2) > mine.origin.y - 8 && a2.origin.y < mine.origin.y && mine.origin.y - a2.origin.y < 600) up = mine.origin.y - a2.origin.y;
        }
        if (up > 0) {
            // 面板要画到键盘视图外面：沿途裁剪的容器放开
            for (UIView *a = bdv; a && a != host && ![a isKindOfClass:UIWindow.class]; a = a.superview) if (a.clipsToBounds) a.clipsToBounds = NO;
        }
        // 2.9.26：gPanelUp 只由「包着按键的那块」主键盘背景来写。以前每块背景（信息里输入栏等别的 backdrop）都会写，
        // 最后一个写成 0，候选栏就又自己铺了一块直角底（信息里直角、候选栏颜色和键盘不一样）
        mainKB = NO;
        {
            UIKeyboardLayoutStar *ls = gStar;
            if (ls.window && ls.window == bdv.window) {
                CGRect sr = [ls convertRect:ls.bounds toView:nil];
                mainKB = mine.origin.y <= sr.origin.y + 1 && CGRectGetMaxY(mine) >= CGRectGetMaxY(sr) - 1 && mine.size.height > 120;
            } else mainKB = mine.size.height > 120;
        }
        // 2.9.60：候选栏自己的系统背景（宿主下、和候选栏同位同高）在冷启动时比主键盘先排版，那时 gPanelUp 还是 0 → 留着不透明、
        // 方方正正盖在面板的圆角上（diag：UIKBInputBackdropView 0,491 390x62 没藏）。主键盘每次排版都顺手把它藏 / 显
        if (mainKB && av2 && av2.window == bdv.window) {
            CGRect a = [av2 convertRect:av2.bounds toView:nil];
            CGFloat al = (up > 0 && KKOn()) ? 0 : 1;
            for (UIView *b in gBackdrops.allObjects) {
                if (b == bdv || b.window != bdv.window || KKInAssist(b)) continue;
                CGRect m = [b convertRect:b.bounds toView:nil];
                BOOL sameBottom = fabs(CGRectGetMaxY(a) - CGRectGetMaxY(m)) < 1.5 && m.origin.y <= a.origin.y + 1.5 && m.size.height < 400;
                if ((fabs(a.origin.y - m.origin.y) < 1.5 && fabs(a.size.height - m.size.height) < 1.5) || sameBottom)
                    for (UIView *v in b.subviews) if (v.alpha != al) v.alpha = al;
            }
        }
        if (mainKB && fabs(gPanelUp - up) > 0.5) { gPanelUp = up; UIView *av3 = gAV; dispatch_async(dispatch_get_main_queue(), ^{ [av3 setNeedsLayout]; for (UIView *b in gBackdrops.allObjects) [b setNeedsLayout]; }); }
        if (!mainKB) up = 0;
    }
    // 上抬 10pt 只在键盘上面什么都没有时（上面有网页 Done 栏等就不抬，否则圆角会顶进 Done 栏里）
    BOOL somethingAbove = !CGRectIsEmpty(gKBFrame) && gKBFrame.origin.y < mine.origin.y - 3;
    CGFloat lift = (up <= 0 && !joined && !somethingAbove && round && gStyle26 && !inAssist) ? 10 : 0;
    if (up > 0) panel.frame = CGRectMake(0, -up, b.size.width, b.size.height + up + 40);
    else panel.frame = CGRectMake(0, joined ? -1 : -lift, b.size.width, b.size.height + (joined ? 1 : lift) + 40);   // 铺满屏幕宽
    panel.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    panel.layer.cornerRadius = !round ? 0 : (up > 0 ? KKTopRadius() : (joined ? 0 : KKTopRadius()));   // 2.9.56：用户要回到按上方接栏决定（撤 2.9.54）
    if (mainKB) {   // 2.9.59：冷启动直角排查
        UIView *a3 = gAV;
        KKTL([NSString stringWithFormat:@"主 顶%.0f up%.0f avOK%d 接%d 附%d acc%.0f r%.0f anim%d av%@ a%.2f kb%.0f mask%@ hc%@", mine.origin.y, up, avOK, joined, st.appAcc, st.accTop > 9999 ? -1 : st.accTop, panel.layer.cornerRadius, gKBAnimating, a3 ? NSStringFromCGRect(a3.window ? [a3 convertRect:a3.bounds toView:nil] : a3.frame) : @"nil", a3.alpha, gKBFrame.origin.y, gMaskView ? NSStringFromClass(gMaskView.class) : @"-", st.hostColor ? @"有" : @"无"]);
        gDiagBD = [NSString stringWithFormat:@"面板顶%.0f up%.0f avOK%d 接上%d 附件%d accTop%.0f 圆角%d ext%d tb%d gAV%@ win%d hid%d a%.2f %@ 键盘顶%.0f", mine.origin.y, up, avOK, joined, st.appAcc, st.accTop > 9999 ? -1 : st.accTop, round, ext, tbOn, a3 ? NSStringFromCGRect(a3.window ? [a3 convertRect:a3.bounds toView:nil] : a3.frame) : @"nil", a3.window != nil, a3.hidden, a3.alpha, NSStringFromClass(bdv.window.class), gKBFrame.origin.y];
    }
    if (!round && !inAssist) {
        // 直角：一路往上把祖先视图的圆角去掉（有的系统容器自带圆角，角上会漏出黑底）；原值记下，关掉时还原
        NSMutableString *rd = gDebug ? [NSMutableString string] : nil;
        for (UIView *a = bdv; a && ![a isKindOfClass:UIWindow.class]; a = a.superview)
            if (a.layer.cornerRadius > 0.5) { [rd appendFormat:@"%@=%.0f ", NSStringFromClass(a.class), a.layer.cornerRadius]; KKSaveRadius(a); a.layer.cornerRadius = 0; }
        // 候选栏自己的背景也查一下
        UIView *av = gAV;
        for (UIView *a = av; a && ![a isKindOfClass:UIWindow.class]; a = a.superview)
            if (a.layer.cornerRadius > 0.5) { [rd appendFormat:@"%@=%.0f ", NSStringFromClass(a.class), a.layer.cornerRadius]; KKSaveRadius(a); a.layer.cornerRadius = 0; }
        for (UIView *c in av.subviews) if (c.layer.cornerRadius > 0.5 && c.bounds.size.width > 200) { [rd appendFormat:@"%@=%.0f ", NSStringFromClass(c.class), c.layer.cornerRadius]; KKSaveRadius(c); c.layer.cornerRadius = 0; }
        if (rd.length) gDiagRound = rd;
    }
    // 键盘背后那层宿主默认是黑的，系统某些圆角/缝隙会漏出来：直角铺键盘同色，圆角铺 App 后面的颜色
    // 2.9.12：顶部圆角统一切在宿主上：从「最上面那一块」（App 栏 / 候选栏 / 工具栏 / 面板，谁在最上谁算）的顶边开始切一个圆角遮罩，
    // 以前面板、候选栏各自切圆角，信息这类 App 里谁在最上判断不一致，就出现一会儿直角一会儿圆角
    // 2.9.14：遮罩切在「包得住最上面那一条」的最近祖先上（网页「完成」栏等不一定在 InputSetHostView 里）；
    // 最上沿也参考系统给的键盘整体顶边 gKBFrame（含 App 附件栏）
    if (!inAssist && mainKB) {   // 2.9.26：遮罩也只由主键盘背景管（别的背景会把它清掉）
        UIView *tgt = nil; CGFloat topW = mine.origin.y;
        // 2.9.20：面板自己铺到候选栏顶（up>0）时由面板切圆角；没铺上去、上面又接着别的条（信息里的输入栏这类）时，
        // 还是像 2.9.12 那样在宿主上切遮罩（2.9.18 全关掉后信息里变直角）
        if (round && joined && up <= 0 && bdv.window) {
            if (st.accTop < topW) topW = st.accTop;
            if (avOK && CGRectGetMaxY(avf) > mine.origin.y - 8 && avf.origin.y < topW) topW = avf.origin.y;
            if (host) { CGRect hw = [host convertRect:host.bounds toView:nil]; if (hw.origin.y <= topW + 1) tgt = host; }
            if (!tgt) for (UIView *a = host ?: bdv.superview; a && ![a isKindOfClass:UIWindow.class]; a = a.superview) {
                CGRect aw = [a convertRect:a.bounds toView:nil];
                if (aw.origin.y > topW + 1 || aw.size.width < mine.size.width - 2) continue;
                CALayer *m = a.layer.mask;
                if (m && ![[m valueForKey:@"kkMask"] boolValue]) continue;   // 系统自己的遮罩不动
                tgt = a; break;
            }
        }
        UIView *old = gMaskView;
        if (old && old != tgt && [[old.layer.mask valueForKey:@"kkMask"] boolValue]) old.layer.mask = nil;
        gMaskView = tgt;
        if (tgt) {
            CAShapeLayer *mk = [tgt.layer.mask isKindOfClass:CAShapeLayer.class] ? (CAShapeLayer *)tgt.layer.mask : nil;
            if (!mk) { mk = [CAShapeLayer layer]; [mk setValue:@YES forKey:@"kkMask"]; tgt.layer.mask = mk; }
            CGRect hb = tgt.bounds;
            CGFloat topH = [tgt convertPoint:CGPointMake(0, topW) fromView:nil].y - hb.origin.y;
            mk.frame = hb;
            CGRect r = CGRectMake(-200, topH, hb.size.width + 400, hb.size.height - topH + 400);
            UIBezierPath *bp = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, topH, hb.size.width, hb.size.height - topH + 400) byRoundingCorners:UIRectCornerTopLeft | UIRectCornerTopRight cornerRadii:CGSizeMake(KKTopRadius(), KKTopRadius())];
            (void)r;
            mk.path = bp.CGPath;
        }
    }
    // 2.9.17：圆角时宿主不再铺 App 底色（弹出时会先冒一块），改成透明，圆角外面直接透出 App
    // 2.9.19：透明会露出系统后面的黑底（圆角外两块黑），还是铺 App 后面的颜色；弹出动画期间不铺（2.9.16）
    UIColor *hc = round ? st.hostColor : KKSquareHostColor();
    // 2.9.67：圆角外两块用一条跟着面板走的色条垫在面板后面（挂在背景视图里，弹出动画时和键盘一起滑上来）。
    // 以前只靠宿主底色，动画期间不铺（怕先冒一块），圆角旁先透出 App 后面的白底、停下后才变成上方颜色
    {
        static const void *kStrip = &kStrip;
        UIView *strip = objc_getAssociatedObject(bdv, kStrip);
        BOOL want = round && hc && mainKB && !inAssist && panel.layer.cornerRadius > 0.5;
        if (want) {
            if (!strip) { strip = [UIView new]; strip.tag = 0x6B6B; strip.userInteractionEnabled = NO; objc_setAssociatedObject(bdv, kStrip, strip, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            if (strip.superview != bdv) [bdv insertSubview:strip belowSubview:panel];
            else if ([bdv.subviews indexOfObject:strip] > [bdv.subviews indexOfObject:panel]) [bdv insertSubview:strip belowSubview:panel];
            CGRect sf = CGRectMake(0, panel.frame.origin.y, b.size.width, panel.layer.cornerRadius + 2);
            if (!CGRectEqualToRect(strip.frame, sf)) strip.frame = sf;
            if (strip.backgroundColor != hc) strip.backgroundColor = hc;
            strip.alpha = 1; strip.hidden = NO;
        } else if (strip) strip.hidden = YES;
    }
    // 2.9.16：键盘弹出动画期间宿主不铺底色——宿主在终点位置不动、内容从下面滑上来，铺了底色就会先冒出一块（圆角）白底
    // 2.9.48：不再给整个宿主上色（宿主顶上可能是信息输入栏的透明占位，上色就把 App 画的输入栏盖掉了），
    // 改成宿主最底层垫一块色，只从面板顶（含候选栏）往下
    if (host && !inAssist) {
        id ob = objc_getAssociatedObject(host, kKKOrigBg);
        if (ob) { host.backgroundColor = [ob isKindOfClass:UIColor.class] ? ob : nil; objc_setAssociatedObject(host, kKKOrigBg, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        static const void *kFill = &kFill;
        UIView *fill = objc_getAssociatedObject(host, kFill);
        // 2.10.44：宿主自己在动画（整块从下面滑上来，诊断见 Reynard：宿主 0,800→476 带动画）时也铺：垫色跟着宿主一起走，不会先冒一块；
        // 不铺的话工具栏那一行（候选栏背景是隐藏的）在动画期间是透明的，透出 Reynard 网页后面那块纯黑 → 圆角两边和上面一片黑
        BOOL hostAnim = NO;   // 2.10.45：宿主或它的任一祖先（容器 / 窗口，首次弹出时可能是整个窗口在滑）在动画
        for (UIView *a = host; a && !hostAnim; a = a.superview) {
            if (a.layer.animationKeys.count > 0) hostAnim = YES;
            else if (a.layer.presentationLayer && fabs(((CALayer *)a.layer.presentationLayer).position.y - a.layer.position.y) > 0.5) hostAnim = YES;
            if ([a isKindOfClass:UIWindow.class]) break;
        }
        BOOL want = hc && (!(gKBAnimating && round) || hostAnim) && !KKExtKBNow();
        if (want) {
            if (!fill) { fill = [UIView new]; fill.userInteractionEnabled = NO; objc_setAssociatedObject(host, kFill, fill, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            if (!gHostFills) gHostFills = [NSHashTable weakObjectsHashTable];
            [gHostFills addObject:fill];
            gHostFill = fill;
            if (fill.superview != host || host.subviews.firstObject != fill) [host insertSubview:fill atIndex:0];
            CGFloat y0 = [host convertPoint:CGPointMake(0, mine.origin.y - up) fromView:nil].y;
            CGRect ff = CGRectMake(0, MAX(0, y0), host.bounds.size.width, MAX(0, host.bounds.size.height - MAX(0, y0)));
            if (!CGRectEqualToRect(fill.frame, ff)) fill.frame = ff;
            if (fill.backgroundColor != hc) fill.backgroundColor = hc;
            fill.hidden = NO;
        } else if (fill) fill.hidden = YES;
    }
    ev.frame = panel.bounds; tint.frame = panel.bounds;
    KKStyleGlassTint(tint, bdv.traitCollection);
    // 图片主题：量出图片铺的区域（候选栏顶 → 屏幕底）和按键区域，面板铺上对应那部分图
    if (gPicTheme && bdv.window) {
        CGRect pw = [panel convertRect:panel.bounds toView:nil];
        CGFloat top = pw.origin.y;
        // 2.9.11：只要候选栏 / 工具栏那一行就在面板正上方，图片区域就从它的顶边开始（以前要求同一窗口 + 判成「接上」，
        // 判不中时工具栏那一行落在图片区域外，只能拉伸图片边缘 → 一条竖纹、和下面分成两块）
        UIView *av2 = gAV;
        if (av2 && av2.window && !av2.hidden && av2.bounds.size.height > 20 && !KKAVTall(av2) && ![bdv isDescendantOfView:av2]) {
            CGRect a2 = [av2 convertRect:av2.bounds toView:nil];
            if (CGRectGetMaxY(a2) > pw.origin.y - 8 && a2.origin.y < pw.origin.y) top = MIN(top, a2.origin.y);
        }
        if (gPicAboveTop < top && fabs(gPicAboveFor - mine.origin.y) < 1 && top - gPicAboveTop < 150) top = gPicAboveTop;
        gPicPanel = panel;
        CGRect U = CGRectMake(pw.origin.x, top, pw.size.width, MAX(CGRectGetMaxY(pw) - 40 - top, 1));
        CGRect oldU = gPicU;
        KKPicSetGeometry(U, mine);
        if (!CGRectEqualToRect(oldU, U)) [gAV setNeedsLayout];
    }
    KKPicApply(panel);
}

%hook UIKBInputBackdropView
- (void)layoutSubviews {
    %orig;
    KKLayoutBackdrop((UIView *)self);
}
%end
%end

#pragma mark - 初始化

static NSString *gEmbedSig;
// 2.9.8：底栏位置 / 底栏开关 / 横屏显示 也会改键盘高度，变了也要 reload
static NSString *KKEmbedSig(void) { return [NSString stringWithFormat:@"%@|%@|%@|%@|%@|%@|%@", KKP(@"ToolbarPos"), KKP(@"ToolbarEnabled"), KKP(@"ToolbarRows"), KKP(@"Enabled"), KKP(@"DockOffset"), KKP(@"DockEnabled"), KKP(@"DockLandscape")]; }
static void KKPrefsChanged(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef ui) {
    NSString *oldLook = gLookSig;
    BOOL fromNotify = (n != NULL);
    KKLoadPrefs();   // 里面 gPrefsGen 加一
    if (![oldLook isEqualToString:gLookSig]) dispatch_async(dispatch_get_main_queue(), ^{
        @try { [[%c(UIKeyboardCache) sharedInstance] purge]; } @catch (NSException *e) {}
        KKRedrawKeyplanes();   // 已经画好的键盘按新外观重画（缓存 key 带外观指纹，不会再拿旧图）
        @try {
            UIKeyboardImpl *impl = [%c(UIKeyboardImpl) activeInstance];
            if ([impl respondsToSelector:@selector(updateLayout)]) ((void (*)(id, SEL))objc_msgSend)(impl, @selector(updateLayout));
            [impl setNeedsLayout];
        } @catch (NSException *e) {}
    });
    dispatch_async(dispatch_get_main_queue(), ^{
        KKRefreshGlyphs();
        for (KKToolbar *t in gToolbars.allObjects) [t setNeedsLayout];
        for (UIView *v in gBackdrops.allObjects) [v setNeedsLayout];
        [gAV setNeedsLayout];
    });
    // 候选栏高度只在「位置/开关/行数」真的变了、而且是设置页发来的通知时才重算；
    // 键盘弹出时的镜像复查绝不 reload，否则键盘会被打断弹不出来
    NSString *sig = KKEmbedSig();
    BOOL changed = gEmbedSig && ![gEmbedSig isEqualToString:sig];
    gEmbedSig = sig;
    if (changed && fromNotify) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIResponder *fr = KKFirstResponder();
        if (fr) [fr reloadInputViews];
    });
}

// App 在后台时可能错过通知：回前台、弹键盘时看镜像文件有没有更新
static void KKReloadIfStale(void) {
    if (gUnsandboxed) return;
    NSDictionary *attr = [[NSFileManager defaultManager] attributesOfItemAtPath:KKPrefsFile() error:nil];
    NSTimeInterval t = [attr.fileModificationDate timeIntervalSince1970];
    if (t > 0 && t != gPrefsMTime) KKPrefsChanged(NULL, NULL, NULL, NULL, NULL);
}

// 键盘在屏幕上时每 0.12 秒看一眼有没有在组字（只在需要时开：嵌入模式，且共用或开了自动收起）
static NSTimer *gIdleTimer;
static void KKStartIdleTimer(void) {
    [gIdleTimer invalidate]; gIdleTimer = nil;
    if (gSB || !KKOn() || !KKEmbedMode() || !KKSharedMode()) return;   // 2.9.24：不再收起候选栏
    gIdleTimer = [NSTimer scheduledTimerWithTimeInterval:0.12 repeats:YES block:^(NSTimer *t) { KKUpdateIdle(); }];
    KKUpdateIdle();
}

static double gDiagForce;
// (gSwitchAt 移到 KKTL 前)
static void KKDiagDump(NSString *bid) {
    // 2.9.9 诊断：在 设置 / SpringBoard 里弹键盘 2 秒后，把配色相关状态写到 /Library/KeyKit/diag.txt（jbroot 下，用 Filza 看）
    BOOL sms = [bid isEqualToString:@"com.apple.MobileSMS"];   // 2.9.47：信息里也写（沙盒写不了文件，放剪贴板）
    static BOOL dumped;   // 2.9.64：信息 / Safari 冷启动第一次弹出，把时间线放剪贴板（每次启动一次）
    BOOL smsDiag = (sms || [bid isEqualToString:@"com.apple.mobilesafari"] || [bid.lowercaseString hasSuffix:@"minh-ton.reynard"] || [bid isEqualToString:@"com.tencent.xin"]) && !dumped && gDiagT0 > 0;   // 2.9.65：启动时换输入法通知先触发、键盘还没弹，不算
    double force = gDiagForce; gDiagForce = 0;
    if (force > 0) smsDiag = YES; else if (smsDiag) dumped = YES;
    if (gUnsandboxed || smsDiag) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((force > 0 ? force : 2.0) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        @try {
            Class r = objc_getClass("UIKBRenderer");
            NSMutableString *d = [NSMutableString stringWithFormat:@"KeyKit %@  %@  %@\n", KKVERSION, bid, [NSDate date]];
            [d appendFormat:@"On=%d Style26=%d PicTheme=%ld PicDark=%d ColorsEnabled=%d LookActive=%d ForceWanted=%d\n", KKOn(), gStyle26, (long)gPicTheme, gPicDark, KKB(@"ColorsEnabled"), KKLookActive(), KKFmtForceWanted()];
            for (NSString *k in @[@"CharBgL", @"CharBgD", @"CharFgL", @"CharFgD", @"FuncBgL", @"FuncBgD", @"FuncFgL", @"FuncFgD", @"KbBgL", @"KbBgD"]) [d appendFormat:@"%@=%@ ", k, KKS(k)];
            [d appendFormat:@"\nRGBFmt=%lld MonoFmt=%lld upgraded=%d coloredKeys=%d detectCalls=%d\n", KKRGBFormat(), gMonoFmt, gDiagUpgraded, gDiagColored, gDiagDetect];
            for (NSString *sel in @[@"_addDetectedColor:", @"detectColorsForNamedColor:", @"forceColorFormat:", @"contentColorFormat", @"detectColorsForGradient:"]) {
                Method m = class_getInstanceMethod(r, NSSelectorFromString(sel));
                [d appendFormat:@"-%@ %@ %s\n", sel, m ? @"有" : @"无", m ? method_getTypeEncoding(m) : ""];
            }
            Method cm = class_getClassMethod(r, NSSelectorFromString(@"imageContextWithSize:scale:colorFormat:opaque:invert:"));
            [d appendFormat:@"+imageContextWithSize… %@ %s\n", cm ? @"有" : @"无", cm ? method_getTypeEncoding(cm) : ""];
            [d appendFormat:@"AppOwnBar=%d SharedBroken=%d AV=%.0f\n", gAppOwnBar, gSharedShrinkBroken, gAV.bounds.size.height];
            // 2.9.23：按键上方模式排查——键盘窗口的视图树（类名 + 窗口坐标），以及系统尺寸相关方法
            {
                Class ki = objc_getClass("UIKeyboardImpl");
                for (NSString *sel in @[@"deviceSpecificPaddingForInterfaceOrientation:inputMode:", @"defaultSizeForInterfaceOrientation:", @"sizeForInterfaceOrientation:", @"keyboardSizeForInterfaceOrientation:", @"sizeForInterfaceOrientation:ignoreInputView:", @"additionalInstanceHeightForInputMode:", @"keyboardHeightForInterfaceOrientation:"])
                    [d appendFormat:@"+UIKeyboardImpl %@ %@\n", sel, class_getClassMethod(ki, NSSelectorFromString(sel)) ? @"有" : @"无"];
                for (NSString *sel in @[@"additionalInstanceHeight", @"_additionalInstanceHeight"])
                    [d appendFormat:@"-UIKeyboardImpl %@ %@\n", sel, class_getInstanceMethod(ki, NSSelectorFromString(sel)) ? @"有" : @"无"];
                @try {
                    UIEdgeInsets e = ((UIEdgeInsets (*)(id, SEL, long long, id))objc_msgSend)(ki, NSSelectorFromString(@"deviceSpecificPaddingForInterfaceOrientation:inputMode:"), 1, nil);
                    [d appendFormat:@"padding(hooked) t%.0f l%.0f b%.0f r%.0f  EmbedH=%.0f KBFrame=%@\n", e.top, e.left, e.bottom, e.right, KKEmbedH(), NSStringFromCGRect(gKBFrame)];
                } @catch (NSException *e2) {}
                UIView *root = gStar.window ?: gAV.window;
                if (!root) for (UIView *b in gBackdrops.allObjects) if (b.window) { root = b.window; break; }
                __block NSUInteger lines = 0;
                __block void (^dump)(UIView *, int);
                void (^dumpImpl)(UIView *, int) = ^(UIView *v, int dep) {
                    if (lines > 450 || dep > 18) return;
                    NSString *cn = NSStringFromClass(v.class);
                    if ([cn hasPrefix:@"UIKBKeyView"] || [cn isEqualToString:@"KKButton"] || [cn hasPrefix:@"UIImageView"] || [cn hasPrefix:@"UILabel"]) return;
                    CGRect r = v.window ? [v convertRect:v.bounds toView:nil] : v.frame;
                    CGFloat bw = -1, ba = 0; if (v.backgroundColor) [v.backgroundColor getWhite:&bw alpha:&ba];
                    [d appendFormat:@"%@%@ %.0f,%.0f %.0fx%.0f%@%@%@%@%@%@\n", [@"" stringByPaddingToLength:dep * 2 withString:@" " startingAtIndex:0], cn, r.origin.x, r.origin.y, r.size.width, r.size.height, v.hidden ? @" H" : @"", v.clipsToBounds ? @" C" : @"", v.alpha < 0.99 ? [NSString stringWithFormat:@" a%.2f", v.alpha] : @"", v.layer.mask ? @" M" : @"", v.layer.cornerRadius > 0.5 ? [NSString stringWithFormat:@" r%.0f", v.layer.cornerRadius] : @"", ba > 0.05 ? [NSString stringWithFormat:@" bg%.2f/%.2f", bw, ba] : @""];
                    lines++;
                    for (UIView *c in v.subviews) dump(c, dep + 1);
                };
                dump = dumpImpl;
                if (root) dump(root, 0); else [d appendString:@"无 gStar\n"];
                dump = nil;
            }
            @try {   // 2.9.31：最上一排第一个键的各种 frame
                UIKBTree *kp = [gStar respondsToSelector:@selector(keyplane)] ? gStar.keyplane : nil;
                UIKBTree *k0 = nil; CGFloat ty = CGFLOAT_MAX;
                for (UIKBTree *k in kp.keys) { CGRect kf = k.frame; if (!CGRectIsEmpty(kf) && kf.size.width < gStar.bounds.size.width / 2 && kf.origin.y < ty) { ty = kf.origin.y; k0 = k; } }
                id sh = [k0 respondsToSelector:@selector(shape)] ? [k0 performSelector:@selector(shape)] : nil;
                [d appendFormat:@"\n键 %@ frame %@ padded %@ shape.frame %@ shape.padded %@ → cell %.1f vis %.1f insetX %.1f\n", k0.name, NSStringFromCGRect(k0.frame), NSStringFromCGRect(KKRectOf(k0, @selector(paddedFrame))), NSStringFromCGRect(KKRectOf(sh, @selector(frame))), NSStringFromCGRect(KKRectOf(sh, @selector(paddedFrame))), gKeyCellH, gKeyVisH, gKeyVisInsetX];
            } @catch (NSException *e) {}
            [d appendFormat:@"\n面板: %@\n", gDiagBD];
            [d appendFormat:@"\n%@时间线(%lu):\n", gExtKB ? @"[切第三方后] " : @"", (unsigned long)gDiagTL.count];
            if (gDiagTL.count) { [d appendString:[gDiagTL componentsJoinedByString:@"\n"]]; gDiagTLDone = YES; }
            if (gUnsandboxed) [d writeToFile:jbroot(@"/Library/KeyKit/diag.txt") atomically:YES encoding:NSUTF8StringEncoding error:nil];
            // 2.10.97：不再自动写剪贴板（切讯飞时会盖掉用户剪贴板，用户以为是新诊断）
        } @catch (NSException *e) {}
    });
}
static void KKKeyboardDidShow(NSString *bid) {
    gSharedShrinkBroken = NO;   // 2.9.9：每次弹键盘重新试，不再整个进程卡在「放弃压低」
    KKStartIdleTimer();
    KKDiagDump(bid);
    if (gSB) return;
    // 键盘弹出时候选栏高度没算上（App 先弹键盘后设焦点）：等弹完补算一次，每个输入框只补一次
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!KKEmbedWanted()) return;
        UIResponder *r = KKInputResponder();
        static const void *kTried = &kTried;
        if (!r || objc_getAssociatedObject(r, kTried)) return;
        // 已经有可见的嵌入工具栏就不用补
        for (KKToolbar *t in gToolbars.allObjects) if (t.embedded && !t.hidden && t.window) return;
        objc_setAssociatedObject(r, kTried, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [r reloadInputViews];
    });
    if (!gDebug) return;
    // 诊断：开着调试时每次弹键盘都把关键数据贴在屏幕上方 8 秒，方便截图；每个 App 第一次还提示加载状态
    static BOOL toasted;
    if (!toasted) {
        toasted = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSString *fr = NSStringFromClass([KKFirstResponder() class]) ?: @"无";
            KKToast([NSString stringWithFormat:@"KeyKit 已加载 %@ 设置:%@\n总开关%@ 输入框:%@ 键盘类:%@ Dock类:%@",
                bid, gUnsandboxed ? @"直读" : (gPrefsFileOK ? [NSString stringWithFormat:@"镜像%lu项", (unsigned long)gPrefs.count] : @"镜像读不到"), KKOn() ? @"开" : @"关", fr,
                %c(UIKeyboardLayoutStar) ? @"有" : @"无", %c(UIKeyboardDockView) ? @"有" : @"无"]);
        });
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        KKDiag([NSString stringWithFormat:@"KeyKit %@ %@ 位置%@ 收%d坏%d 风格26:%d\n附件: %@\n候选栏: %@\n面板: %@\n圆角: %@", KKVERSION, bid, KKP(@"ToolbarPos"), gIdleCollapsed, gAutoHideBroken, gStyle26, gDiagAcc, gDiagAV, gDiagBD, gDiagRound]);
    });
}

%ctor {
    @autoreleasepool {
        NSString *bid = NSBundle.mainBundle.bundleIdentifier ?: @"";
        // 2.9.32：第三方键盘扩展（讯飞、搜狗等 .appex）进程里什么都不装：KeyKit 只管系统键盘，不在扩展自己的界面上画面板 / 圆角
        if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) {
            NSDictionary *ext = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSExtension"];
            NSString *pt = [ext isKindOfClass:NSDictionary.class] ? ext[@"NSExtensionPointIdentifier"] : nil;
            if ([pt isKindOfClass:NSString.class] && [pt isEqualToString:@"com.apple.keyboard-service"]) return;
        }
        gSB = [bid isEqualToString:@"com.apple.springboard"];
        gUnsandboxed = gSB || [bid isEqualToString:@"com.apple.Preferences"];
        KKLoadPrefs();
        gEmbedSig = KKEmbedSig();
        // SpringBoard 启动时补写一次镜像（升级后把旧镜像里的密钥拿掉、生成密钥文件）；之后只由设置页写
        if (gSB) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSDictionary *d = KKReadCFPrefs();
            if (d.count) KKWriteMirrors(d);
        });
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, KKPrefsChanged, CFSTR(KKNOTIFY), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        // SpringBoard 里（锁屏密码、Spotlight、通知回复）只要外观、滑键和底栏；顶栏 / 候选栏 / 字体这些不装
        %init(Swipe);
        %init(Dock);
        if (objc_getClass("UIKeyboardDockItemButton")) %init(DockBtn);
        KKInstallGradientGuards();
        if (objc_getClass("UIKBGradient") && objc_getClass("UIKBColorGradient") && objc_getClass("UIKBRenderer")) %init(GradGuard);
        %init(Look);
        KKHookFactorySubclasses();
        if (!gSB) {
            %init(App);
            Class wk = objc_getClass("WKContentView");
            if (!wk) { [[NSBundle bundleWithPath:@"/System/Library/Frameworks/WebKit.framework"] load]; wk = objc_getClass("WKContentView"); }
            if (wk) %init(Web, WKContentView = wk);
            Class tav = objc_getClass("TUISystemInputAssistantView");
            if (!tav) { [[NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/TextInputUI.framework"] load]; tav = objc_getClass("TUISystemInputAssistantView"); }
            Class siavc = objc_getClass("UISystemInputAssistantViewController");
            if (tav && siavc) { %init(Assist); %init(Assist2, TUISystemInputAssistantView = tav); }
            if (siavc && [siavc instancesRespondToSelector:@selector(shouldBeShownForInputDelegate:inputViews:)]) %init(AssistShow);
            if (objc_getClass("UIInputViewSet")) %init(InputSet);
            %init(CandFont);
            Class tcv = objc_getClass("TUICandidateView");
            if (tcv && [tcv isSubclassOfClass:UIView.class]) %init(CandGrid, TUICandidateView = tcv);
            Class tcg = objc_getClass("TUICandidateGrid");
            if (tcg && [tcg isSubclassOfClass:UIView.class]) %init(CandGrid2, TUICandidateGrid = tcg);
        }
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { KKReloadIfStale(); }];
        [nc addObserverForName:UIKeyboardWillHideNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { gKBWasHidden = YES; }];   // 2.10.43
        [nc addObserverForName:UIKeyboardWillShowNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            KKReloadIfStale();
            gKBAnimating = YES;
            if (!gDiagTLDone && CFAbsoluteTimeGetCurrent() - gSwitchAt > 1.0) { gDiagT0 = CFAbsoluteTimeGetCurrent(); [gDiagTL removeAllObjects]; }
            KKTL(@"WillShow");
            // 2.10.44：动画提交后再排一次（这时宿主已带动画，垫色才会铺上）
            // 2.10.45：首次弹出时背景视图可能在 WillShow 之后才建好、动画也晚一点挂上，前 0.2 秒多排几次
            for (double dt2 = 0; dt2 <= 0.2; dt2 += 0.025) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(dt2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (KKExtKBNow()) return;
                for (UIView *v in gBackdrops.allObjects) if (v.window) { [v setNeedsLayout]; [v layoutIfNeeded]; }
            });
            gKBWasHidden = NO;
            KKSettle(0.8);   // 2.9.62：弹出时 App 的栏还在动，圆角旁先用记住的颜色（2.9.70：0.45→0.8，Reynard 完成栏晚到）
            for (UIView *v in gBackdrops.allObjects) { [v setNeedsLayout]; [v layoutIfNeeded]; }
            // 兜底：DidShow 没来也在 0.6s 后恢复
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (!gKBAnimating) return;
                gKBAnimating = NO;
                for (UIView *v in gBackdrops.allObjects) [v setNeedsLayout];
            });
            // 每个 App 每个版本 + 外观只清一次键盘图片缓存（升级后不再显示旧版本画的键）
            if (!gSB) {
                NSString *mark = [NSString stringWithFormat:@"%@_%@", KKVERSION, gLookSig];
                NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
                if (![[ud stringForKey:@"com.hark.keykit.purged"] isEqualToString:mark]) {
                    [ud setObject:mark forKey:@"com.hark.keykit.purged"];
                    @try { [[%c(UIKeyboardCache) sharedInstance] purge]; } @catch (NSException *e) {}
                }
            }
        }];
        [nc addObserverForName:UIKeyboardWillChangeFrameNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            gKBFrame = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
            // 2.9.86：第三方键盘被保持高度撑高的那一刻就重排（不等轮询）
            if (KKExtKBNow() && gExtExtra > 0.5 && gExtHoldH > 0 && gKBFrame.size.height > gExtHoldH + 1.5) {
                gExtExtra = 0; gExtHoldH = 0; KKTL(@"撑高即重排");
                dispatch_async(dispatch_get_main_queue(), ^{ [KKInputResponder() reloadInputViews]; });
            }
            if (!KKExtKBNow() && gKBFrame.size.height > 200 && CGRectGetMaxY(gKBFrame) <= UIScreen.mainScreen.bounds.size.height + 1 && gKBFrame.origin.y < UIScreen.mainScreen.bounds.size.height - 1) gSysKBH = gKBFrame.size.height;
            KKTL([NSString stringWithFormat:@"KB变 %@ ext%d av%@ star%@", NSStringFromCGRect(gKBFrame), KKExtKBNow(), gAV ? NSStringFromCGRect(gAV.frame) : @"-", gStar ? NSStringFromCGRect(gStar.frame) : @"-"]);
            dispatch_async(dispatch_get_main_queue(), ^{ for (UIView *v in gBackdrops.allObjects) [v setNeedsLayout]; });
        }];
        [nc addObserverForName:UITextInputCurrentInputModeDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            // 切换输入法（系统键盘 <-> 讯飞等第三方键盘）：马上重新判断，面板 / 候选栏底色跟着去掉或恢复
            gExtKBAt = 0; gExtKB = KKExtKBNow();
            gModeSwitchAt = CFAbsoluteTimeGetCurrent();   // 2.10.42
            if (gExtKB && KKOn() && !gSB) KKSwitchFreezeStart(); else KKSwitchFreezeEnd();   // 2.10.40
            KKExtCoverEnd(NO);   // 2.10.33 盖条；2.10.38 停用：它在键盘窗口里、位置压着 App 的 Done 栏，切换时把栏盖成一块浅灰（闪）；候选栏已给 0，不再需要
            {   // 2.10.39：切到第三方那一瞬间，旧候选栏（系统默认 我 你 不 好…）还在原位画一下，压在 Done 栏上闪 → 直接把它透明掉；切回系统键盘恢复
                static __weak UIView *hidAV;
                if (gExtKB && KKOn() && !gSB) {
                    gExtSwitchAt = CFAbsoluteTimeGetCurrent();
                    UIView *av = gAV; hidAV = av; av.alpha = 0;
                    for (NSNumber *dl in @[@0.03, @0.08, @0.16, @0.3]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(dl.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (KKExtKBNow() && gAV) { hidAV = gAV; if (gAV.bounds.size.height > 1 || gAV.alpha > 0) gAV.alpha = 0; } });
                    CFAbsoluteTime t0 = gExtSwitchAt;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (gExtSwitchAt == t0) { UIView *h = hidAV; h.alpha = 1; } });
                } else { UIView *h = hidAV; if (h) h.alpha = 1; hidAV = nil; if (gAV.alpha < 1) gAV.alpha = 1; }
            }
            gExtHoldH = 0;   // 2.10.80：删掉 2.9.84 起关着的切换防跳代码（方案 A 定稿）
            if (gExtKB && gDiagT0 > 0) { gSwitchAt = CFAbsoluteTimeGetCurrent(); gDiagTLDone = NO; gDiagT0 = CFAbsoluteTimeGetCurrent(); [gDiagTL removeAllObjects]; KKTL([NSString stringWithFormat:@"切到第三方 kb%@", NSStringFromCGRect(gKBFrame)]); }
            if (gExtKB) { KKRestoreSystemViews(); for (UIView *b in gBackdrops.allObjects) for (UIView *v in b.subviews) if (v.tag == 0x6B6B) v.hidden = YES; } else KKSettle(0.45);
            // 2.9.62：切换输入法时整块键盘窗口淡入淡出一下（讯飞 / 系统键盘高度不同，直接换太生硬）
            if (KKOn()) {
                UIWindow *kw = nil;
                for (UIView *b in gBackdrops.allObjects) if (b.window) { kw = b.window; break; }
                if (kw && !gExtKB) { CATransition *t = [CATransition animation]; t.type = kCATransitionFade; t.duration = 0.18; [kw.layer addAnimation:t forKey:@"kkSwitchFade"]; }   // 2.10.39：切到第三方不再淡入淡出（旧字母键虚影叠在讯飞上，看着像闪）
            }
            for (UIView *v in gBackdrops.allObjects) [v setNeedsLayout];
            [gAV setNeedsLayout];
            KKNoteToolbarShowing();
            {   // 2.9.72：系统→第三方切换诊断（信息 / Safari / Reynard，每次启动一次）
                static BOOL swDone;
                BOOL okApp = [bid isEqualToString:@"com.apple.MobileSMS"] || [bid isEqualToString:@"com.apple.mobilesafari"] || [bid.lowercaseString hasSuffix:@"minh-ton.reynard"];
                if (NO && gExtKB && okApp && !swDone && gDiagT0 > 0) { swDone = YES; gDiagForce = 1.5; }   // 2.10.97：切换诊断关掉
            }
            KKDiagDump(bid);   // 2.9.47：切换输入法后也写一次诊断
        }];
        // 2.9.52：从别的 App 切回来：取色缓存作废，等画面恢复后重新取（不然圆角旁边一直是切回那一下取到的黑 / 暗色）
        [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            KKSettle(0.5);
            for (NSNumber *dl in @[@0.05, @0.4]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(dl.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                gPrefsGen++;
                for (UIView *v in gBackdrops.allObjects) [v setNeedsLayout];
                [gAV setNeedsLayout];
            });
        }];
        [nc addObserverForName:UIKeyboardDidShowNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            gKBAnimating = NO;
            // 2.9.53：冷启动时候选栏淡入晚于键盘背景排版：弹出后再补两次重排
            for (NSNumber *dl in @[@0.3, @0.9, @1.8]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(dl.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                gPrefsGen++;
                for (UIView *v in gBackdrops.allObjects) [v setNeedsLayout];
            });
            for (UIView *v in gBackdrops.allObjects) [v setNeedsLayout];
            KKKeyboardDidShow(bid);
        }];
        [nc addObserverForName:UIKeyboardWillHideNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            [gIdleTimer invalidate]; gIdleTimer = nil;
            KKStopHold();
        }];
    }
}
