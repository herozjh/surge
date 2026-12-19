#define KKVERSION @"2.8.0"
// KeyKit — 原生键盘增强：工具栏（SquidExtender 式）+ 按键滑动/长按（SwipeExtenderX 式）+ 底部 Dock（DockX 式）
// iOS 15 · roothide
#import <UIKit/UIKit.h>
#import <JavaScriptCore/JavaScriptCore.h>
#import <AudioToolbox/AudioToolbox.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#import <roothide.h>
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
@end
@interface UIKBColorGradient : UIKBGradient
+ (id)gradientWithUIColor:(UIColor *)c;
@end
@interface UIKBShadowEffect : NSObject
+ (id)effectWithColor:(NSString *)c offset:(CGSize)o insets:(UIEdgeInsets)i weight:(double)w;
@end
@interface UIKBEdgeEffect : NSObject
+ (id)effectWithColor:(NSString *)c edges:(unsigned long long)e inset:(double)i weight:(double)w;
@end
@interface UIKBRenderGeometry : NSObject
@property (nonatomic) double roundRectRadius;
@end
@interface UIKBRenderTraits : NSObject
@property (nonatomic, retain) UIKBGradient *backgroundGradient;
@property (nonatomic, retain) UIKBGradient *layeredBackgroundGradient;
@property (nonatomic, retain) UIKBTextStyle *symbolStyle;
@property (nonatomic, retain) UIKBTextStyle *fallbackSymbolStyle;
@property (nonatomic, retain) NSArray *secondarySymbolStyles;
@property (nonatomic, retain) NSString *hashString;
@property (nonatomic, readonly) NSArray *renderEffects;
@property (nonatomic, retain) UIKBRenderTraits *variantTraits;
@property (nonatomic, retain) UIKBRenderTraits *highlightedVariantTraits;
@property (nonatomic) float forceOpacity;
@property (nonatomic) BOOL controlOpacities;
- (id)geometry;
- (void)removeAllRenderEffects;
- (void)addRenderEffect:(id)e;
@end
@interface UIKBRenderConfig : NSObject
@property (nonatomic) BOOL lightKeyboard;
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
static int gDbgAcc, gDbgTouch, gDbgDock, gDbgStar;   // 调试计数

static NSString *KKPrefsFile(void) { return jbroot(KKMIRROR); }

static NSDictionary *KKReadCFPrefs(void) {
    CFPreferencesAppSynchronize(KKDOMAIN);
    CFArrayRef keys = CFPreferencesCopyKeyList(KKDOMAIN, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (!keys) return @{};
    CFDictionaryRef d = CFPreferencesCopyMultiple(keys, KKDOMAIN, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFRelease(keys);
    return d ? CFBridgingRelease(d) : @{};
}

static NSString *gLookSig = @"";   // 外观设置指纹，用于让键盘缓存失效
static void KKLoadPrefs(void) {
    NSDictionary *d = nil;
    if (gUnsandboxed) {
        // SpringBoard / 设置 直接读 cfprefsd；SpringBoard 顺手补一份镜像（设置页本身也会写）
        d = KKReadCFPrefs();
        if (gSB && d.count) [d writeToFile:KKPrefsFile() atomically:YES];
    } else {
        d = [NSDictionary dictionaryWithContentsOfFile:KKPrefsFile()];
        gPrefsFileOK = d != nil;
        if (!d.count) d = KKReadCFPrefs();
    }
    NSDictionary *attr = [[NSFileManager defaultManager] attributesOfItemAtPath:KKPrefsFile() error:nil];
    gPrefsMTime = [attr.fileModificationDate timeIntervalSince1970];
    NSMutableDictionary *m = [KKDefaults() mutableCopy];
    [m addEntriesFromDictionary:d ?: @{}];
    gPrefs = m;
    NSMutableString *sig = [NSMutableString string];
    for (NSString *k in @[@"Enabled", @"Theme", @"ThemeCharAlpha", @"ThemeFuncAlpha", @"Style26", @"KeyRound", @"TextureKeys", @"ColorsEnabled", @"CharBgL", @"CharBgD", @"CharFgL", @"CharFgD", @"FuncBgL", @"FuncBgD", @"FuncFgL", @"FuncFgD",
                          @"ShadowMode", @"ShadowColL", @"ShadowColD", @"ShadowH", @"StrokeW", @"StrokeColL", @"StrokeColD"])
        [sig appendFormat:@"%@;", m[k] ?: @""];
    gLookSig = [NSString stringWithFormat:@"kk%lx", (unsigned long)sig.hash];
}

static id KKP(NSString *k) { if (!gPrefs) KKLoadPrefs(); return gPrefs[k]; }
static BOOL KKB(NSString *k) { return [KKP(k) boolValue]; }
static double KKD(NSString *k) { return [KKP(k) doubleValue]; }
static NSString *KKS(NSString *k) { id v = KKP(k); return [v isKindOfClass:NSString.class] ? v : @""; }
static NSArray *KKA(NSString *k) { id v = KKP(k); return [v isKindOfClass:NSArray.class] ? v : @[]; }
static BOOL KKOn(void) { return KKB(@"Enabled"); }
static BOOL KKTopRound(void) { return KKB(@"GlassTopRound"); }   // 键盘顶部圆角（和按键圆角分开）
static BOOL KKTopRound(void);
static CGFloat KKBtnIcon(void);
static CGFloat KKBtnH(void);
static NSInteger KKRowCount(void);

#pragma mark - 小工具

static void KKHaptic(void) {
    if (!KKB(@"Haptics")) return;
    static UIImpactFeedbackGenerator *g;
    if (!g) g = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [g impactOccurred];
}

static NSInteger gPrefsGen;   // 设置变化计数，用于缓存失效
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
static UIColor *KKHexColor(NSString *h) {
    if (![h isKindOfClass:NSString.class] || !h.length) return nil;
    NSString *x = [h stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"# "]];
    unsigned long long v = 0;
    if (![[NSScanner scannerWithString:x] scanHexLongLong:&v]) return nil;
    if (x.length == 6) v = (v << 8) | 0xFF;
    else if (x.length != 8) return nil;
    return [UIColor colorWithRed:((v >> 24) & 255) / 255.0 green:((v >> 16) & 255) / 255.0 blue:((v >> 8) & 255) / 255.0 alpha:(v & 255) / 255.0];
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
    NSString *s = [src stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([s hasSuffix:@"="]) s = [s substringToIndex:s.length - 1];
    NSDictionary *rep = @{@"×": @"*", @"x": @"*", @"X": @"*", @"÷": @"/", @"（": @"(", @"）": @")", @"，": @"", @",": @"", @"−": @"-", @"＋": @"+", @"－": @"-"};
    for (NSString *k in rep) s = [s stringByReplacingOccurrencesOfString:k withString:rep[k]];
    NSCharacterSet *ok = [NSCharacterSet characterSetWithCharactersInString:@"0123456789.+-*/()% "];
    if (!s.length || [s rangeOfCharacterFromSet:ok.invertedSet].location != NSNotFound) return nil;
    // 百分号 → /100；整数补 .0 避免整除
    s = [s stringByReplacingOccurrencesOfString:@"%" withString:@"/100"];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"(?<![\\d.])(\\d+)(?![\\d.])" options:0 error:nil];
    s = [re stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:@"$1.0"];
    @try {
        NSExpression *e = [NSExpression expressionWithFormat:s];
        id v = [e expressionValueWithObject:nil context:nil];
        if (![v isKindOfClass:NSNumber.class]) return nil;
        double d = [v doubleValue];
        if (isnan(d) || isinf(d)) return nil;
        NSNumberFormatter *f = [NSNumberFormatter new];
        f.numberStyle = NSNumberFormatterDecimalStyle;
        f.usesGroupingSeparator = NO;
        f.maximumFractionDigits = 10;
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
    NSString *key = KKS(@"AIKey");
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
    c.queryItems = @[[NSURLQueryItem queryItemWithName:@"client" value:@"gtx"], [NSURLQueryItem queryItemWithName:@"sl" value:@"auto"],
                     [NSURLQueryItem queryItemWithName:@"tl" value:tl], [NSURLQueryItem queryItemWithName:@"dt" value:@"t"],
                     [NSURLQueryItem queryItemWithName:@"q" value:text]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:c.URL];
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

// 异步处理：先记下目标范围的文字，回来时在当前选区/全部替换
static void KKAsyncReplace(NSString *busy, void (^work)(NSString *text, void (^finish)(NSString *, NSString *))) {
    id<UITextInput> ti = KKTextInput();
    if (!ti) return;
    UITextRange *r = KKTargetRange(ti);
    NSString *t = KKText(ti, r);
    if (!t.length) { KKToast(@"没有文字"); return; }
    KKToast(busy);
    __weak id wti = ti;
    work(t, ^(NSString *out, NSString *err) {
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
        NSDateFormatter *f = [NSDateFormatter new];
        NSString *fmt = KKS([aid isEqualToString:@"insertDate"] ? @"DateFormat" : @"TimeFormat");
        f.dateFormat = fmt.length ? fmt : @"yyyy-MM-dd";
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
            BOOL useAI = eng == 1 || (eng == 0 && KKS(@"AIKey").length);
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
            KKToast(@"AI 思考中…");
            KKChat(prompt, src, ^(NSString *out, NSString *err) { if (out.length) KKInsert(out); else KKToast(err ?: @"没有结果"); });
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
            JSContext *ctx = [JSContext new];
            ctx.exceptionHandler = ^(JSContext *c, JSValue *ex) { jsErr = ex.toString; };
            ctx[@"clipboard"] = UIPasteboard.generalPasteboard.string ?: @"";
            [ctx evaluateScript:KKS(@"Script")];
            JSValue *fn = ctx[@"main"];
            if (jsErr || fn.isUndefined) { if (!jsErr) jsErr = @"脚本里没有 main(text) 函数"; return t; }
            JSValue *v = [fn callWithArguments:@[t]];
            if (jsErr || v.isUndefined || v.isNull) return t;
            return v.toString;
        });
        if (jsErr) KKToast([@"脚本出错：" stringByAppendingString:jsErr]);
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
    shadow.layer.shadowOpacity = dark ? 0.45 : 0.14;
    shadow.layer.shadowRadius = 18; shadow.layer.shadowOffset = CGSizeMake(0, 8);
    shadow.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:shadow.bounds cornerRadius:H / 2].CGPath;
    [mv addSubview:shadow];

    UIView *panel, *content;
    if (glass) {
        UIVisualEffectView *ev = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:dark ? UIBlurEffectStyleSystemMaterialDark : UIBlurEffectStyleSystemMaterialLight]];
        panel = ev; content = ev.contentView;
        UIView *tint = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, H)];
        tint.backgroundColor = dark ? [UIColor colorWithWhite:0.22 alpha:0.35] : [UIColor colorWithWhite:0.96 alpha:0.45];
        tint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [content addSubview:tint];
    } else {
        panel = [UIView new];
        panel.backgroundColor = dark ? [UIColor colorWithWhite:0.17 alpha:1] : [UIColor colorWithWhite:0.98 alpha:1];
        content = panel;
    }
    panel.frame = fr;
    panel.layer.cornerRadius = H / 2;
    panel.layer.cornerCurve = kCACornerCurveContinuous;
    panel.clipsToBounds = YES;
    panel.layer.borderWidth = 0.5;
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

#pragma mark - 按钮

@interface KKButton : UIButton
@property (copy) NSString *actionID;
@property BOOL isDock;
@end
@implementation KKButton
@end

@interface KKTarget : NSObject
+ (instancetype)shared;
- (void)tap:(KKButton *)b;
- (void)hold:(UILongPressGestureRecognizer *)g;
@end
@implementation KKTarget
+ (instancetype)shared { static KKTarget *t; static dispatch_once_t o; dispatch_once(&o, ^{ t = [KKTarget new]; }); return t; }
- (void)tap:(KKButton *)b {
    if (KKB(@"ButtonAnim")) {
        b.transform = CGAffineTransformMakeScale(0.86, 0.86);
        [UIView animateWithDuration:0.28 delay:0 usingSpringWithDamping:0.45 initialSpringVelocity:0.8 options:UIViewAnimationOptionAllowUserInteraction animations:^{ b.transform = CGAffineTransformIdentity; } completion:nil];
    }
    KKPerform(b.actionID);
}
// 长按按钮：光标类动作连续执行
- (void)hold:(UILongPressGestureRecognizer *)g {
    static NSTimer *timer;
    KKButton *b = (KKButton *)g.view;
    if (g.state == UIGestureRecognizerStateBegan && b.isDock) {
        NSDictionary *lp = KKP(@"DockLong");
        NSString *la = [lp isKindOfClass:NSDictionary.class] ? lp[b.actionID] : nil;
        if (la.length) { KKPerform(la); return; }
    }
    if (g.state == UIGestureRecognizerStateBegan) {
        NSSet *rep = [NSSet setWithArray:@[@"cursorLeft", @"cursorRight", @"cursorUp", @"cursorDown", @"prevWord", @"nextWord", @"deleteForward", @"deleteWord", @"extendLeft", @"extendRight", @"undo", @"redo"]];
        if (![rep containsObject:b.actionID]) { KKPerform(@"menu"); return; }
        NSString *aid = b.actionID;
        [timer invalidate];
        timer = [NSTimer scheduledTimerWithTimeInterval:0.08 repeats:YES block:^(NSTimer *t) { KKPerform(aid); }];
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        [timer invalidate]; timer = nil;
    }
}
@end

static KKButton *KKMakeButton(NSString *aid, BOOL label, BOOL pill, CGFloat h) {
    NSArray *info = KKActionMap()[aid];
    KKButton *b = [KKButton buttonWithType:UIButtonTypeSystem];
    b.actionID = aid;
    NSString *sym = info[2];
    UIImage *img = nil;
    if (pill && !label && [sym hasSuffix:@".fill"]) img = KKSymbol([sym substringToIndex:sym.length - 5], KKBtnIcon(), UIImageSymbolWeightLight);   // 按键风格用线条图标，更轻
    if (!img) img = KKSymbol(sym, label ? 12 : (pill ? KKBtnIcon() : 15), pill ? UIImageSymbolWeightLight : UIImageSymbolWeightRegular);
    if (img) [b setImage:img forState:UIControlStateNormal];
    if (label || !img) {
        [b setTitle:info[1] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
        if (img) { b.imageEdgeInsets = UIEdgeInsetsMake(0, -3, 0, 3); b.titleEdgeInsets = UIEdgeInsetsMake(0, 3, 0, -3); }
    }
    b.tintColor = UIColor.labelColor;
    if (pill) {
        // 和系统功能键同款：灰色方块 + 底部 1pt 硬阴影；配色开了就跟随「功能键」颜色
        UIColor *fl = KKB(@"ColorsEnabled") ? KKHexColor(KKS(@"FuncBgL")) : nil;
        UIColor *fd = KKB(@"ColorsEnabled") ? KKHexColor(KKS(@"FuncBgD")) : nil;
        UIColor *tl = KKB(@"ColorsEnabled") ? KKHexColor(KKS(@"FuncFgL")) : nil;
        UIColor *td = KKB(@"ColorsEnabled") ? KKHexColor(KKS(@"FuncFgD")) : nil;
        b.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            BOOL dk = tc.userInterfaceStyle == UIUserInterfaceStyleDark;
            if (dk) return fd ?: [UIColor colorWithRed:0.36 green:0.36 blue:0.37 alpha:0.92];
            return fl ?: [UIColor colorWithRed:0.67 green:0.69 blue:0.73 alpha:0.92];
        }];
        b.tintColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            BOOL dk = tc.userInterfaceStyle == UIUserInterfaceStyleDark;
            return (dk ? td : tl) ?: (dk ? UIColor.whiteColor : UIColor.blackColor);
        }];
        [b setTitleColor:b.tintColor forState:UIControlStateNormal];
        b.layer.cornerRadius = KKB(@"KeyRound") ? 8.5 : 5.5;
        b.layer.cornerCurve = kCACornerCurveContinuous;
        if (KKB(@"TextureKeys")) { b.layer.borderWidth = 0.5; b.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.25].CGColor; }
        b.layer.shadowColor = UIColor.blackColor.CGColor;
        b.layer.shadowOpacity = 0.32;
        b.layer.shadowOffset = CGSizeMake(0, 1);
        b.layer.shadowRadius = 0;
    }
    b.contentEdgeInsets = (pill && !label && img) ? UIEdgeInsetsZero : UIEdgeInsetsMake(0, 10, 0, 10);
    [b addTarget:[KKTarget shared] action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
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
    UIColor *bg = (KKOn() && KKB(@"ColorsEnabled")) ? KKHexColor(KKS(dark ? @"KbBgD" : @"KbBgL")) : nil;
    CGFloat strength = KKD(dark ? @"TintD" : @"TintL");
    if (strength <= 0 || strength > 1) strength = dark ? 0.45 : 0.5;
    if (!bg) bg = dark ? [UIColor colorWithWhite:0.10 alpha:1] : [UIColor colorWithRed:0.82 green:0.84 blue:0.87 alpha:1];
    tint.backgroundColor = [bg colorWithAlphaComponent:CGColorGetAlpha(bg.CGColor) * strength];
}
// 工具栏在不在：在的话键盘面板顶部改直角，两块拼成一块
static BOOL gToolbarShowing;
static NSHashTable *gBackdrops;
static NSHashTable *gToolbars;
static void KKNoteToolbarShowing(BOOL unused) {
    BOOL on = NO;
    for (UIView *t in gToolbars.allObjects) if (t.window && !t.hidden && [[t valueForKey:@"glass"] boolValue]) { on = YES; break; }
    if (gToolbarHidden) on = NO;
    if (gToolbarShowing == on) return;
    gToolbarShowing = on;
    for (UIView *v in gBackdrops.allObjects) [v setNeedsLayout];
}

@interface KKToolbar : UIInputView
@property BOOL glass;
@property BOOL embedded;
@property (strong) UIVisualEffectView *panel;
@property (strong) NSMutableArray<UIScrollView *> *rows;
@property (copy) NSString *sig;
- (void)rebuild;
@end

static BOOL gMakeEmbedded;
static NSString *gDiagAcc = @"-", *gDiagAV = @"-", *gDiagBD = @"-", *gDiagRound = @"无", *gDiagKeyColor = @"-", *gDiagGradOK = @"-";   // 下一个 KKToolbar 是嵌进候选栏下方的
static CGFloat gSharedRowH;   // 和候选栏共用时，跟着候选栏的高度走
static BOOL KKSharedMode(void) { return [KKP(@"ToolbarPos") integerValue] == 0; }
static CGFloat KKRowH(void) {
    if (KKSharedMode() && gSharedRowH > 20) return gSharedRowH / KKRowCount();
    return [KKP(@"ToolbarStyle") integerValue] == 0 ? 54 : 40;   // 按键风格：和字母键同一行距
}
static CGFloat KKBtnH(void) { NSInteger z = [KKP(@"ToolbarBtnSize") integerValue]; return z == 2 ? 42 : (z == 1 ? 38 : 34); }   // 小/中/大
static CGFloat KKBtnIcon(void) { NSInteger z = [KKP(@"ToolbarBtnSize") integerValue]; return z == 2 ? 19 : (z == 1 ? 17.5 : 16); }
static NSInteger KKRowCount(void) { if (KKSharedMode()) return (gSharedRowH >= 70 && [KKP(@"ToolbarRows") integerValue] >= 2) ? 2 : 1;  /* 共用时按设置的行数，地方不够就一行 */ NSInteger n = [KKP(@"ToolbarRows") integerValue]; return MIN(MAX(n, 1), 3); }

@implementation KKToolbar
- (instancetype)init {
    CGFloat h = KKRowH() * KKRowCount() + 4;
    BOOL glass = KKB(@"Glass") && !gMakeEmbedded;
    self = [super initWithFrame:CGRectMake(0, 0, UIScreen.mainScreen.bounds.size.width, h) inputViewStyle:(glass || gMakeEmbedded) ? UIInputViewStyleDefault : UIInputViewStyleKeyboard];
    if (self) {
        self.glass = glass;
        self.embedded = gMakeEmbedded;
        if (gMakeEmbedded) self.backgroundColor = UIColor.clearColor;
        if (glass) {
            // 玻璃质感：自己画一块圆角毛玻璃，和键盘面板风格一致
            self.backgroundColor = UIColor.clearColor;
            self.panel = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
            self.panel.layer.cornerRadius = 22;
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
    dispatch_async(dispatch_get_main_queue(), ^{ KKNoteToolbarShowing(NO); });
}
- (void)traitCollectionDidChange:(UITraitCollection *)p { [super traitCollectionDidChange:p]; [self setNeedsLayout]; }
- (CGSize)intrinsicContentSize {
    if (gToolbarHidden) return CGSizeMake(UIViewNoIntrinsicMetric, 0);
    return CGSizeMake(UIViewNoIntrinsicMetric, KKRowH() * KKRowCount() + 4);
}
- (NSString *)currentSig {
    return [NSString stringWithFormat:@"%@|%@|%@|%@|%d|%.0f|%ld", [KKA(@"ToolbarItems") componentsJoinedByString:@","], KKP(@"ToolbarRows"), KKP(@"ToolbarLabels"), KKP(@"ToolbarStyle"), gToolbarHidden, self.bounds.size.width, (long)gPrefsGen + (long)(KKRowH() * 1000) + (long)KKBtnH() * 7];
}
- (void)rebuild {
    self.sig = [self currentSig];
    for (UIView *v in self.rows) [v removeFromSuperview];
    [self.rows removeAllObjects];
    self.hidden = gToolbarHidden;
    NSArray *items = [KKA(@"ToolbarItems") filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id o, NSDictionary *b) { return KKActionMap()[o] != nil; }]];
    NSInteger n = KKRowCount();
    BOOL label = KKB(@"ToolbarLabels");
    BOOL pill = [KKP(@"ToolbarStyle") integerValue] == 0;
    NSUInteger per = (items.count + n - 1) / MAX(n, 1);
    for (NSInteger i = 0; i < n; i++) {
        UIScrollView *sv = [UIScrollView new];
        sv.showsHorizontalScrollIndicator = NO;
        sv.alwaysBounceHorizontal = YES;
        sv.delaysContentTouches = NO;
        NSUInteger from = i * per, to = MIN(items.count, from + per);
        CGFloat W = self.bounds.size.width > 0 ? self.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
        CGFloat side = self.glass ? 9 : (pill ? 3 : 6), gap = 6, x = side;
        if (self.embedded && KKTopRound() && KKB(@"Glass")) side = 14;   // 键盘顶部是圆角时，两头按钮往里收，别被圆角切到
        // 按键风格：和字母键一样高（42）、一样宽（一行 10 个，跟 QWERTY 列对齐）
        CGFloat bh = pill ? MIN(KKBtnH(), KKRowH() - (KKSharedMode() ? 4 : 8)) : KKRowH() - 8, by = (KKRowH() - bh) / 2;
        BOOL even = pill && !label && to > from;
        CGFloat ew = 0;
        if (even) {
            BOOL landscape = W > UIScreen.mainScreen.bounds.size.height;
            NSUInteger cols = landscape ? 14 : 10;
            ew = floor((W - side * 2 - gap * (cols - 1)) / cols);
            CGFloat used = ew * (to - from) + gap * (to - from - 1);
            if (used < W - side * 2) x = round((W - used) / 2);   // 不满一行时居中
        }
        for (NSUInteger k = from; k < to; k++) {
            KKButton *b = KKMakeButton(items[k], label, pill, bh);
            CGFloat bw = even ? ew : b.frame.size.width;
            b.frame = CGRectMake(x, by, bw, bh);
            [sv addSubview:b];
            x += bw + gap;
        }
        sv.contentSize = CGSizeMake(x - gap + side, KKRowH());
        [self addSubview:sv];
        [self.rows addObject:sv];
    }
    [self invalidateIntrinsicContentSize];
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if (![self.sig isEqualToString:[self currentSig]]) [self rebuild];
    CGFloat w = self.bounds.size.width;
    if (self.panel) {
        // 顶部圆角、底部直角，向下多盖 2pt，和键盘面板拼成一整块
        self.panel.frame = CGRectMake(0, 0, w, self.bounds.size.height + 2);
        self.panel.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        self.panel.layer.cornerRadius = 22;
        KKStyleGlassTint([self.panel.contentView viewWithTag:2], self.traitCollection);
        [self sendSubviewToBack:self.panel];
    }
    for (NSUInteger i = 0; i < self.rows.count; i++) {
        UIScrollView *sv = self.rows[i];
        sv.frame = CGRectMake(0, (KKSharedMode() ? 0 : 1) + i * KKRowH(), w, KKRowH());
        // 按钮不够一屏时居中
        CGFloat cw = sv.contentSize.width;
        sv.contentInset = (cw < w && !(sv.subviews.firstObject.frame.origin.x > 12)) ? UIEdgeInsetsMake(0, (w - cw) / 2, 0, 0) : UIEdgeInsetsZero;
    }
}
@end

static void KKApplyToolbarVisibility(void) {
    for (KKToolbar *t in gToolbars.allObjects) { [t rebuild]; }
    KKNoteToolbarShowing(NO);
    [KKFirstResponder() reloadInputViews];
}

static const void *kKKToolbarKey = &kKKToolbarKey;

static BOOL KKEmbedMode(void) { NSInteger p = [KKP(@"ToolbarPos") integerValue]; return p == 0 || p == 2; }   // 0 和候选栏共用 2 候选栏下方
static BOOL KKToolbarWanted(UIResponder *r) {
    if (!r || !KKOn() || !KKB(@"ToolbarEnabled") || gSB) return NO;
    if ([r respondsToSelector:@selector(isSecureTextEntry)] && ((BOOL (*)(id, SEL))objc_msgSend)(r, @selector(isSecureTextEntry))) return NO;
    if (![r conformsToProtocol:@protocol(UITextInput)]) return NO;
    return YES;
}

static UIView *KKToolbarFor(UIResponder *r) {
    KKToolbar *t = objc_getAssociatedObject(r, kKKToolbarKey);
    if (t && t.glass != KKB(@"Glass")) t = nil;   // 玻璃开关变了：重建
    if (!t) { t = [KKToolbar new]; objc_setAssociatedObject(r, kKKToolbarKey, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    return t;
}

%group App

%hook UITextField
- (UIView *)inputAccessoryView {
    gDbgAcc++;
    UIView *v = %orig;
    if (v || KKEmbedMode() || !KKToolbarWanted(self)) return v;
    return KKToolbarFor(self);
}
%end

%hook UITextView
- (UIView *)inputAccessoryView {
    gDbgAcc++;
    UIView *v = %orig;
    if (v || KKEmbedMode() || !KKToolbarWanted(self)) return v;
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
    if (KKOn() && KKB(@"HideWebBar") && KKEmbedMode()) return nil;
    if (KKEmbedMode() || !KKToolbarWanted(self)) return v;
    if (v && !KKB(@"ToolbarInWeb")) return v;
    return KKToolbarFor(self);
}
%end
%end


#pragma mark - 工具栏嵌在候选栏下方

// 思路：把系统候选栏（输入助理栏）加高一行，原有内容压回顶部，空出来的一行放工具栏
static int gDbgEmbH, gDbgEmbL, gDbgEmbOK;
static BOOL gIdleCollapsed;   // 没在打字：候选栏收起，只剩工具栏
static BOOL gAutoHideBroken;  // 系统不跟着改高度：本次进程里放弃收起
static BOOL gNeedRestore;
static __weak UIView *gAV;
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
static BOOL KKEmbedWanted(void) {
    if (!KKEmbedMode() || gToolbarHidden) return NO;
    UIResponder *r = KKInputResponder();
    if (!KKToolbarWanted(r)) return NO;
    if ([r isKindOfClass:objc_getClass("WKContentView")] && !KKB(@"ToolbarInWeb")) {}
    return YES;
}
static CGFloat KKEmbedH(void) { return KKRowH() * KKRowCount(); }
static const void *kKKEmbedKey = &kKKEmbedKey;

// 系统按加高后的高度排了候选栏：撑满的容器压回原高（里面一层层同样处理），被垂直居中的挪回顶部
static void KKSquashAssist(UIView *v, UIView *tb, id bd, CGFloat H, CGFloat base, CGFloat extra, int depth) {
    if (depth > 3) return;
    for (UIView *sv in v.subviews) {
        if (sv == tb || sv == bd) continue;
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
static BOOL KKAssistExpanded(UIView *av, UIView *tb) {
    // 候选词展开成整页时，某个 *Candidate* 视图会变得很高（平时只有一行高）
    UIView *root = av.window ?: av;
    NSMutableArray *q = [root.subviews mutableCopy];
    int guard = 0;
    while (q.count && guard++ < 1500) {
        UIView *v = q.firstObject; [q removeObjectAtIndex:0];
        if (v == tb || v.hidden || v.alpha < 0.05) continue;
        NSString *cn = NSStringFromClass(v.class);
        if ([cn hasPrefix:@"UIKBKey"] || [cn isEqualToString:@"UIKeyboardLayoutStar"]) continue;   // 按键那一大坨不用看
        if ([cn containsString:@"Candidate"] && v.bounds.size.height > 180 && v.bounds.size.width > 150) return YES;
        [q addObjectsFromArray:v.subviews];
    }
    return NO;
}
static BOOL KKComposing(void) {
    UIKeyboardImpl *impl = [%c(UIKeyboardImpl) activeInstance];
    if ([impl respondsToSelector:@selector(hasMarkedText)]) return ((BOOL (*)(id, SEL))objc_msgSend)(impl, @selector(hasMarkedText));
    return NO;
}
static BOOL gLastComposing, gLastExpanded;
// 和候选栏共用：没在打字时工具栏盖住候选栏那块，一打字就让给拼音和候选词
static void KKLayoutShared(UIView *av) {
    KKToolbar *tb = objc_getAssociatedObject(av, kKKEmbedKey);
    id bd = [av respondsToSelector:@selector(backdropView)] ? [av valueForKey:@"backdropView"] : nil;
    CGFloat H = av.bounds.size.height, W = av.bounds.size.width;
    BOOL wanted = KKEmbedWanted() && H >= 30;
    BOOL composing = KKComposing();
    BOOL expanded = wanted ? KKAssistExpanded(av, tb) : NO;
    gLastComposing = composing; gLastExpanded = expanded;
    BOOL show = wanted && !composing && !expanded;
    for (UIView *sv in av.subviews) if (sv != tb && sv != bd) sv.alpha = show ? 0 : 1;
    gDiagAV = [NSString stringWithFormat:@"共用 H%.0f 想要%d 组字%d 展开%d", H, wanted, composing, expanded];
    if (!show) { tb.hidden = YES; return; }
    if (fabs(gSharedRowH - H) > 0.5) { gSharedRowH = H; [tb setNeedsLayout]; }
    if (!tb) {
        gMakeEmbedded = YES;
        tb = [KKToolbar new];
        gMakeEmbedded = NO;
        objc_setAssociatedObject(av, kKKEmbedKey, tb, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (tb.superview != av) [av addSubview:tb];
    tb.hidden = NO;
    tb.frame = CGRectMake(0, 0, W, H);
    // 顶部圆角打开时，候选栏这块跟着键盘面板一起切成同样的圆角
    BOOL round = KKTopRound() && KKB(@"Glass") && !YES;   // iOS 26 卡片由整张面板负责圆角
    av.layer.cornerRadius = round ? 22 : 0;
    av.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    av.layer.cornerCurve = kCACornerCurveContinuous;
    av.clipsToBounds = round;
    [av bringSubviewToFront:tb];
}
static void KKLayoutEmbedded(UIView *av) {
    gAV = av;
    if (KKSharedMode()) { KKLayoutShared(av); return; }
    KKToolbar *tb = objc_getAssociatedObject(av, kKKEmbedKey);
    CGFloat extra = KKEmbedWanted() ? KKEmbedH() : 0;
    CGFloat H = av.bounds.size.height, W = av.bounds.size.width;
    CGFloat base = H - extra;
    gDbgEmbL++;
    id bd0 = [av respondsToSelector:@selector(backdropView)] ? [av valueForKey:@"backdropView"] : nil;
    BOOL collapsedNow = gIdleCollapsed && extra > 0 && base < 30 && H >= extra - 1;
    for (UIView *sv in av.subviews) if (sv != tb && sv != bd0) sv.alpha = collapsedNow ? 0 : 1;   // 收起时候选内容藏掉
    if (collapsedNow) base = H - extra;
    if (extra <= 0 || (base < 30 && !collapsedNow)) { tb.hidden = YES; gDiagAV = [NSString stringWithFormat:@"未加高 H%.0f ex%.0f 想要%d", H, extra, KKEmbedWanted()]; return; }   // 高度没加上（比如这个键盘没有候选栏）就不显示
    gDbgEmbOK++;
    if (!tb) {
        gMakeEmbedded = YES;
        tb = [KKToolbar new];
        gMakeEmbedded = NO;
        objc_setAssociatedObject(av, kKKEmbedKey, tb, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (tb.superview != av) [av addSubview:tb];
    // 候选词展开成整页时（点了 ∨），工具栏让开
    BOOL expanded = KKAssistExpanded(av, tb);
    if (expanded) { tb.hidden = YES; return; }
    tb.hidden = NO;
    id bd = [av respondsToSelector:@selector(backdropView)] ? [av valueForKey:@"backdropView"] : nil;
    NSMutableString *d = [NSMutableString stringWithFormat:@"H%.0f ex%.0f |", H, extra];
    for (UIView *sv in av.subviews) {
        [d appendFormat:@" %@:%.0f/%.0f", [NSStringFromClass(sv.class) stringByReplacingOccurrencesOfString:@"TUISystemInputAssistant" withString:@"~"], sv.frame.origin.y, sv.frame.size.height];
        for (UIView *c in sv.subviews) [d appendFormat:@"[%@:%.0f/%.0f]", [NSStringFromClass(c.class) substringToIndex:MIN((NSUInteger)10, NSStringFromClass(c.class).length)], c.frame.origin.y, c.frame.size.height];
    }
    gDiagAV = d;
    if (!collapsedNow) KKSquashAssist(av, tb, bd, H, base, extra, 0);
    tb.frame = CGRectMake(0, base, W, extra);
    [av bringSubviewToFront:tb];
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
    if (acc) gDiagAcc = [NSString stringWithFormat:@"%@ r=%@", NSStringFromClass([acc class]), NSStringFromClass([KKInputResponder() class])];
    if (acc && KKOn() && KKEmbedMode() && KKB(@"HideWebBar")) {
        UIResponder *r = KKInputResponder();
        Class wk = objc_getClass("WKContentView");
        if ((wk && [r isKindOfClass:wk]) || [NSStringFromClass([acc class]) containsString:@"FormAccessory"] || KKIsDoneBar(acc)) { acc = nil; gDiagAcc = [gDiagAcc stringByAppendingString:@" 已去掉"]; }
    }
    return %orig(iv, acc, asv, kb);
}
%end
%end

// 候选词字体
static UIFont *KKCandFont(CGFloat cur) {
    NSInteger f = [KKP(@"CandFont") integerValue];
    CGFloat sz = [KKP(@"CandSize") doubleValue]; if (sz < 10) sz = cur;
    switch (f) {
        case 1: return [UIFont fontWithName:@"PingFangSC-Medium" size:sz];
        case 2: return [UIFont fontWithName:@"PingFangSC-Light" size:sz];
        case 3: return [UIFont fontWithName:@"STSongti-SC-Regular" size:sz] ?: [UIFont fontWithName:@"PingFangSC-Regular" size:sz];
        case 4: return [UIFont fontWithName:@"PingFangSC-Semibold" size:sz];
        default: return sz != cur ? [UIFont systemFontOfSize:sz] : nil;
    }
}
static BOOL KKInCandidate(UIView *v) {
    for (int i = 0; v && i < 9; i++, v = v.superview) if ([NSStringFromClass(v.class) containsString:@"Candidate"]) return YES;
    return NO;
}

// 打字状态变了（有没有拼音在组字）：改候选栏高度
static id KKIWC(void) {
    Class c = objc_getClass("UIInputWindowController");
    if ([c respondsToSelector:@selector(sharedInputWindowController)]) return ((id (*)(id, SEL))objc_msgSend)(c, @selector(sharedInputWindowController));
    return nil;
}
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
static void KKUpdateIdle(void) {
    UIView *av = gAV;
    if (KKSharedMode()) {
        if (!av.window) return;
        KKToolbar *tb0 = objc_getAssociatedObject(av, kKKEmbedKey);
        if (KKComposing() != gLastComposing || KKAssistExpanded(av, tb0) != gLastExpanded) [av setNeedsLayout];
        return;
    }
    // 展开候选时工具栏让开（展开不一定触发重新排版，这里顺手看一眼）
    if (av.window) {
        KKToolbar *tb = objc_getAssociatedObject(av, kKKEmbedKey);
        if (tb && KKAssistExpanded(av, tb) != tb.hidden) [av setNeedsLayout];
    }
    BOOL composing = NO;
    UIKeyboardImpl *impl = [%c(UIKeyboardImpl) activeInstance];
    if ([impl respondsToSelector:@selector(hasMarkedText)]) composing = ((BOOL (*)(id, SEL))objc_msgSend)(impl, @selector(hasMarkedText));
    // 之前改高度失败卡住了：等不在组字时 reload 一次恢复
    if (gNeedRestore && !composing) { gNeedRestore = NO; gIdleCollapsed = NO; [KKInputResponder() reloadInputViews]; return; }
    BOOL want = KKOn() && KKB(@"CandAutoHide") && KKEmbedWanted() && !gAutoHideBroken;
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

%group CandFont
%hook UILabel
- (void)setText:(NSString *)t {
    %orig;
    if (!KKOn() || ([KKP(@"CandFont") integerValue] == 0 && [KKP(@"CandSize") doubleValue] < 10)) return;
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
    if (h > 0 && !KKSharedMode() && KKEmbedWanted()) {
        gDbgEmbH++;
        return gIdleCollapsed ? KKEmbedH() : h + KKEmbedH();
    }
    return h;
}
%end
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
@property (strong) NSTimer *timer;
@end
@implementation KKTouchInfo
@end

static NSMapTable *gTouches;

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

static BOOL KKSwipeOn(void) { return KKOn() && KKB(@"SwipeEnabled"); }

// 上滑提示：在键帽右上角画小字
static const void *kKKHintsKey = &kKKHintsKey;
static void KKUpdateHints(UIKeyboardLayoutStar *ls) {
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

%group Swipe

%hook UIKeyboardLayoutStar

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    gDbgTouch++;
    if (KKSwipeOn() && [self respondsToSelector:@selector(keyHitTest:)]) {
        if (!gTouches) gTouches = [NSMapTable weakToStrongObjectsMapTable];
        for (UITouch *t in touches) {
            CGPoint p = [t locationInView:self];
            NSString *k = KKKeyID([self keyHitTest:p]);
            NSDictionary *m = KKMapForKey(k);
            if (!m) continue;
            KKTouchInfo *info = [KKTouchInfo new];
            info.start = p; info.key = k; info.map = m;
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
                    if (ws) [ws touchesCancelled:[NSSet setWithObject:t] withEvent:nil];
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
    for (UITouch *t in touches) { KKTouchInfo *i = [gTouches objectForKey:t]; [i.timer invalidate]; [gTouches removeObjectForKey:t]; }
    %orig;
}

- (void)layoutSubviews {
    %orig;
    gDbgStar++;
    KKUpdateHints(self);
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
@property (copy) NSString *sig;
@property (strong) NSMutableArray<UIView *> *buttons;
@end
@implementation KKDockBox
@end

%group Dock
%hook UIKeyboardDockView
- (void)layoutSubviews {
    %orig;
    gDbgDock++;
    KKDockBox *box = objc_getAssociatedObject(self, kKKDockKey);
    CGFloat W = self.bounds.size.width;
    NSMutableArray *ctls = [NSMutableArray array];
    KKCollectControls(self, box, ctls);
    UIView *globe = nil, *mic = nil;
    for (UIView *c in ctls) {
        CGRect f = [c convertRect:c.bounds toView:self];
        if (CGRectGetMidX(f) < W / 2) globe = c; else mic = c;
    }
    BOOL landscape = UIScreen.mainScreen.bounds.size.width > UIScreen.mainScreen.bounds.size.height;
    BOOL on = KKOn() && KKB(@"DockEnabled") && (!landscape || KKB(@"DockLandscape"));
    if (!on) { box.hidden = YES; return; }
    // 底栏模式：0 都隐藏 1 仅地球 2 仅听写 3 都保留
    NSInteger mode = [KKP(@"DockSysMode") integerValue];
    globe.hidden = !(mode == 1 || mode == 3);
    mic.hidden = !(mode == 2 || mode == 3);
    NSArray *items = [KKA(@"DockItems") filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id o, NSDictionary *bd) { return KKActionMap()[o] != nil; }]];
    BOOL text = [KKP(@"DockStyle") integerValue] == 1;
    NSInteger per = MIN(MAX([KKP(@"DockPerPage") integerValue], 1), 8);
    BOOL paging = KKB(@"DockPaging");
    NSString *sig = [NSString stringWithFormat:@"%@|%d|%ld|%d|%ld", [items componentsJoinedByString:@","], text, (long)per, paging, (long)gPrefsGen];
    if (!box || ![box.sig isEqualToString:sig]) {
        [box removeFromSuperview];
        box = [KKDockBox new];
        box.sig = sig;
        box.buttons = [NSMutableArray array];
        box.showsHorizontalScrollIndicator = NO;
        box.showsVerticalScrollIndicator = NO;
        box.delaysContentTouches = NO;
        box.pagingEnabled = YES;
        box.clipsToBounds = YES;
        NSUInteger n = paging ? items.count : MIN(items.count, (NSUInteger)per);
        for (NSUInteger i = 0; i < n; i++) {
            KKButton *b = KKMakeButton(items[i], text, NO, 40);
            b.isDock = YES;
            // 和系统地球/麦克风同一种灰
            UIColor *dockC = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
                return tc.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:0.88 alpha:1] : [UIColor colorWithRed:0.36 green:0.37 blue:0.40 alpha:1];
            }];
            b.tintColor = dockC;
            [b setTitleColor:dockC forState:UIControlStateNormal];
            b.contentEdgeInsets = UIEdgeInsetsZero;
            b.imageEdgeInsets = UIEdgeInsetsZero; b.titleEdgeInsets = UIEdgeInsetsZero;
            if (text) { [b setImage:nil forState:UIControlStateNormal]; b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium]; b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.6; }
            else { [b setTitle:nil forState:UIControlStateNormal]; [b setImage:KKSymbol(KKActionMap()[items[i]][2], 18, UIImageSymbolWeightRegular) forState:UIControlStateNormal]; }
            [box addSubview:b];
            [box.buttons addObject:b];
        }
        objc_setAssociatedObject(self, kKKDockKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self addSubview:box];
    }
    box.hidden = NO;
    // 底栏整体下移：先把上次的位移清掉再量位置，最后一起往下挪
    CGFloat dockOff = KKD(@"DockOffset");
    globe.transform = CGAffineTransformIdentity; mic.transform = CGAffineTransformIdentity;
    CGFloat left = 12, right = W - 12;
    CGFloat cy = 22;
    // 对齐到地球图标本身的中心（按钮的点击区域比图标高，用它的中心会偏下）
    CGFloat (^glyphY)(UIView *) = ^CGFloat(UIView *c) {
        UIView *best = nil;
        NSMutableArray *q = [NSMutableArray arrayWithObject:c];
        while (q.count) {
            UIView *v = q.firstObject; [q removeObjectAtIndex:0];
            if (v != c && !v.hidden && v.bounds.size.width > 4 && v.bounds.size.height > 4 &&
                (([v isKindOfClass:UIImageView.class] && ((UIImageView *)v).image) || v.layer.contents)) { best = v; break; }
            [q addObjectsFromArray:v.subviews];
        }
        UIView *t = best ?: c;
        return CGRectGetMidY([t convertRect:t.bounds toView:self]);
    };
    BOOL haveY = NO;
    if (globe) { CGRect f = [globe convertRect:globe.bounds toView:self]; if (!globe.hidden) left = CGRectGetMaxX(f) + 4; cy = glyphY(globe); haveY = YES; }
    if (mic && !mic.hidden) { CGRect f = [mic convertRect:mic.bounds toView:self]; right = CGRectGetMinX(f) - 4; if (!haveY) cy = glyphY(mic); }
    CGFloat avail = MAX(0, right - left);
    NSUInteger n = box.buttons.count;
    NSUInteger slots = MIN((NSUInteger)per, MAX(n, (NSUInteger)1));
    CGFloat bw = avail / slots;
    CGFloat h = 40;
    box.frame = CGRectMake(left, cy - h / 2 + dockOff, avail, h);
    if (dockOff != 0) { CGAffineTransform t = CGAffineTransformMakeTranslation(0, dockOff); globe.transform = t; mic.transform = t; }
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

static BOOL KKIsFuncKey(UIKBTree *key, UIKBTree *kp) {
    NSString *k = KKKeyID(key);
    if ([@[@"shift", @"delete", @"more", @"globe", @"emoji", @"dictation", @"return"] containsObject:k ?: @""]) return YES;
    if ([k isEqualToString:@"space"]) {
        NSString *n = [kp respondsToSelector:@selector(name)] ? kp.name : @"";
        for (NSString *z in @[@"Pinyin", @"Chinese", @"Zhuyin", @"Cangjie", @"Stroke", @"Wubi", @"Shuangpin"]) if ([n rangeOfString:z options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
        return NO;
    }
    if (!k) {
        NSString *name = [key respondsToSelector:@selector(name)] ? key.name : @"";
        if ([name containsString:@"Key"] || [name containsString:@"Dismiss"]) return YES;
    }
    return NO;
}

// 生成按键渐变：优先用 UIKBColorGradient(UIColor)，绕开 gradientWithFlatColor 的字符串解析
static UIKBGradient *KKKeyGradient(NSString *rgbaStr) {
    UIColor *c = KKHexColor(rgbaStr);   // 支持 #RRGGBBAA
    if (!c) {
        // rgba(...) 字符串自行解析成 UIColor
        NSString *in = [[rgbaStr stringByReplacingOccurrencesOfString:@"rgba(" withString:@""] stringByReplacingOccurrencesOfString:@")" withString:@""];
        NSArray *pc = [in componentsSeparatedByString:@","];
        if (pc.count == 4) c = [UIColor colorWithRed:[pc[0] doubleValue]/255.0 green:[pc[1] doubleValue]/255.0 blue:[pc[2] doubleValue]/255.0 alpha:[pc[3] doubleValue]];
    }
    if (!c) return nil;
    Class cgClass = objc_getClass("UIKBColorGradient");
    if (cgClass && [cgClass respondsToSelector:@selector(gradientWithUIColor:)]) {
        UIKBGradient *g = [cgClass gradientWithUIColor:c];
        if (g) return g;
    }
    return [%c(UIKBGradient) gradientWithFlatColor:rgbaStr];
}

// 递归给 traits 及其所有变体上色（iOS15 按键可能用 variantTraits 渲染）
static void KKColorTraitsTree(UIKBRenderTraits *t, UIKBGradient *g, NSMutableSet *seen) {
    if (!t || [seen containsObject:t]) return;
    [seen addObject:t];
    t.backgroundGradient = g;
    if ([t respondsToSelector:@selector(setLayeredBackgroundGradient:)]) t.layeredBackgroundGradient = g;
    if ([t respondsToSelector:@selector(setForceOpacity:)]) [(id)t setForceOpacity:YES];
    if ([t respondsToSelector:@selector(setControlOpacities:)]) [t setControlOpacities:NO];
    if ([t respondsToSelector:@selector(setHashString:)]) t.hashString = [NSString stringWithFormat:@"%@|kk%lx", t.hashString ?: @"", (unsigned long)g.hash];
    if ([t respondsToSelector:@selector(variantTraits)]) KKColorTraitsTree([t variantTraits], g, seen);
    if ([t respondsToSelector:@selector(highlightedVariantTraits)]) KKColorTraitsTree([t highlightedVariantTraits], g, seen);
}

static void KKApplyKeyTraits(UIKBRenderFactory *f, UIKBRenderTraits *t, UIKBTree *key, UIKBTree *kp) {
    if (!t || !KKOn()) return;
    if (YES) {   // iOS 26 按键风格常开（内置主题依赖这个风格）；悬浮卡片另由 Style26 控制
        // iOS 26 风格：半透明按键、没有底部阴影、一圈很淡的高光边
        @try {
            BOOL light26 = [f respondsToSelector:@selector(renderConfig)] ? f.renderConfig.lightKeyboard : YES;
            BOOL fn = KKIsFuncKey(key, kp);
            NSString *bg = light26 ? (fn ? @"rgba(255,255,255,0.420000)" : @"rgba(255,255,255,0.780000)")
                                   : (fn ? @"rgba(255,255,255,0.160000)" : @"rgba(255,255,255,0.260000)");
            // 内置主题：字符键 / 功能键 / 文字，浅色和深色各一套
            NSInteger th = [KKP(@"Theme") integerValue];
            static NSArray *themes; static dispatch_once_t once;
            dispatch_once(&once, ^{ themes = @[
                @[],
                @[@"rgba(225,250,240,0.850000)", @"rgba(160,225,200,0.550000)", @"rgba(20,80,60,1.000000)", @"rgba(90,205,165,1.000000)", @"rgba(60,150,120,1.000000)", @"rgba(200,255,235,1.000000)"],   // 薄荷
                @[@"rgba(240,232,255,0.850000)", @"rgba(190,170,240,0.550000)", @"rgba(70,40,130,1.000000)", @"rgba(155,125,255,1.000000)", @"rgba(115,88,205,1.000000)", @"rgba(232,218,255,1.000000)"],   // 暮光
                @[@"rgba(255,236,242,0.880000)", @"rgba(245,180,200,0.550000)", @"rgba(140,40,80,1.000000)", @"rgba(255,145,185,1.000000)", @"rgba(212,102,142,1.000000)", @"rgba(255,222,236,1.000000)"],   // 樱粉
                @[@"rgba(230,242,255,0.880000)", @"rgba(160,200,245,0.550000)", @"rgba(20,60,120,1.000000)", @"rgba(105,172,255,1.000000)", @"rgba(72,132,212,1.000000)", @"rgba(218,236,255,1.000000)"],   // 海蓝
                @[@"rgba(250,242,230,0.900000)", @"rgba(215,190,160,0.600000)", @"rgba(90,60,35,1.000000)", @"rgba(212,178,138,1.000000)", @"rgba(172,142,106,1.000000)", @"rgba(250,236,216,1.000000)"],   // 奶咖
                @[@"rgba(60,60,66,0.850000)", @"rgba(30,30,34,0.700000)", @"rgba(255,255,255,1.000000)", @"rgba(72,72,78,1.000000)", @"rgba(42,42,46,1.000000)", @"rgba(255,255,255,1.000000)"]];   // 墨黑
            });
            if (th > 0 && th < (NSInteger)themes.count) {
                NSArray *tc = themes[th]; NSInteger o = light26 ? 0 : 3;
                bg = tc[o + (fn ? 1 : 0)];
                // 微调：按键浓度（透明度倍数）
                double mul = KKD(fn ? @"ThemeFuncAlpha" : @"ThemeCharAlpha") / 100.0;
                if (mul <= 0) mul = 1;
                NSRange rc = [bg rangeOfString:@"," options:NSBackwardsSearch];
                if (rc.location != NSNotFound) {
                    double a = [[bg substringFromIndex:rc.location + 1] doubleValue] * mul;
                    bg = [NSString stringWithFormat:@"%@,%f)", [bg substringToIndex:rc.location], MIN(MAX(a, 0.02), 1.0)];
                }
                NSString *tf = tc[o + 2];
                t.symbolStyle.textColor = tf; t.symbolStyle.textOpacity = 1; t.fallbackSymbolStyle.textColor = tf;
                for (UIKBTextStyle *st in t.secondarySymbolStyles) st.textColor = tf;
            }
            NSString *LD26 = light26 ? @"L" : @"D";
            // 主题优先：选了内置主题(th>0)时，忽略自定义配色覆盖，保证主题色一定生效
            NSString *cbg = (KKB(@"ColorsEnabled") && th == 0) ? KKKBColorString(KKS([NSString stringWithFormat:@"%@Bg%@", fn ? @"Func" : @"Char", LD26])) : nil;
            NSString *cfg = (KKB(@"ColorsEnabled") && th == 0) ? KKKBColorString(KKS([NSString stringWithFormat:@"%@Fg%@", fn ? @"Func" : @"Char", LD26])) : nil;
            if (cbg) bg = cbg;
            if (cfg) { t.symbolStyle.textColor = cfg; t.symbolStyle.textOpacity = 1; t.fallbackSymbolStyle.textColor = cfg; for (UIKBTextStyle *st in t.secondarySymbolStyles) st.textColor = cfg; }
            // 按键图是画在不透明底上的：半透明色会变成黑色，这里先和键盘底色混成不透明色
            {
                NSString *in = [[bg stringByReplacingOccurrencesOfString:@"rgba(" withString:@""] stringByReplacingOccurrencesOfString:@")" withString:@""];
                NSArray *pc = [in componentsSeparatedByString:@","];
                if (pc.count == 4 && [pc[3] doubleValue] < 0.999) {
                    double a = [pc[3] doubleValue], base[3] = {light26 ? 208 : 44, light26 ? 211 : 44, light26 ? 217 : 50};
                    int rgb[3];
                    for (int i = 0; i < 3; i++) rgb[i] = (int)lround([pc[i] doubleValue] * a + base[i] * (1 - a));
                    bg = [NSString stringWithFormat:@"rgba(%d,%d,%d,1.000000)", rgb[0], rgb[1], rgb[2]];
                }
            }
            UIKBGradient *g = KKKeyGradient(bg);
            gDiagGradOK = g ? @"有" : @"nil";
            if (g) KKColorTraitsTree(t, g, [NSMutableSet set]);
            NSMutableArray *keep = [NSMutableArray array];
            for (id e in t.renderEffects ?: @[]) if (![e isKindOfClass:%c(UIKBShadowEffect)] && ![e isKindOfClass:%c(UIKBEdgeEffect)]) [keep addObject:e];
            [t removeAllRenderEffects];
            for (id e in keep) [t addRenderEffect:e];
            id ee = [%c(UIKBEdgeEffect) effectWithColor:(light26 ? @"rgba(255,255,255,0.700000)" : @"rgba(255,255,255,0.180000)") edges:15 inset:0 weight:0.5];
            if (ee) [t addRenderEffect:ee];
            gDiagKeyColor = bg;  // 诊断：记录最终按键色
        if ([t respondsToSelector:@selector(hashString)]) t.hashString = [NSString stringWithFormat:@"%@|%@", t.hashString ?: @"", gLookSig];
        } @catch (NSException *e) {}
        return;
    }
    BOOL colors = KKB(@"ColorsEnabled"), texture = KKB(@"TextureKeys");
    if (!colors && !texture) return;
    BOOL light = [f respondsToSelector:@selector(renderConfig)] ? f.renderConfig.lightKeyboard : YES;
    NSString *LD = light ? @"L" : @"D";
    BOOL func = KKIsFuncKey(key, kp);
    @try {
        if (colors) {
            NSString *bg = KKKBColorString(KKS([NSString stringWithFormat:@"%@Bg%@", func ? @"Func" : @"Char", LD]));
            NSString *fg = KKKBColorString(KKS([NSString stringWithFormat:@"%@Fg%@", func ? @"Func" : @"Char", LD]));
            if (bg) {
                UIKBGradient *g = [%c(UIKBGradient) gradientWithFlatColor:bg];
                if (g) { t.backgroundGradient = g; if (t.layeredBackgroundGradient) t.layeredBackgroundGradient = g; }
            }
            if (fg) {
                t.symbolStyle.textColor = fg; t.symbolStyle.textOpacity = 1;
                t.fallbackSymbolStyle.textColor = fg;
                for (UIKBTextStyle *st in t.secondarySymbolStyles) st.textColor = fg;
            }
        }
        // 阴影：0 跟随系统 1 关闭 2 自定义；质感按键默认加一点描边和阴影
        NSInteger sm = colors ? [KKP(@"ShadowMode") integerValue] : 0;
        double sw = colors ? KKD(@"StrokeW") : 0;
        if (texture && sw <= 0) sw = 0.5;
        if (sm != 0 || sw > 0 || texture) {
            NSMutableArray *keep = [NSMutableArray array];
            for (id e in t.renderEffects ?: @[]) {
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
        // 键盘缓存按 hashString 存图：带上外观指纹，改设置后不会拿到旧图
        if ([t respondsToSelector:@selector(hashString)]) t.hashString = [NSString stringWithFormat:@"%@|%@", t.hashString ?: @"", gLookSig];
    } @catch (NSException *e) {}
}

%group Look
%hook UIKBRenderFactory
- (id)traitsForKey:(id)key onKeyplane:(id)kp {
    id t = %orig;
    KKApplyKeyTraits((UIKBRenderFactory *)self, t, key, kp);
    return t;
}
- (double)keyCornerRadius {
    double r = %orig;
    if (KKOn() && KKB(@"KeyRound")) return MAX(r, 10);
    if (KKOn() && KKB(@"KeyRound")) return MAX(r, 8.5);
    return r;
}
%end

// 键盘背景：玻璃质感 = 圆角半透明面板；配色里设了键盘底色 = 纯色背景
static const void *kKKPanelKey = &kKKPanelKey;
%hook UIKBInputBackdropView
- (void)layoutSubviews {
    %orig;
    self.clipsToBounds = NO;
    UIView *panel = objc_getAssociatedObject(self, kKKPanelKey);
    BOOL glass = KKOn() && (KKB(@"Glass") || YES);   // iOS 26 风格面板常开
    BOOL s26 = KKOn() && YES;   // iOS 26 悬浮卡片风格常开（两边留白是正常外观）
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    NSString *bgHex = (KKOn() && KKB(@"ColorsEnabled")) ? KKS(dark ? @"KbBgD" : @"KbBgL") : @"";
    UIColor *bg = KKHexColor(bgHex);
    // 长按地球弹出的输入法列表等小弹窗也用这个背景类：只处理整块键盘，不动弹窗
    if (self.bounds.size.width < UIScreen.mainScreen.bounds.size.width * 0.9) { glass = NO; bg = nil; }
    if (!glass && !bg) {
        if (panel) { [panel removeFromSuperview]; objc_setAssociatedObject(self, kKKPanelKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); for (UIView *v in self.subviews) v.alpha = 1; }
        return;
    }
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
        objc_setAssociatedObject(self, kKKPanelKey, panel, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (panel.superview != self) [self addSubview:panel];
    if (!gBackdrops) gBackdrops = [NSHashTable weakObjectsHashTable];
    [gBackdrops addObject:self];
    for (UIView *v in self.subviews) if (v != panel) v.alpha = 0;   // 藏起系统背景
    [self bringSubviewToFront:panel];
    CGRect b = self.bounds;
    UIView *ev = [panel viewWithTag:1], *tint = [panel viewWithTag:2];
    ev.hidden = !glass;
    if (glass) {
        // 整块圆角玻璃：上方有工具栏时顶部直角接上去，底部贴屏幕边
        // App 自己的输入附件栏（比如 Safari 的「完成」条）在上面时也直接接上去，不留圆角缺口
        // 在键盘窗口里找：有没有别的条（App 的附件栏）正好贴在键盘顶上
        BOOL appAcc = NO;
        UIView *host = self.superview;
        while (host && ![NSStringFromClass(host.class) containsString:@"InputSetHostView"]) host = host.superview;
        if (host && self.window) {
            CGFloat top = [self convertRect:self.bounds toView:nil].origin.y;
            NSMutableArray *q = [host.subviews mutableCopy];
            int guard = 0;
            while (q.count && guard++ < 200 && !appAcc) {
                UIView *v = q.firstObject; [q removeObjectAtIndex:0];
                if (v.hidden || v.alpha < 0.05 || [v isDescendantOfView:self]) continue;
                if (![self isDescendantOfView:v]) {
                    CGRect f = [v convertRect:v.bounds toView:nil];
                    if (f.size.height > 20 && f.size.width > 100 && fabs(CGRectGetMaxY(f) - top) < 3) { appAcc = YES; break; }
                }
                [q addObjectsFromArray:v.subviews];   // 附件栏常包在一个大容器里，要往里找
            }
        }
        // 再用系统给的键盘整体位置兜底：键盘整体顶边比这块面板高，说明上面还有别的条
        if (!appAcc && !CGRectIsEmpty(gKBFrame) && self.window) {
            CGFloat myTop = [self convertRect:self.bounds toView:nil].origin.y;
            if (gKBFrame.origin.y < myTop - 3 && !(gToolbarShowing && !gToolbarHidden)) appAcc = YES;
            if (KKEmbedMode() && gKBFrame.origin.y < myTop - 3) appAcc = YES;
        }
        BOOL joined = (gToolbarShowing && !gToolbarHidden) || appAcc;
        gDiagBD = [NSString stringWithFormat:@"面板顶%.0f 键盘顶%.0f 宿主%d 接上%d", self.window ? [self convertRect:self.bounds toView:nil].origin.y : -1, gKBFrame.origin.y, host != nil, joined];
        panel.frame = CGRectMake(0, joined ? -1 : 0, b.size.width, b.size.height + (joined ? 1 : 0) + 40);   // 铺满屏幕宽
        panel.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        panel.layer.cornerRadius = (joined || !KKTopRound()) ? 0 : 22;   // 很多 App 键盘后面是黑的，默认直角
        if (s26) {
            // iOS 26：整块键盘（连候选栏）是一张悬浮的圆角玻璃卡片，四边留缝
            CGFloat top = 0;
            UIView *av = gAV;
            if (av.window && av.window == self.window) {
                CGFloat t0 = [av convertRect:av.bounds toView:self].origin.y;
                if (t0 < 0 && t0 > -260) top = t0;
                id abd = [av respondsToSelector:@selector(backdropView)] ? [av valueForKey:@"backdropView"] : nil;
                if ([abd isKindOfClass:UIView.class]) ((UIView *)abd).alpha = 0;
                av.layer.cornerRadius = 0; av.clipsToBounds = NO;
            }
            if (joined) top = MAX(top, 0);
            panel.frame = CGRectMake(5, top + 4, b.size.width - 10, b.size.height - top - 4 - 4);
            panel.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
            panel.layer.cornerRadius = 30;
            panel.layer.borderWidth = 0.5;
            panel.layer.borderColor = [UIColor colorWithWhite:1 alpha:dark ? 0.15 : 0.6].CGColor;
            if (host) host.backgroundColor = UIColor.clearColor;
        } else { panel.layer.borderWidth = 0; }
        // 一路往上把祖先视图的圆角去掉（有的系统容器自带圆角，角上会漏出黑底），顺便记进调试信息
        if (!KKTopRound()) {
            NSMutableString *rd = [NSMutableString string];
            for (UIView *a = self; a && ![a isKindOfClass:UIWindow.class]; a = a.superview) {
                if (a.layer.cornerRadius > 0.5) { [rd appendFormat:@"%@=%.0f ", NSStringFromClass(a.class), a.layer.cornerRadius]; a.layer.cornerRadius = 0; }
                if (a.layer.mask) { [rd appendFormat:@"%@有遮罩 ", NSStringFromClass(a.class)]; }
            }
            // 候选栏自己的背景也查一下
            UIView *av = gAV;
            for (UIView *a = av; a && ![a isKindOfClass:UIWindow.class]; a = a.superview)
                if (a.layer.cornerRadius > 0.5) { [rd appendFormat:@"%@=%.0f ", NSStringFromClass(a.class), a.layer.cornerRadius]; a.layer.cornerRadius = 0; }
            for (UIView *c in av.subviews) if (c.layer.cornerRadius > 0.5 && c.bounds.size.width > 200) { [rd appendFormat:@"%@=%.0f ", NSStringFromClass(c.class), c.layer.cornerRadius]; c.layer.cornerRadius = 0; }
            if (rd.length) gDiagRound = rd;
        }
        // 键盘背后那层宿主默认是黑的，系统某些圆角/缝隙会漏出来：直角模式下给它铺上和键盘一样的底色
        if (host && !KKTopRound() && !s26) host.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            return tc.userInterfaceStyle == UIUserInterfaceStyleDark ? [UIColor colorWithWhite:0.17 alpha:1] : [UIColor colorWithRed:0.82 green:0.835 blue:0.86 alpha:1];
        }];
        ev.frame = panel.bounds; tint.frame = panel.bounds;
        KKStyleGlassTint(tint, self.traitCollection);
    } else {
        panel.frame = b; panel.layer.cornerRadius = 0;
        ev.frame = panel.bounds; tint.frame = panel.bounds;
        tint.backgroundColor = bg;
    }
}
%end
%end

#pragma mark - 初始化

static NSString *gEmbedSig;
static NSString *KKEmbedSig(void) { return [NSString stringWithFormat:@"%@|%@|%@|%@", KKP(@"ToolbarPos"), KKP(@"ToolbarEnabled"), KKP(@"ToolbarRows"), KKP(@"Enabled")]; }
static void KKPrefsChanged(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef ui) {
    NSString *oldLook = gLookSig;
    BOOL fromNotify = (n != NULL);
    KKLoadPrefs();
    gPrefsGen++;
    if (![oldLook isEqualToString:gLookSig]) dispatch_async(dispatch_get_main_queue(), ^{ @try { [[%c(UIKeyboardCache) sharedInstance] purge]; } @catch (NSException *e) {} });
    dispatch_async(dispatch_get_main_queue(), ^{
        for (KKToolbar *t in gToolbars.allObjects) [t setNeedsLayout];
        for (UIView *v in gBackdrops.allObjects) [v setNeedsLayout];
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

%ctor {
    @autoreleasepool {
        NSString *bid = NSBundle.mainBundle.bundleIdentifier ?: @"";
        gSB = [bid isEqualToString:@"com.apple.springboard"];
        gUnsandboxed = gSB || [bid isEqualToString:@"com.apple.Preferences"];
        KKLoadPrefs();
        gEmbedSig = KKEmbedSig();
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, KKPrefsChanged, CFSTR(KKNOTIFY), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        %init(App);
        %init(Swipe);
        %init(Dock);
        %init(Look);
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { KKReloadIfStale(); }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillShowNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { KKReloadIfStale(); }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillChangeFrameNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            gKBFrame = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
            dispatch_async(dispatch_get_main_queue(), ^{ for (UIView *v in gBackdrops.allObjects) [v setNeedsLayout]; });
        }];
        Class wk = objc_getClass("WKContentView");
        if (!wk) { [[NSBundle bundleWithPath:@"/System/Library/Frameworks/WebKit.framework"] load]; wk = objc_getClass("WKContentView"); }
        if (wk) %init(Web, WKContentView = wk);
        Class tav = objc_getClass("TUISystemInputAssistantView");
        if (!tav) { [[NSBundle bundleWithPath:@"/System/Library/PrivateFrameworks/TextInputUI.framework"] load]; tav = objc_getClass("TUISystemInputAssistantView"); }
        if (tav && objc_getClass("UISystemInputAssistantViewController")) %init(Assist, TUISystemInputAssistantView = tav);
        if (objc_getClass("UIInputViewSet")) %init(InputSet);
        %init(CandFont);
        // 键盘在屏幕上时每 0.12 秒看一眼有没有在组字，决定候选栏收不收
        static NSTimer *idleTimer;
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardDidShowNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            [idleTimer invalidate];
            if (!KKEmbedMode()) return;
            idleTimer = [NSTimer scheduledTimerWithTimeInterval:0.12 repeats:YES block:^(NSTimer *t) { KKUpdateIdle(); }];
            KKUpdateIdle();
        }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillHideNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            [idleTimer invalidate]; idleTimer = nil;
        }];
        // 键盘弹出时候选栏高度没算上（App 先弹键盘后设焦点）：等弹完补算一次，每个输入框只补一次
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardDidShowNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (!KKEmbedWanted()) return;
                int before = gDbgEmbOK;
                UIResponder *r = KKInputResponder();
                static const void *kTried = &kTried;
                if (!r || objc_getAssociatedObject(r, kTried)) return;
                // 已经有可见的嵌入工具栏就不用补
                for (KKToolbar *t in gToolbars.allObjects) if (t.embedded && !t.hidden && t.window) return;
                (void)before;
                objc_setAssociatedObject(r, kTried, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [r reloadInputViews];
            });
        }];
        // 诊断：开着调试时每次弹键盘都把关键数据贴在屏幕上方 8 秒，方便截图
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardDidShowNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            if (!KKB(@"Debug") || gSB) return;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                NSString *ver = [[NSBundle bundleWithPath:@"/Library/PreferenceBundles/KeyKitPrefs.bundle"] objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"?";
                KKDiag([NSString stringWithFormat:@"KeyKit %@ %@ 位置%@ 收%d坏%d 嵌%d/%d/%d\n附件: %@\n候选栏: %@\n面板: %@\n圆角: %@", KKVERSION, bid, KKP(@"ToolbarPos"), gIdleCollapsed, gAutoHideBroken, gDbgEmbH, gDbgEmbL, gDbgEmbOK, gDiagAcc, gDiagAV, [NSString stringWithFormat:@"%@ 键%@ 渐变%@", gDiagBD, gDiagKeyColor, gDiagGradOK], gDiagRound]);
                (void)ver;
            });
        }];
        // 调试：每个 App 第一次弹键盘时提示加载状态（设置里可关）
        __block id obs = nil;
        obs = [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardDidShowNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            if (obs) { [[NSNotificationCenter defaultCenter] removeObserver:obs]; obs = nil; }
            if (!KKB(@"Debug")) return;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                NSString *fr = NSStringFromClass([KKFirstResponder() class]) ?: @"无";
                KKToast([NSString stringWithFormat:@"KeyKit 已加载 %@ 设置:%@\n总开关%@ 输入框:%@ 栏:%d 键盘:%d%@ Dock:%d%@ 嵌:%d/%d/%d",
                    bid, gUnsandboxed ? @"直读" : (gPrefsFileOK ? [NSString stringWithFormat:@"镜像%lu项", (unsigned long)gPrefs.count] : @"镜像读不到"), KKOn() ? @"开" : @"关", fr, gDbgAcc, gDbgStar, %c(UIKeyboardLayoutStar) ? @"" : @"(无类)", gDbgDock, %c(UIKeyboardDockView) ? @"" : @"(无类)", gDbgEmbH, gDbgEmbL, gDbgEmbOK]);
            });
        }];
    }
}
