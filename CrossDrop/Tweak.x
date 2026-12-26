#include <notify.h>
#include <roothide.h>
// DragToWeChat — 相册一指拖图到微信
// 相册端：拖动时停在屏幕左/右边缘 0.5s → 自动打开微信（拖拽不断）
// 微信端：拖着悬停会话 0.7s 打开；悬停左上返回 / 底栏标签切换；松手 → 粘贴到输入框，等用户确认发送
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <substrate.h>
#include "DTWCfg.h"

@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (BOOL)openApplicationWithBundleID:(NSString *)bid;
@end

static NSString *const kWX = @"com.tencent.xin";
static BOOL gIsWeCom, gIsQQ;
#define DTWOther (gIsWeCom || gIsQQ)
static NSString *DTWWWInfo(UIWindow *w, CGPoint p);
static NSString *DTWWinList(UIWindow *w);
static void DTWLoadItemsAny(id<UIDropSession> s, void (^done)(NSArray *items));
static NSString *DTWDockKind(void);
static UIWindow *DTWRealWin(UIWindow *w);
static NSString *DTWProps(Class c, NSArray *keys);

static NSString *gFileWhy, *gWWFileName;
#pragma mark - 通用

static UIWindow *DTWKeyWindow(void) {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) if (w.isKeyWindow) return w;
    }
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if ([s isKindOfClass:UIWindowScene.class] && ((UIWindowScene *)s).windows.count)
            return ((UIWindowScene *)s).windows.firstObject;
    }
    return nil;
}

static void DTWToast(UIView *host, NSString *msg) {
    if (!host) host = DTWKeyWindow();
    if (!host) return;
    UILabel *l = [UILabel new];
    l.text = msg; l.numberOfLines = 0;
    l.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    l.textColor = UIColor.whiteColor; l.textAlignment = NSTextAlignmentCenter;
    l.backgroundColor = [UIColor colorWithWhite:0 alpha:0.78];
    l.layer.cornerRadius = 12; l.clipsToBounds = YES;
    CGSize sz = [l sizeThatFits:CGSizeMake(host.bounds.size.width - 80, 200)];
    l.frame = CGRectMake(0, 0, sz.width + 28, sz.height + 18);
    l.center = CGPointMake(host.bounds.size.width / 2, host.bounds.size.height * 0.42);
    l.userInteractionEnabled = NO;
    [host addSubview:l];
    [UIView animateWithDuration:0.3 delay:3.5 options:0 animations:^{ l.alpha = 0; }
                     completion:^(BOOL f) { [l removeFromSuperview]; }];
}


#pragma mark - 拖拽时底部选 App
@interface UIImage (DTWIcon)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)b format:(int)f scale:(CGFloat)s;
@end
static NSArray *DTWAllDock(void) {
    static NSArray *all;
    if (!all) all = @[
        @[@"微信", @"com.tencent.xin", @"weixin://"],
        @[@"企业微信", @"com.tencent.ww", @"wxwork://"],
        @[@"企微收藏", @"com.tencent.ww", @"__wwfav", @"star.fill"],
        @[@"企微微盘", @"com.tencent.ww", @"__wwdisk", @"externaldrive.fill"],
        @[@"QQ", @"com.tencent.mqq", @"mqq://"],
        @[@"文件", @"com.apple.DocumentsApp", @"shareddocuments://"],
        @[@"Filza", @"com.tigisoftware.Filza", @"filza://"],
        @[@"备忘录", @"com.apple.mobilenotes", @"mobilenotes://"],
        @[@"相册", @"com.apple.mobileslideshow", @"photos-redirect://"],
        @[@"信息", @"com.apple.MobileSMS", @"sms://"],
        @[@"Sileo", @"org.coolstar.SileoStore", @"__sileo"], // 松手在上面：把 .deb 交给 Sileo 打开安装页（用户 2026-12-27）
    ];
    return all;
}
static NSString *DTWDockKey(NSArray *x) { return [x[2] hasPrefix:@"__ww"] ? [@"dock" stringByAppendingString:x[2]] : [@"dock_" stringByAppendingString:x[1]]; }
static BOOL DTWReleaseKind(NSString *k) { return [k hasPrefix:@"__ww"] || [k isEqualToString:@"__sileo"]; } // 松在图标上才生效的目标
// 读设置开关：1=开 0=关 -1=读不到（沙盒 App 里读不到设置的偏好）
static int DTWPrefOn(NSString *key) {
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, CFSTR("com.hark.dragtowechat"));
    if (!v) return -1;
    int on = 1;
    if (CFGetTypeID(v) == CFBooleanGetTypeID()) on = CFBooleanGetValue((CFBooleanRef)v); else if (CFGetTypeID(v) == CFNumberGetTypeID()) on = [(__bridge NSNumber *)v boolValue];
    CFRelease(v);
    return on;
}
// 设置值：先读越狱根下的偏好文件（2 秒缓存），读不到再看 CFPreferences
static NSDictionary *DTWPrefsFile(void) {
    static NSDictionary *cache; static CFTimeInterval at;
    CFTimeInterval now = CACurrentMediaTime();
    if (!cache || now - at > 2) {
        at = now;
        cache = [NSDictionary dictionaryWithContentsOfFile:jbroot(@"/var/mobile/Library/Preferences/com.hark.dragtowechat.plist")]
             ?: [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.hark.dragtowechat.plist"] ?: @{};
    }
    return cache;
}
static id DTWPrefVal(NSString *key) {
    id v = DTWPrefsFile()[key];
    if (v) return v;
    CFPropertyListRef r = CFPreferencesCopyAppValue((__bridge CFStringRef)key, CFSTR("com.hark.dragtowechat"));
    return r ? (__bridge_transfer id)r : nil;
}
// SpringBoard 里：把设置压进系统通知状态，沙盒 App 读文件失败时用
static void DTWMirrorPrefs(void) {
    CFPreferencesAppSynchronize(CFSTR("com.hark.dragtowechat"));
    DTWCfgPush(^id(NSString *k) { return DTWPrefVal(k); });
}
static void DTWRespring(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef u) { // 设置里「注销」按钮
    dispatch_async(dispatch_get_main_queue(), ^{
        id svc = [objc_getClass("FBSystemService") respondsToSelector:@selector(sharedInstance)] ? [objc_getClass("FBSystemService") performSelector:@selector(sharedInstance)] : nil;
        SEL ex = NSSelectorFromString(@"exitAndRelaunch:");
        if ([svc respondsToSelector:ex]) ((void (*)(id, SEL, BOOL))objc_msgSend)(svc, ex, YES);
        else exit(0);
    });
}
static void DTWPrefsChanged(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef u) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ DTWMirrorPrefs(); }); }
static uint64_t DTWCfgBits(void) {
    static uint64_t c; static CFTimeInterval at;
    if (CACurrentMediaTime() - at > 2) { at = CACurrentMediaTime(); c = DTWCfgGet(DTW_CFG_NOTIFY); }
    return c;
}
static BOOL DTWEnabled(void) { // 总开关 + 当前 App 拖起时是否弹图标栏
    id v = DTWPrefVal(@"enabled"); uint64_t c = DTWCfgBits();
    if (DTWCfgIsOff(v) || (c & 1)) return NO;
    NSString *me = NSBundle.mainBundle.bundleIdentifier;
    NSUInteger i = [DTWCfgSrcBundles() indexOfObject:me];
    if (DTWCfgIsOff(DTWPrefVal([@"src_" stringByAppendingString:me ?: @""]))) return NO;
    if (i != NSNotFound && (c & (1ULL << DTWCfgSrcBit(i)))) return NO;
    return YES;
}
static BOOL DTWFavSrcOn(void) { // 企微收藏里拖起
    NSUInteger i = [DTWCfgSrcBundles() indexOfObject:@"__wwfav"];
    return !DTWCfgIsOff(DTWPrefVal(@"src___wwfav")) && !(DTWCfgBits() & (1ULL << DTWCfgSrcBit(i)));
}
static double DTWTime(NSString *key, double def, int shift) {
    id v = DTWPrefVal(key);
    if (v && [v respondsToSelector:@selector(doubleValue)] && [v doubleValue] > 0.05) return [v doubleValue];
    uint64_t c = DTWCfgBits();
    if (c >> 63) { uint64_t t = (c >> shift) & 0xFF; if (t) return t / 10.0; }
    return def;
}
static double DTWScrollSpeed(void) { return DTWTime(@"scroll_speed", 1.0, 40); }
static BOOL DTWScrollOn(void) { return !DTWCfgIsOff(DTWPrefVal(@"scroll")) && !(DTWCfgBits() & (1ULL << 48)); }
static double DTWHoverOpen(void) { return DTWTime(@"hover_open", 0.7, 8); }
static double DTWHoverDock(void) { return DTWTime(@"hover_dock", 0.4, 16); }
static BOOL DTWHapticOn(void) { return !DTWCfgIsOff(DTWPrefVal(@"haptic")) && !(DTWCfgBits() & (1ULL << 24)); }
static void DTWHaptic(void) { // 松手放进去时轻震一下
    if (!DTWHapticOn()) return;
    UIImpactFeedbackGenerator *g = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [g impactOccurred];
}
static NSArray *DTWDockApps(void) {
    NSArray *all = DTWAllDock();
    NSString *me = NSBundle.mainBundle.bundleIdentifier;
    NSMutableArray *a = [NSMutableArray array];
    uint64_t mask = DTWCfgGet(DTW_OFF_NOTIFY), order = DTWCfgGet(DTW_ORDER_NOTIFY);
    CFPreferencesAppSynchronize(CFSTR("com.hark.dragtowechat"));
    NSMutableDictionary *pos = [NSMutableDictionary dictionary];
    for (NSUInteger i = 0; i < all.count; i++) {
        NSArray *x = all[i];
        if ([x[1] isEqualToString:me]) continue;
        NSString *k = DTWDockKey(x);
        BOOL off = (mask & (1ULL << i)) || DTWCfgIsOff(DTWPrefVal(k)); // 任何一处说「关」就关
        if (off) continue;
        id pv = DTWPrefVal([@"pos_" stringByAppendingString:k]);
        int p = pv ? [pv intValue] : (int)((order >> (4 * i)) & 0xF);
        if (p <= 0) p = (int)i + 1;
        pos[@(a.count)] = @(p * 100 + (int)i); // 同位次按默认顺序
        [a addObject:x];
    }
    NSArray *idx = [pos.allKeys sortedArrayUsingComparator:^NSComparisonResult(id l, id r) { return [pos[l] compare:pos[r]]; }];
    NSMutableArray *sorted = [NSMutableArray array];
    for (NSNumber *n in idx) [sorted addObject:a[n.unsignedIntegerValue]];
    return sorted;
}
static UIView *gDock; static NSArray *gDockApps; static NSInteger gDockHot = -1; static CFTimeInterval gDockHotT; static BOOL gDockFired;
static __weak UIView *gLifted;
static UIVisualEffectView *gDockBlur;
// 悬浮图标栏后面那一条虚化（上沿渐隐），突出图标栏，又不挡住上面的会话/输入框（用户 18:30）
static void DTWDockBlurFit(void) {
    UIView *d = gDock, *w = d.superview;
    if (!d || !w) { [gDockBlur removeFromSuperview]; gDockBlur = nil; return; }
    CGFloat top = d.frame.origin.y - 40;
    CGFloat bot = MIN(w.bounds.size.height, CGRectGetMaxY(d.frame) + 24); // 只虚化图标栏上下一圈，不盖住下面的输入框
    CGRect r = CGRectMake(0, top, w.bounds.size.width, bot - top);
    if (!gDockBlur) {
        gDockBlur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial]];
        gDockBlur.userInteractionEnabled = NO;
        CAGradientLayer *g = [CAGradientLayer layer];
        g.colors = @[(id)UIColor.clearColor.CGColor, (id)UIColor.blackColor.CGColor, (id)UIColor.blackColor.CGColor, (id)UIColor.clearColor.CGColor];
        gDockBlur.layer.mask = g;
    }
    if (gDockBlur.superview != w) [w insertSubview:gDockBlur belowSubview:d];
    gDockBlur.frame = r;
    CAGradientLayer *g = (CAGradientLayer *)gDockBlur.layer.mask;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    g.frame = gDockBlur.bounds; g.startPoint = CGPointMake(0.5, 0); g.endPoint = CGPointMake(0.5, 1);
    CGFloat hh = MAX(1, r.size.height); BOOL atBottom = bot >= w.bounds.size.height - 0.5;
    g.locations = @[@0, @(MIN(0.45, 40 / hh)), @(atBottom ? 1.0 : MAX(0.55, 1 - 24 / hh)), @1];
    [CATransaction commit];
}
static void DTWDockHide(void) {
    [gDockBlur removeFromSuperview]; gDockBlur = nil;
    [gDock removeFromSuperview]; gDock = nil; gDockHot = -1;
    UIView *lv = gLifted; gLifted = nil;
    if (lv) [UIView animateWithDuration:0.2 animations:^{ lv.transform = CGAffineTransformIdentity; }];
}
static BOOL gDockFull;
static id gEdgeDropAny; // 来源 App 的窗口放置代理（相册组里赋值）
static BOOL gDockHasHere; static int gDockMode, gDockShownMode; // mode 1 = 企业微信里的「存到收藏/微盘」
static BOOL DTWEnabled(void);
static void DTWHaptic(void);
static void DTWDockShowHere(UIWindow *w, CGFloat bottom, BOOL here) {
    if (!w) return;
    if (gDockMode != 1 && !DTWEnabled()) return; // 设置里关了总开关或这个 App
    if (gDock && gDock.superview == w && gDockHasHere == here && gDockShownMode == gDockMode) { if (gDockBlur) [w bringSubviewToFront:gDockBlur]; [w bringSubviewToFront:gDock]; return; }
    BOOL fired = gDock ? gDockFired : NO;
    UIView *keepLift = gLifted; gLifted = nil;
    DTWDockHide(); gDockFired = fired; gDockHasHere = here; gDockShownMode = gDockMode; gLifted = keepLift;
    gDockApps = gDockMode == 1 ? @[@[@"存到收藏", @"", @"__fav", @"star.fill"], @[@"存到微盘", @"", @"__disk", @"externaldrive.fill"]] : DTWDockApps();
    if (here) gDockApps = [@[@[@"发到这里", @"com.tencent.xin", @"__here"]] arrayByAddingObjectsFromArray:gDockApps];
    CGFloat cell = 64, pad = 10, n = gDockApps.count;
    CGFloat wid = MIN(w.bounds.size.width - 16, n * cell + pad * 2);
    cell = (wid - pad * 2) / n;
    UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    if (gDockFull) { // 铺满上移空出来的整块（含底部横条区域）
        wid = w.bounds.size.width; cell = (wid - pad * 2) / n;
        v.frame = CGRectMake(0, bottom, wid, w.bounds.size.height - bottom); // bottom 这里是上移线
        v.backgroundColor = UIColor.secondarySystemBackgroundColor; // 不透明，免得透出窗口黑底
        v.layer.cornerRadius = 0; // 上移线正好贴着图标栏顶边，圆角外面会露出窗口黑底，所以不要圆角
    } else {
        v.frame = CGRectMake((w.bounds.size.width - wid) / 2, bottom - 86, wid, 82);
        v.layer.cornerRadius = 22;
        v.effect = nil; v.backgroundColor = UIColor.clearColor; // 悬浮底栏背景透明（用户 18:23）；图标文字加阴影保证看得清
    }
    v.clipsToBounds = YES; v.userInteractionEnabled = NO;
    for (NSInteger i = 0; i < n; i++) {
        NSArray *ap = gDockApps[i];
        UIView *c = [[UIView alloc] initWithFrame:CGRectMake(pad + i * cell, gDockFull ? 4 : 6, cell, 72)];
        c.tag = 100 + i;
        CGFloat isz = MIN(46, cell - 8);
        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake((cell - isz) / 2, 4 + (46 - isz), isz, isz)];
        UIImage *im = nil;
        UIImage *own = nil; // 收藏/微盘：彩色图标（随包装在越狱根目录），读不到再用系统符号
        if ([ap[2] isEqualToString:@"__wwfav"]) own = [UIImage imageWithContentsOfFile:jbroot(@"/Library/Application Support/CrossDrop/fav.png")]; // 仿企微收藏的彩色立方体；微盘保持原来的蓝色符号
        if (own) { im = own; iv.contentMode = UIViewContentModeScaleAspectFill; }
        else if (ap.count > 3) { im = [UIImage systemImageNamed:ap[3] withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:26]]; iv.contentMode = UIViewContentModeCenter; iv.tintColor = [ap[2] isEqualToString:@"__wwfav"] ? UIColor.systemOrangeColor : UIColor.systemBlueColor; /* 收藏橙色、微盘蓝色 */ iv.backgroundColor = UIColor.secondarySystemBackgroundColor; }
        else if ([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)])
            @try { im = [UIImage _applicationIconImageForBundleIdentifier:ap[1] format:2 scale:UIScreen.mainScreen.scale]; } @catch (NSException *e) {}
        iv.image = im; iv.layer.cornerRadius = 11; iv.clipsToBounds = YES;
        if (!im) iv.backgroundColor = UIColor.systemGray3Color;
        [c addSubview:iv];
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(0, 52, cell, 16)];
        l.text = ap[0]; l.font = [UIFont systemFontOfSize:cell < 56 ? 10 : 11]; l.adjustsFontSizeToFitWidth = YES; l.textAlignment = NSTextAlignmentCenter; l.textColor = UIColor.labelColor;
        if (!gDockFull) { l.textColor = UIColor.whiteColor; l.font = [UIFont systemFontOfSize:l.font.pointSize weight:UIFontWeightSemibold]; l.layer.shadowColor = UIColor.blackColor.CGColor; l.layer.shadowOpacity = 0.8; l.layer.shadowRadius = 2; l.layer.shadowOffset = CGSizeZero; }
        [c addSubview:l];
        [v.contentView addSubview:c];
    }
    // 图标栏要能接住系统拖拽（松在「企微收藏/微盘」上）：开交互并挂放置区，否则放置会落到下面 App 自己的视图上
    if (gEdgeDropAny) { v.userInteractionEnabled = YES; [v addInteraction:[[UIDropInteraction alloc] initWithDelegate:gEdgeDropAny]]; }
    gDock = v; [w addSubview:v];
    if (!gDockFull) DTWDockBlurFit();
    if (!gDockFull) { v.alpha = 0; [UIView animateWithDuration:0.15 animations:^{ v.alpha = 1; }]; }
}
static void DTWDockShow(UIWindow *w, CGFloat bottom) { DTWDockShowHere(w, bottom, NO); }
// 悬浮图标栏：一开始拖就浮出来（用户 18:16）；bottom = 图标栏底边要放的位置，页面变了就跟着挪
static void DTWDockFloat(UIWindow *w, CGFloat bottom) {
    if (!gDock || gDock.superview != w) { DTWDockShow(w, bottom); return; }
    CGFloat want = bottom - 86;
    if (fabs(gDock.frame.origin.y - want) > 2) { CGRect r = gDock.frame; r.origin.y = want; gDock.frame = r; }
    if (gDockBlur) [w bringSubviewToFront:gDockBlur];
    [w bringSubviewToFront:gDock];
    DTWDockBlurFit();
}
// 微信：整页往上推一个图标栏的高度，底部空出来放图标（不盖输入框）
static void DTWDockShowLift(UIWindow *w) {
    // 上移量 = 图标栏 86 + 底部安全区；图标栏正好放在空出来的那块里（安全区下面留给横条）
    CGFloat sb = MAX(w.safeAreaInsets.bottom, 6);
    BOOL had = gDock && gDock.superview == w;
    gDockFull = YES;
    CGFloat lift = 74 + sb * 0.5; // 图标+文字 74pt，底下半个安全区给横条（原来 86+安全区 太高）
    DTWDockShowHere(w, w.bounds.size.height - lift, NO);
    gDockFull = NO;
    if (had) return;
    UIView *rv = w.rootViewController.view;
    if (!rv) return;
    gLifted = rv;
    [UIView animateWithDuration:0.2 animations:^{ rv.transform = CGAffineTransformMakeTranslation(0, -lift); }];
}
static NSString *DTWDockKind(void) { return (gDock && gDockHot >= 0 && gDockHot < (NSInteger)gDockApps.count) ? gDockApps[gDockHot][2] : nil; }
static BOOL DTWDockOnHere(void) { return gDock && gDockHot >= 0 && gDockHot < (NSInteger)gDockApps.count && [gDockApps[gDockHot][2] isEqualToString:@"__here"]; }
static void DTWOpenApp(NSArray *ap) {
    if ([ap[1] isEqualToString:@"com.apple.DocumentsApp"]) { // 告诉「文件」：这次是拖文件过来，打开后跳到「我的 iPhone」
        int tok = 0;
        if (notify_register_check("com.hark.dtw.files.local", &tok) == NOTIFY_STATUS_OK) { notify_set_state(tok, (uint64_t)time(NULL)); notify_cancel(tok); }
    }
    [UIApplication.sharedApplication openURL:[NSURL URLWithString:ap[2]] options:@{} completionHandler:^(BOOL ok) {
        if (!ok) [[objc_getClass("LSApplicationWorkspace") defaultWorkspace] openApplicationWithBundleID:ap[1]];
    }];
}
// 手指在哪个图标上；停 0.4s 返回该 App（只返回一次）
static NSArray *DTWDockHover(CGPoint pw) {
    if (!gDock || gDockFired) return nil;
    NSInteger hit = -1;
    for (UIView *c in ((UIVisualEffectView *)gDock).contentView.subviews) {
        CGRect r = [c convertRect:c.bounds toView:gDock.superview];
        if (CGRectContainsPoint(CGRectInset(r, 0, -14), pw)) { hit = c.tag - 100; break; }
    }
    if (hit != gDockHot) {
        for (UIView *c in ((UIVisualEffectView *)gDock).contentView.subviews)
            [UIView animateWithDuration:0.12 animations:^{ c.transform = (c.tag - 100 == hit) ? CGAffineTransformMakeScale(1.25, 1.25) : CGAffineTransformIdentity; }];
        gDockHot = hit; gDockHotT = CACurrentMediaTime();
        return nil;
    }
    if (hit < 0 || CACurrentMediaTime() - gDockHotT < DTWHoverDock()) return nil;
    if ([gDockApps[hit][2] hasPrefix:@"__"]) return nil; // 松手才生效
    gDockFired = YES;
    return gDockApps[hit];
}
// 进度圈（相册边缘提示 / 微信悬停提示共用）
static UIView *gRingView;
static CAShapeLayer *gRing;
static void DTWHideRing(void) { [gRingView removeFromSuperview]; gRingView = nil; gRing = nil; }
static void DTWShowRing(UIView *host, CGPoint c, CGFloat prog, NSString *text) {
    return; // 用户要求去掉悬停圈（2026-12-26 11:42），悬停计时照常
    if (!host) return;
    if (!gRingView || gRingView.superview != host) {
        DTWHideRing();
        gRingView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 64, 64)];
        gRingView.userInteractionEnabled = NO;
        gRingView.backgroundColor = [UIColor colorWithRed:0.03 green:0.76 blue:0.38 alpha:0.92];
        gRingView.layer.cornerRadius = 32;
        UILabel *l = [[UILabel alloc] initWithFrame:gRingView.bounds];
        l.tag = 77; l.textAlignment = NSTextAlignmentCenter; l.textColor = UIColor.whiteColor;
        l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        [gRingView addSubview:l];
        gRing = [CAShapeLayer layer];
        gRing.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(32, 32) radius:29
                                               startAngle:-M_PI_2 endAngle:M_PI * 1.5 clockwise:YES].CGPath;
        gRing.fillColor = UIColor.clearColor.CGColor;
        gRing.strokeColor = UIColor.whiteColor.CGColor;
        gRing.lineWidth = 4; gRing.lineCap = kCALineCapRound; gRing.strokeEnd = 0;
        [gRingView.layer addSublayer:gRing];
        [host addSubview:gRingView];
    }
    ((UILabel *)[gRingView viewWithTag:77]).text = text;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    gRing.strokeEnd = MAX(0, MIN(1, prog));
    [CATransaction commit];
    gRingView.center = c;
    [host bringSubviewToFront:gRingView];
}


#pragma mark - 来源 App 松在「企微收藏/企微微盘」：内容放进剪贴板带标记，打开企业微信，由企业微信端取出保存
static void DTWOpenApp(NSArray *ap);
static void DTWSendToWW(NSString *kind, NSArray *items) {
    NSMutableArray *pbItems = [NSMutableArray array];
    NSData *k = [kind dataUsingEncoding:NSUTF8StringEncoding];
    int i = 0;
    for (id it in items) {
        NSData *d = nil; NSString *nm = nil;
        if ([it isKindOfClass:NSURL.class]) { d = [NSData dataWithContentsOfURL:it options:NSDataReadingMappedIfSafe error:nil]; nm = [(NSURL *)it lastPathComponent]; }
        else if ([it isKindOfClass:UIImage.class]) { d = UIImagePNGRepresentation(it); nm = [NSString stringWithFormat:@"图片%d.png", ++i]; }
        else if ([it isKindOfClass:NSString.class]) { d = [(NSString *)it dataUsingEncoding:NSUTF8StringEncoding]; nm = @"文字.txt"; }
        if (!d) continue;
        [pbItems addObject:@{@"com.hark.dtw.intent": k, @"com.hark.dtw.name": [nm dataUsingEncoding:NSUTF8StringEncoding], @"com.hark.dtw.file": d}];
    }
    if (!pbItems.count) { DTWToast(nil, @"没取到可保存的内容"); return; }
    UIPasteboard.generalPasteboard.items = pbItems;
    if ([kind isEqualToString:@"__sileo"]) DTWOpenApp(@[@"Sileo", @"org.coolstar.SileoStore", @"sileo://"]);
    else DTWOpenApp(@[@"企业微信", @"com.tencent.ww", @"wxwork://"]);
}
#pragma mark - 相册端：边缘悬停打开微信

static __weak id gSession;
static NSTimer *gTimer;
static CFTimeInterval gSessionStart;
static BOOL gFired;

static void DTWStop(void) {
    [gTimer invalidate]; gTimer = nil;
    DTWHideRing();
    if (!gFired) DTWDockHide();
}

static void DTWOpenWeChat(void) {
    NSURL *u = [NSURL URLWithString:@"weixin://"];
    [UIApplication.sharedApplication openURL:u options:@{} completionHandler:^(BOOL ok) {
        if (!ok) {
            Class ws = objc_getClass("LSApplicationWorkspace");
            BOOL ok2 = [[ws defaultWorkspace] openApplicationWithBundleID:kWX];
            (void)ok2;
        }
    }];
}

static CGPoint gStartPt; static BOOL gHaveStart; static BOOL gIsPhotos;
static void DTWTick(void) {
    id s = gSession;
    if (!s || gFired || CACurrentMediaTime() - gSessionStart > 90) { DTWStop(); return; }
    UIWindow *w = DTWKeyWindow();
    if (!w) return;
    CGPoint p = [(id<UIDragSession>)s locationInView:w];
    if (!gHaveStart) { gStartPt = p; gHaveStart = YES; return; }
    if (hypot(p.x - gStartPt.x, p.y - gStartPt.y) > 20) DTWDockFloat(w, w.bounds.size.height - MAX(w.safeAreaInsets.bottom, 10));
    NSArray *ap = DTWDockHover(p);
    if (ap) {
        gFired = YES;
        DTWStop();
        DTWOpenApp(ap);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ DTWDockHide(); });
    }
}

static void DTWBegin(id session) {
    if (!session) return;
    if (session == gSession && gTimer) return;
    gSession = session; gFired = NO; gHaveStart = NO; gSessionStart = CACurrentMediaTime();
    [gTimer invalidate];
    gTimer = [NSTimer timerWithTimeInterval:0.04 repeats:YES block:^(NSTimer *t) { DTWTick(); }];
    [NSRunLoop.mainRunLoop addTimer:gTimer forMode:NSRunLoopCommonModes];
}

static void DTWEnd(id session) {
    if (session && session != gSession) return;
    gSession = nil;
    DTWStop();
}

typedef void (*DTW2)(id, SEL, id, id);
typedef void (*DTW3)(id, SEL, id, id, NSUInteger);
typedef id (*DTWR2)(id, SEL, id, id);
static NSMutableSet *gHooked;

static void DTWSawDrag(id sess) {
    // 放置端收到的：只有从本 App 自己拖起来的才算（别的 App 拖进来时，这里不弹图标栏）
    // 只有放置端会话有 localDragSession（私有类不一定声明协议，所以按方法判断）
    if ([sess respondsToSelector:@selector(localDragSession)]) { sess = [(id<UIDropSession>)sess localDragSession]; if (!sess) return; }
    DTWBegin(sess);
}

static BOOL DTWOnce(Class c, NSString *tag) {
    NSString *n = [NSString stringWithFormat:@"%@|%@", NSStringFromClass(c), tag];
    @synchronized (gHooked) {
        if ([gHooked containsObject:n]) return NO;
        [gHooked addObject:n];
    }
    return YES;
}

static NSMutableArray *gDiag;
static void DTWHookDelegateClass(Class c) {
    if (!c || !DTWOnce(c, @"drag")) return;
    [gDiag addObject:[NSString stringWithFormat:@"%@%@", NSStringFromClass(c),
        class_getInstanceMethod(c, @selector(dragInteraction:itemsForBeginningSession:)) ? @"✓" : @"✗"]];
    // 必定实现的方法：拿到 session 就开始
    {
        SEL sel = @selector(dragInteraction:itemsForBeginningSession:);
        if (class_getInstanceMethod(c, sel)) {
            __block IMP orig = NULL;
            IMP imp = imp_implementationWithBlock(^id(id me, id inter, id sess) {
                id r = orig ? ((DTWR2)orig)(me, sel, inter, sess) : nil;
                if ([r isKindOfClass:NSArray.class] && [(NSArray *)r count]) DTWSawDrag(sess);
                return r;
            });
            MSHookMessageEx(c, sel, imp, &orig);
        }
    }
    SEL sels[2] = { @selector(dragInteraction:sessionWillBegin:), @selector(dragInteraction:sessionDidMove:) };
    for (int k = 0; k < 2; k++) {
        SEL sel = sels[k];
        __block IMP orig = NULL;
        IMP imp = imp_implementationWithBlock(^(id me, id inter, id sess) {
            DTWSawDrag(sess);
            if (orig) ((DTW2)orig)(me, sel, inter, sess);
        });
        if (class_getInstanceMethod(c, sel)) MSHookMessageEx(c, sel, imp, &orig);
        else class_addMethod(c, sel, imp, "v@:@@");
    }
    {
        SEL sel = @selector(dragInteraction:session:didEndWithOperation:);
        __block IMP orig = NULL;
        IMP imp = imp_implementationWithBlock(^(id me, id inter, id sess, NSUInteger op) {
            DTWEnd(sess);
            if (orig) ((DTW3)orig)(me, sel, inter, sess, op);
        });
        if (class_getInstanceMethod(c, sel)) MSHookMessageEx(c, sel, imp, &orig);
        else class_addMethod(c, sel, imp, "v@:@@Q");
    }
}

// 备用：任何放置区收到拖拽位置更新也算（相册自己的放置区会抢在窗口前）
static void DTWHookDropDelegateClass(Class c) {
    if (!c || !DTWOnce(c, @"drop")) return;
    SEL sel = @selector(dropInteraction:sessionDidUpdate:);
    __block IMP orig = NULL;
    IMP imp = imp_implementationWithBlock(^id(id me, id inter, id sess) {
        DTWSawDrag(sess);
        return orig ? ((DTWR2)orig)(me, sel, inter, sess) : nil;
    });
    // 只挂已有的；没实现的不补（补上会返回“取消”，让别人拖进来的东西显示禁止）
    if (class_getInstanceMethod(c, sel)) MSHookMessageEx(c, sel, imp, &orig);
}

@interface DTWEdgeDrop : NSObject <UIDropInteractionDelegate>
@end
@implementation DTWEdgeDrop
// 只接自己 App 拖起来的（为了松在「企微收藏/微盘」上）；别的 App 拖进来的一律不碰，交给本 App 自己处理，否则会显示 🚫
- (BOOL)dropInteraction:(UIDropInteraction *)i canHandleSession:(id<UIDropSession>)s { return s.localDragSession != nil; }
- (UIDropProposal *)dropInteraction:(UIDropInteraction *)i sessionDidUpdate:(id<UIDropSession>)s {
    if (!s.localDragSession) return [[UIDropProposal alloc] initWithDropOperation:UIDropOperationCancel];
    DTWSawDrag(s);
    NSString *k = DTWDockKind();
    return [[UIDropProposal alloc] initWithDropOperation:DTWReleaseKind(k) ? UIDropOperationCopy : UIDropOperationCancel];
}
- (void)dropInteraction:(UIDropInteraction *)i performDrop:(id<UIDropSession>)s {
    NSString *k = DTWDockKind();
    gFired = YES; DTWStop(); DTWDockHide();
    if (!DTWReleaseKind(k)) return;
    DTWHaptic();
    DTWLoadItemsAny(s, ^(NSArray *items) { DTWSendToWW(k, items); });
}
@end
static DTWEdgeDrop *gEdgeDrop;
static void DTWAttachEdge(UIWindow *w) {
    if (!w) return;
    NSString *n = NSStringFromClass(w.class);
    if ([n containsString:@"Keyboard"] || [n containsString:@"TextEffects"]) return;
    for (id it in w.interactions)
        if ([it isKindOfClass:UIDropInteraction.class] && ((UIDropInteraction *)it).delegate == gEdgeDrop) return;
    [w addInteraction:[[UIDropInteraction alloc] initWithDelegate:gEdgeDrop]];
}

%group Photos
%hook UIDragInteraction
- (instancetype)initWithDelegate:(id)delegate {
    // 必须在 %orig 前补方法：UIKit 会在初始化时缓存 respondsToSelector
    if (delegate) DTWHookDelegateClass(object_getClass(delegate));
    return %orig;
}
%end
%hook UIView
- (void)addInteraction:(id)it {
    if ([it isKindOfClass:UIDragInteraction.class] && [(UIDragInteraction *)it delegate])
        DTWHookDelegateClass(object_getClass([(UIDragInteraction *)it delegate]));
    %orig;
}
%end
%hook UIDropInteraction
- (instancetype)initWithDelegate:(id)delegate {
    if (delegate && delegate != gEdgeDrop && ![delegate isKindOfClass:objc_getClass("DTWDropDelegate")])
        DTWHookDropDelegateClass(object_getClass(delegate));
    return %orig;
}
%end
%hook UIWindow
- (void)becomeKeyWindow { %orig; DTWAttachEdge(self); }
%end
%end

#pragma mark - 微信端：悬停打开会话、松手放输入框

static UIViewController *DTWTopVC(UIViewController *vc) {
    while (vc) {
        if (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
        else if ([vc isKindOfClass:UINavigationController.class] && ((UINavigationController *)vc).topViewController)
            vc = ((UINavigationController *)vc).topViewController;
        else if ([vc isKindOfClass:UITabBarController.class] && ((UITabBarController *)vc).selectedViewController)
            vc = ((UITabBarController *)vc).selectedViewController;
        else if ([NSStringFromClass(vc.class) containsString:@"TabBarController"]) { // 企业微信自定义标签栏
            UIViewController *pick = nil;
            for (UIViewController *c in vc.childViewControllers) if (c.isViewLoaded && c.view.window && !c.view.hidden) pick = c;
            if (!pick || pick == vc) break;
            vc = pick;
        }
        else if (DTWOther && vc.childViewControllers.count) { // 其它容器（QQ 的 DrawerViewController 侧滑抽屉等）：进屏幕上露出面积最大的那个子页
            UIViewController *pick = nil; CGFloat best = 0;
            UIWindow *w = vc.view.window;
            for (UIViewController *c in vc.childViewControllers) {
                if (!c.isViewLoaded || !c.view.window || c.view.hidden || c.view.alpha < 0.05) continue;
                CGRect r = CGRectIntersection([c.view convertRect:c.view.bounds toView:nil], w.bounds);
                CGFloat ar = CGRectIsNull(r) ? 0 : r.size.width * r.size.height;
                if (ar >= best) { best = ar; pick = c; }
            }
            if (!pick || best < w.bounds.size.width * w.bounds.size.height * 0.6) break; // 只认铺满大半屏的子页，免得钻进输入面板之类
            vc = pick;
        }
        else break;
    }
    return vc;
}

static void DTWCollectTextViews(UIView *v, NSMutableArray *out) {
    if (v.hidden || v.alpha < 0.05) return;
    if ([v isKindOfClass:UITextView.class] && ((UITextView *)v).isEditable) [out addObject:v];
    for (UIView *s in v.subviews) DTWCollectTextViews(s, out);
}

// 聊天输入框：可编辑 UITextView，矮、靠屏幕下方
static UITextView *DTWFindInput(UIViewController *vc) {
    if (!vc.isViewLoaded || !vc.view.window) return nil;
    NSMutableArray *tvs = [NSMutableArray array];
    DTWCollectTextViews(vc.view, tvs);
    UIWindow *w = vc.view.window;
    UITextView *best = nil; CGFloat bestY = -1;
    for (UITextView *tv in tvs) {
        CGRect r = [tv convertRect:tv.bounds toView:w];
        if (r.size.height > 220) continue;
        if (CGRectGetMidY(r) < w.bounds.size.height * 0.45) continue;
        if (CGRectGetMidY(r) > bestY) { bestY = CGRectGetMidY(r); best = tv; }
    }
    return best;
}


@interface DTWDropDelegate : NSObject <UIDropInteractionDelegate>
@end
static DTWDropDelegate *gDropDelegate;

static __weak UIView *gHoverTarget;
static CFTimeInterval gHoverStart;
static BOOL gHoverFired;
static __weak UITableViewCell *gLitCell;

static void DTWUnlight(void) {
    UITableViewCell *c = gLitCell;
    if (c) [c setHighlighted:NO animated:YES];
    gLitCell = nil;
}
static void DTWStopScroll(void);
static void DTWClearHover(void) {
    DTWStopScroll();
    DTWUnlight();
    gHoverTarget = nil; gHoverStart = 0; gHoverFired = NO;
    DTWHideRing();
}

static UITextView *DTWFindInput(UIViewController *vc);
static BOOL DTWIsChatVC(UIViewController *vc) {
    if (DTWOther) return vc && ([vc respondsToSelector:NSSelectorFromString(@"sm_sendFilePath:withFileName:")] || (![NSStringFromClass(vc.class) containsString:@"ListController"] && DTWFindInput(vc) != nil));
    for (Class c = vc.class; c; c = class_getSuperclass(c))
        if ([NSStringFromClass(c) containsString:@"MsgContentViewController"]) return YES;
    return NO;
}

// 按几何位置找列表行（不依赖 hitTest，头像/昵称/空白处都算）
static UIScrollView *DTWListAt(UIView *v, UIWindow *w, CGPoint p) {
    if (v.hidden || v.alpha < 0.05) return nil;
    CGRect r = [v convertRect:v.bounds toView:w];
    if (!CGRectContainsPoint(r, p)) return nil;
    for (UIView *sv in v.subviews.reverseObjectEnumerator) {
        UIScrollView *f = DTWListAt(sv, w, p);
        if (f) return f;
    }
    if ([v isKindOfClass:UITableView.class] || [v isKindOfClass:UICollectionView.class]) return (UIScrollView *)v;
    return nil;
}
static UIView *DTWCellAt(UIWindow *w, CGPoint p, int *kind) {
    UIScrollView *l = DTWListAt(w, w, p);
    if ([l isKindOfClass:UITableView.class]) {
        UITableView *tv = (UITableView *)l;
        NSIndexPath *ip = [tv indexPathForRowAtPoint:[tv convertPoint:p fromView:w]];
        UITableViewCell *c = ip ? [tv cellForRowAtIndexPath:ip] : nil;
        if (c) { *kind = 1; return c; }
    } else if ([l isKindOfClass:UICollectionView.class]) {
        UICollectionView *cv = (UICollectionView *)l;
        NSIndexPath *ip = [cv indexPathForItemAtPoint:[cv convertPoint:p fromView:w]];
        UICollectionViewCell *c = ip ? [cv cellForItemAtIndexPath:ip] : nil;
        if (c) { *kind = 2; return c; }
    }
    return nil;
}

// 找悬停目标：返回 view，kind 1=表格cell 2=集合cell 3=返回 4=底栏控件
// 找能返回的导航控制器：自己的 nav，或者往上找父控制器的（QQ 聊天页可能套在容器里）
static UINavigationController *DTWNavOf(UIViewController *vc) {
    for (UIViewController *x = vc; x; x = x.parentViewController) {
        UINavigationController *n = [x isKindOfClass:UINavigationController.class] ? (UINavigationController *)x : x.navigationController;
        if (n.viewControllers.count > 1) return n;
    }
    return vc.navigationController;
}
static UIView *DTWTargetAt(UIWindow *w, CGPoint p, int *kind) {
    *kind = 0;
    UIViewController *top = DTWTopVC(w.rootViewController);
    BOOL inChat = DTWIsChatVC(top);
    UIView *hit = [w hitTest:p withEvent:nil];
    UIControl *ctl = nil;
    for (UIView *x = hit; x; x = x.superview) {
        if (!ctl && [x isKindOfClass:UIControl.class]) ctl = (UIControl *)x;
        NSString *xn = NSStringFromClass(x.class).lowercaseString;
        if ([x isKindOfClass:UINavigationBar.class] || [xn containsString:@"navigationbar"] || [xn containsString:@"navbar"]) { // QQ 用的是自绘导航栏
            CGPoint lp = [x convertPoint:p fromView:w];
            if (lp.x < 100) { *kind = 3; return x; }
            return nil;
        }
        if ([x isKindOfClass:UITabBar.class]) {
            if (ctl) { *kind = 4; return ctl; }
            return nil;
        }
    }
    BOOL canBack = DTWNavOf(top).viewControllers.count > 1;
    if (inChat || canBack) {
        // 聊天页（或任何能返回的页）：拖到屏幕左边缘 = 返回
        if (p.x < 44) { *kind = 5; return w; }
        if (!inChat) return DTWCellAt(w, p, kind);
        return nil;
    }
    return DTWCellAt(w, p, kind);
}

static void DTWActivate(UIWindow *w, UIView *t, int kind) {
    if (kind == 1) {
        UITableView *tv = nil;
        for (UIView *x = t.superview; x; x = x.superview) if ([x isKindOfClass:UITableView.class]) { tv = (UITableView *)x; break; }
        NSIndexPath *ip = [tv indexPathForCell:(UITableViewCell *)t];
        if (ip && [tv.delegate respondsToSelector:@selector(tableView:didSelectRowAtIndexPath:)]) {
            DTWUnlight();
            [tv.delegate tableView:tv didSelectRowAtIndexPath:ip];
        }
    } else if (kind == 2) {
        UICollectionView *cv = nil;
        for (UIView *x = t.superview; x; x = x.superview) if ([x isKindOfClass:UICollectionView.class]) { cv = (UICollectionView *)x; break; }
        NSIndexPath *ip = [cv indexPathForCell:(UICollectionViewCell *)t];
        if (ip && [cv.delegate respondsToSelector:@selector(collectionView:didSelectItemAtIndexPath:)])
            [cv.delegate collectionView:cv didSelectItemAtIndexPath:ip];
    } else if (kind == 3 || kind == 5) {
        UIViewController *top = DTWTopVC(w.rootViewController);
        UINavigationController *nav = DTWNavOf(top);
        if (nav.viewControllers.count > 1) [nav popViewControllerAnimated:YES];
        else if (top.presentingViewController) [top dismissViewControllerAnimated:YES completion:nil];
    } else if (kind == 4) {
        [(UIControl *)t sendActionsForControlEvents:UIControlEventTouchUpInside];
    }
}

static CGPoint gFlickP; static CFTimeInterval gFlickT; static CFTimeInterval gLastBack;
// 拖着靠近会话列表的上/下边缘：列表自动滚动（越靠边越快）
static NSTimer *gScrollTimer; static __weak UIScrollView *gScrollList; static CGFloat gScrollSpeed;
static void DTWStopScroll(void) { [gScrollTimer invalidate]; gScrollTimer = nil; gScrollSpeed = 0; }
static BOOL DTWScrollOn(void); static double DTWScrollSpeed(void);
static void DTWAutoScroll(UIWindow *w, CGPoint p) {
    if (!DTWScrollOn()) { DTWStopScroll(); return; }
    UIViewController *top = DTWTopVC(w.rootViewController);
    UIScrollView *l = DTWIsChatVC(top) ? nil : DTWListAt(top.view, w, p);
    if (!l) { DTWStopScroll(); return; }
    CGRect r = CGRectIntersection([l convertRect:l.bounds toView:w], w.bounds);
    CGFloat vt = r.origin.y + l.adjustedContentInset.top, vb = CGRectGetMaxY(r) - l.adjustedContentInset.bottom;
    if (gDock && gDock.superview == w) vb = MIN(vb, gDock.frame.origin.y);
    CGFloat zone = 70, sp = 0;
    if (p.y < vt + zone && p.y > vt - 40) sp = -(2 + 12 * MIN(1, (vt + zone - p.y) / zone));
    else if (p.y > vb - zone && p.y < vb + 10) sp = 2 + 12 * MIN(1, (p.y - (vb - zone)) / zone);
    if (sp == 0) { DTWStopScroll(); return; }
    sp *= DTWScrollSpeed(); // 设置里的滚动速度
    gScrollList = l; gScrollSpeed = sp;
    if (gScrollTimer) return;
    gScrollTimer = [NSTimer timerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *t) {
        UIScrollView *sl = gScrollList;
        if (!sl || !sl.window || gScrollSpeed == 0) { DTWStopScroll(); return; }
        CGFloat minY = -sl.adjustedContentInset.top;
        CGFloat maxY = MAX(minY, sl.contentSize.height - sl.bounds.size.height + sl.adjustedContentInset.bottom);
        CGFloat y = MAX(minY, MIN(maxY, sl.contentOffset.y + gScrollSpeed));
        if (y == sl.contentOffset.y) return;
        sl.contentOffset = CGPointMake(sl.contentOffset.x, y);
        gHoverStart = CACurrentMediaTime(); // 滚动中不算悬停，免得误开会话
    }];
    [NSRunLoop.mainRunLoop addTimer:gScrollTimer forMode:NSRunLoopCommonModes];
}
static void DTWHover(UIWindow *w, CGPoint p) {
    DTWAutoScroll(w, p);
    // 聊天页里快速往左一甩 = 返回会话列表
    CFTimeInterval now = CACurrentMediaTime();
    if (now - gFlickT > 0.35) { gFlickP = p; gFlickT = now; }
    else if (gFlickP.x - p.x > 110 && fabs(gFlickP.y - p.y) < 80 && now - gLastBack > 1.0) {
        UIViewController *top = DTWTopVC(w.rootViewController);
        if (DTWIsChatVC(top) || DTWNavOf(top).viewControllers.count > 1) {
            gLastBack = now; gFlickT = 0;
            DTWClearHover();
            DTWActivate(w, w, 5);
            return;
        }
    }
    int kind = 0;
    UIView *t = DTWTargetAt(w, p, &kind);
    if (t != gHoverTarget) {
        DTWUnlight();
        gHoverTarget = t; gHoverStart = CACurrentMediaTime(); gHoverFired = NO;
        if (kind == 1) { [(UITableViewCell *)t setHighlighted:YES animated:YES]; gLitCell = (UITableViewCell *)t; }
    }
    if (!t || gHoverFired) { DTWHideRing(); return; }
    CGFloat prog = (CACurrentMediaTime() - gHoverStart) / (kind == 5 ? 0.4 : DTWHoverOpen());
    NSString *txt = (kind == 3 || kind == 5) ? @"返回" : (kind == 4 ? @"切换" : @"打开");
    DTWShowRing(w, CGPointMake(kind == 5 ? 60 : p.x, MAX(50, p.y - 90)), prog, txt);
    if (prog >= 1) {
        gHoverFired = YES;
        DTWHideRing();
        DTWActivate(w, t, kind);
    }
}

#pragma mark - 微信端诊断（拖拽时顶部一行小字）
static int gDEnter, gDUpd, gDDrop, gOUpd, gODrop;
static NSMutableOrderedSet *gOthers;
static NSString *gDResult = @"-";
static BOOL gDCanImg = NO, gDCanAsked = NO;
static UILabel *gDiagLabel;
static void DTWDiagShow(UIWindow *w) {
    return; // 用户要求去掉所有诊断（2026-12-26 11:38）
    if (![gDResult hasPrefix:@"没"]) return;
    if (!w) w = DTWKeyWindow();
    if (!w) return;
    if (!gDiagLabel) {
        gDiagLabel = [UILabel new];
        gDiagLabel.numberOfLines = 0; gDiagLabel.userInteractionEnabled = NO;
        gDiagLabel.font = [UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];
        gDiagLabel.textColor = UIColor.whiteColor;
        gDiagLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    }
    if (gDiagLabel.superview != w) [w addSubview:gDiagLabel];
    UIViewController *top = DTWTopVC(w.rootViewController);
    gDiagLabel.text = [NSString stringWithFormat:@"DTW 0.1.91 我方:能接图%@ 进%d 动%d 放%d | 他方:动%d 放%d\n页:%@ 结果:%@\n他方类:%@",
        gDCanAsked ? (gDCanImg ? @"✓" : @"✗") : @"?", gDEnter, gDUpd, gDDrop, gOUpd, gODrop,
        NSStringFromClass(top.class), gDResult, gOthers.count ? [gOthers.array componentsJoinedByString:@","] : @"无"];
    CGFloat wd = w.bounds.size.width - 16;
    CGSize sz = [gDiagLabel sizeThatFits:CGSizeMake(wd, 200)];
    gDiagLabel.frame = CGRectMake(8, 48, wd, sz.height + 6);
    gDiagLabel.alpha = 1;
    [w bringSubviewToFront:gDiagLabel];
    [NSObject cancelPreviousPerformRequestsWithTarget:gDiagLabel];
    [gDiagLabel performSelector:@selector(removeFromSuperview) withObject:nil afterDelay:8];
}

// 粘贴后微信会弹发送确认，自动点「发送」
static BOOL DTWIsSendText(NSString *t) {
    t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return [t isEqualToString:@"发送"] || [t hasPrefix:@"发送("] || [t hasPrefix:@"发送（"];
}
static UIControl *DTWFindSendControl(UIView *v) {
    if (v.hidden || v.alpha < 0.05 || !v.userInteractionEnabled) return nil;
    if ([v isKindOfClass:UIButton.class]) {
        UIButton *b = (UIButton *)v;
        if (b.enabled && (DTWIsSendText(b.currentTitle) || DTWIsSendText(b.titleLabel.text))) return b;
    }
    if ([v isKindOfClass:UILabel.class] && DTWIsSendText(((UILabel *)v).text)) {
        for (UIView *x = v.superview; x; x = x.superview)
            if ([x isKindOfClass:UIControl.class] && ((UIControl *)x).enabled) return (UIControl *)x;
    }
    for (UIView *sv in v.subviews.reverseObjectEnumerator) {
        UIControl *c = DTWFindSendControl(sv);
        if (c) return c;
    }
    return nil;
}
static BOOL DTWTapSend(UIWindow *chatWin) {
    // 系统弹框
    UIViewController *top = DTWTopVC(chatWin.rootViewController);
    if ([top isKindOfClass:UIAlertController.class]) {
        UIAlertController *ac = (UIAlertController *)top;
        for (UIAlertAction *act in ac.actions) {
            if (!DTWIsSendText(act.title)) continue;
            void (^h)(UIAlertAction *) = [act valueForKey:@"handler"];
            [ac dismissViewControllerAnimated:YES completion:^{ if (h) h(act); }];
            return YES;
        }
    }
    // 自定义确认视图：先找最上层的窗口，跳过键盘窗口和输入栏
    NSMutableArray *wins = [NSMutableArray array];
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class]) [wins addObjectsFromArray:((UIWindowScene *)sc).windows];
    [wins sortUsingComparator:^NSComparisonResult(UIWindow *a, UIWindow *b) { return a.windowLevel < b.windowLevel ? NSOrderedDescending : NSOrderedAscending; }];
    UITextView *input = DTWFindInput(DTWTopVC(chatWin.rootViewController));
    for (UIWindow *w in wins) {
        if (w.hidden) continue;
        NSString *n = NSStringFromClass(w.class);
        if ([n containsString:@"Keyboard"] || [n containsString:@"TextEffects"]) continue;
        UIControl *c = DTWFindSendControl(w);
        if (!c) continue;
        // 输入栏自带的发送按钮不算（那是发文字的）
        if (input && [c isDescendantOfView:input.superview.superview]) continue;
        [c sendActionsForControlEvents:UIControlEventTouchUpInside];
        return YES;
    }
    return NO;
}
static void DTWAutoSend(UIWindow *w, int tries) {
    if (DTWTapSend(w) || tries <= 0) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DTWAutoSend(w, tries - 1);
    });
}

// 临时借用剪贴板放图，粘贴完把用户原来的内容还回去
static void DTWBorrowPasteboard(NSArray *imgs) {
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    NSArray *saved = pb.items ?: @[];
    pb.images = imgs;
    NSInteger mine = pb.changeCount;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (pb.changeCount != mine) return; // 这期间用户又复制了别的，不覆盖
        pb.items = saved;
    });
}

// 文字：填进输入框，再模拟回车让微信自己发送
static BOOL gLocalDrop; // 微信内部拖的气泡文字：只填进输入框，不自动发
static void DTWTypeAndSend(UITextView *tv, NSString *text) {
    [tv becomeFirstResponder];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        tv.selectedRange = NSMakeRange(tv.text.length, 0);
        [tv insertText:text];
        return; // 文字只粘贴进输入框，由用户自己点发送（用户 19:23）；图片/文件仍直接发
        if (gLocalDrop) return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            id<UITextViewDelegate> d = tv.delegate;
            NSRange end = NSMakeRange(tv.text.length, 0);
            BOOL ins = YES;
            if ([d respondsToSelector:@selector(textView:shouldChangeTextInRange:replacementText:)])
                ins = [d textView:tv shouldChangeTextInRange:end replacementText:@"\n"];
            if (ins && tv.text.length) { gDResult = @"没发出去：回车未触发发送"; DTWDiagShow(tv.window); }
        });
    });
}

// 先取图，没有图再取文字
static BOOL DTWIsFileDrop(id<UIDropSession> s) {
    for (UIDragItem *it in s.items) {
        NSItemProvider *pv = it.itemProvider;
        if (!pv.suggestedName.length) continue;
        if ([pv hasItemConformingToTypeIdentifier:@"public.image"]) continue; // 图片还走图片
        if ([pv hasItemConformingToTypeIdentifier:@"public.data"] || [pv hasItemConformingToTypeIdentifier:@"public.content"]) return YES;
    }
    return NO;
}
// 从「文件」拖来的文件：拷到微信 tmp，返回 NSURL
static void DTWLoadFiles(id<UIDropSession> s, void (^done)(NSArray *urls)) {
    NSMutableArray *out = [NSMutableArray array];
    dispatch_group_t g = dispatch_group_create();
    for (UIDragItem *it in s.items) {
        NSItemProvider *pv = it.itemProvider;
        NSString *ty = nil;
        for (NSString *t in pv.registeredTypeIdentifiers) { ty = t; break; }
        if (!ty) continue;
        NSString *name = pv.suggestedName ?: @"文件";
        dispatch_group_enter(g);
        [pv loadFileRepresentationForTypeIdentifier:ty completionHandler:^(NSURL *url, NSError *er) {
            if (url) {
                NSString *nm = name;
                if (!nm.pathExtension.length && url.pathExtension.length) nm = [nm stringByAppendingPathExtension:url.pathExtension];
                NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"DTWIn-" stringByAppendingString:NSUUID.UUID.UUIDString]];
                [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
                NSString *dst = [dir stringByAppendingPathComponent:nm];
                if ([NSFileManager.defaultManager copyItemAtPath:url.path toPath:dst error:nil]) @synchronized (out) { [out addObject:[NSURL fileURLWithPath:dst]]; }
            }
            dispatch_group_leave(g);
        }];
    }
    dispatch_group_notify(g, dispatch_get_main_queue(), ^{ done(out); });
}
static void DTWLoadItems(id<UIDropSession> s, void (^done)(NSArray *items));
static void DTWLoadItemsAny(id<UIDropSession> s, void (^done)(NSArray *items)) { DTWLoadItems(s, done); }
static void DTWLoadItems(id<UIDropSession> s, void (^done)(NSArray *items)) {
    if (DTWIsFileDrop(s)) { DTWLoadFiles(s, done); return; }
    if ([s canLoadObjectsOfClass:UIImage.class]) {
        [s loadObjectsOfClass:UIImage.class completion:^(NSArray *objs) {
            NSMutableArray *a = [NSMutableArray array];
            for (id o in objs) if ([o isKindOfClass:UIImage.class]) [a addObject:o];
            dispatch_async(dispatch_get_main_queue(), ^{ done(a); });
        }];
    } else if ([s canLoadObjectsOfClass:NSString.class]) {
        [s loadObjectsOfClass:NSString.class completion:^(NSArray *objs) {
            NSMutableArray *parts = [NSMutableArray array];
            for (id o in objs) if ([o isKindOfClass:NSString.class] && [(NSString *)o length]) [parts addObject:o];
            NSString *t = [parts componentsJoinedByString:@"\n"];
            dispatch_async(dispatch_get_main_queue(), ^{ done(t.length ? @[t] : @[]); });
        }];
    } else done(@[]);
}

static void DTWPasteInto(UIWindow *w, UITextView *tv, NSArray *imgs) {
    if ([imgs.firstObject isKindOfClass:NSString.class]) { DTWTypeAndSend(tv, imgs.firstObject); return; }
    DTWBorrowPasteboard(imgs);
    [tv becomeFirstResponder];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [tv paste:nil]; // 停在微信自己的「发送」确认，由用户点（用户 19:26 改回）
    });
}

// 等聊天页出来再粘贴（最多 4 秒）
static void DTWWaitChatThenPaste(UIWindow *w, NSArray *imgs, int tries) {
    UITextView *tv = DTWFindInput(DTWTopVC(w.rootViewController));
    if (tv) { DTWPasteInto(w, tv, imgs); return; }
    if (tries <= 0) {
        if (DTWOther) { UIPasteboard.generalPasteboard.string = [@"DTW诊断(进会话后)\n" stringByAppendingString:DTWWWInfo(w, CGPointMake(w.bounds.size.width / 2, w.bounds.size.height - 60))]; DTWToast(w, @"进了会话但没找到输入框，诊断已复制"); }
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        DTWWaitChatThenPaste(w, imgs, tries - 1);
    });
}

// 企业微信发文件：先走它自己的“用其他应用打开”入口（会弹它的选择聊天界面），同时扫描发文件接口供下一版直接发
static UIViewController *DTWWWChatVC(UIWindow *w) {
    SEL ss = NSSelectorFromString(@"sm_sendFilePath:withFileName:");
    UIViewController *top = DTWTopVC(w.rootViewController);
    for (UIViewController *v = top; v; v = v.parentViewController) if ([v respondsToSelector:ss] && v.view.window) return v;
    for (UIViewController *c in top.childViewControllers) if ([c respondsToSelector:ss] && c.view.window) return c;
    return nil;
}
static void DTWWWOpenIn(UIWindow *w, NSArray *urls) {
    id app = UIApplication.sharedApplication; id del = [app delegate];
    SEL os = @selector(application:openURL:options:);
    BOOL ok = NO;
    if ([del respondsToSelector:os])
        @try { ok = ((BOOL (*)(id, SEL, id, id, id))objc_msgSend)(del, os, app, urls.firstObject, @{UIApplicationOpenURLOptionsSourceApplicationKey: @"com.apple.DocumentsApp", UIApplicationOpenURLOptionsOpenInPlaceKey: @NO}); } @catch (NSException *e) {}
    if (!ok) { UIPasteboard.generalPasteboard.string = [NSString stringWithFormat:@"DTW企业微信发文件诊断\n页=%@\n", NSStringFromClass(DTWTopVC(w.rootViewController).class)]; DTWToast(w, @"企业微信没接住文件，诊断已复制到剪贴板"); }
}
// 企业微信：聊天页自带 sm_sendFilePath:withFileName:，确认后直接发到当前聊天
static void DTWWWAskSend(UIWindow *w, UIViewController *vc, NSArray *urls) {
    NSString *what = urls.count == 1 ? [(NSURL *)urls.firstObject lastPathComponent] : [NSString stringWithFormat:@"%lu 个文件", (unsigned long)urls.count];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"发送到当前聊天？" message:what preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"发送" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        SEL ss = NSSelectorFromString(@"sm_sendFilePath:withFileName:");
        for (NSURL *u in urls) {
            @try { ((void (*)(id, SEL, id, id))objc_msgSend)(vc, ss, u.path, u.lastPathComponent); }
            @catch (NSException *e) { DTWToast(w, [@"发送失败：" stringByAppendingString:e.reason ?: @"异常"]); return; }
        }
    }]];
    [DTWTopVC(w.rootViewController) presentViewController:ac animated:YES completion:nil];
}
static void DTWWWFilesWhenChat(UIWindow *w, NSArray *urls, int tries) {
    UIViewController *vc = DTWWWChatVC(w);
    if (vc) { DTWWWAskSend(w, vc, urls); return; }
    if (tries <= 0) { DTWWWOpenIn(w, urls); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ DTWWWFilesWhenChat(w, urls, tries - 1); });
}
static void DTWWWFiles(UIWindow *w, NSArray *urls, CGPoint p) {
    UIViewController *vc = DTWWWChatVC(w);
    if (vc) { DTWWWAskSend(w, vc, urls); return; }
    int kind = 0; UIView *t = DTWCellAt(w, p, &kind);
    if (t) { DTWActivate(w, t, kind); DTWWWFilesWhenChat(w, urls, 27); return; }
    DTWWWOpenIn(w, urls);
}
// QQ 发文件：接口未知 → 先走 QQ 自己的“用其他应用打开”入口，同时扫描发文件相关方法复制到剪贴板
static void DTWQQFiles(UIWindow *w, NSArray *urls, CGPoint p) {
    NSMutableString *m = [NSMutableString stringWithFormat:@"DTW QQ发文件诊断\n%@", DTWWWInfo(w, p)];
    unsigned int n = 0; Class *cs = objc_copyClassList(&n); int hits = 0;
    for (unsigned i = 0; i < n && hits < 100; i++) {
        const char *cn = class_getName(cs[i]);
        if (cn[0] == '_' || strncmp(cn, "NS", 2) == 0 || strncmp(cn, "UI", 2) == 0 || strncmp(cn, "CA", 2) == 0) continue;
        for (int meta = 0; meta < 2 && hits < 100; meta++) {
            Class c = meta ? object_getClass(cs[i]) : cs[i];
            unsigned int mc = 0; Method *ms = class_copyMethodList(c, &mc);
            for (unsigned j = 0; j < mc && hits < 100; j++) {
                NSString *l = NSStringFromSelector(method_getName(ms[j])).lowercaseString;
                if (([l containsString:@"sendfile"] || [l containsString:@"sendlocalfile"] || [l containsString:@"sendfilepath"]) && ![l hasPrefix:@"set"]) {
                    [m appendFormat:@"%s%s %s %s\n", meta ? "+" : "-", cn, sel_getName(method_getName(ms[j])), method_getTypeEncoding(ms[j])]; hits++;
                }
            }
            free(ms);
        }
    }
    free(cs);
    DTWWWOpenIn(w, urls);
    UIPasteboard.generalPasteboard.string = m;
}
static void DTWAskSendFiles(UIWindow *w, UIViewController *vc, NSArray *urls);
static void DTWFilesWhenChat(UIWindow *w, NSArray *urls, int tries);
static void DTWPlace(UIWindow *w, CGPoint p, NSArray *imgs) {
    if (!imgs.count) { gDResult = @"没取到图片或文字"; DTWDiagShow(w); return; }
    if ([imgs.firstObject isKindOfClass:NSURL.class] && gIsWeCom) { DTWWWFiles(w, imgs, p); return; }
    if ([imgs.firstObject isKindOfClass:NSURL.class] && gIsQQ) { DTWQQFiles(w, imgs, p); return; }
    if ([imgs.firstObject isKindOfClass:NSURL.class]) {
        UIViewController *top = DTWTopVC(w.rootViewController);
        if (DTWIsChatVC(top)) { DTWAskSendFiles(w, top, imgs); return; }
        int kind = 0; UIView *t = DTWCellAt(w, p, &kind);
        if (t) { DTWActivate(w, t, kind); DTWFilesWhenChat(w, imgs, 27); }
        return;
    }
    UIViewController *top = DTWTopVC(w.rootViewController);
    UITextView *tv = DTWFindInput(top);
    int kind = 0;
    UIView *t = DTWIsChatVC(top) ? nil : DTWCellAt(w, p, &kind);
    if (tv && (DTWIsChatVC(top) || !t)) { gDResult = [NSString stringWithFormat:@"粘到输入框(%@)", NSStringFromClass(top.class)]; DTWPasteInto(w, tv, imgs); return; }
    // 在会话列表上松手：点进这个会话再放图
    if (t) {
        gDResult = [NSString stringWithFormat:@"打开行%@", NSStringFromClass(t.class)];
        DTWActivate(w, t, kind);
        DTWWaitChatThenPaste(w, imgs, 27);
        return;
    }
    // 只有失败时提示，方便定位
    NSMutableArray *chain = [NSMutableArray array];
    for (UIView *x = [w hitTest:p withEvent:nil]; x && chain.count < 6; x = x.superview) [chain addObject:NSStringFromClass(x.class)];
    gDResult = [NSString stringWithFormat:@"没认出会话 命中:%@", [chain componentsJoinedByString:@"<"]];
    if (DTWOther) { UIPasteboard.generalPasteboard.string = [[@"DTW诊断(松手)\n" stringByAppendingString:DTWWWInfo(w, p)] stringByAppendingString:DTWWinList(w)]; DTWToast(w, @"没放进去，诊断已复制到剪贴板"); }
}

// 企业微信：存到收藏/微盘。接口名还不知道 → 先扫描相关方法复制到剪贴板
static id DTWShared(Class c) {
    for (NSString *k in @[@"sharedInstance", @"shareInstance", @"sharedService", @"defaultService", @"sharedManager", @"instance", @"shared"]) {
        SEL ss = NSSelectorFromString(k);
        if ([c respondsToSelector:ss]) { id r = ((id (*)(id, SEL))objc_msgSend)(c, ss); if (r) return r; }
    }
    return nil;
}
static NSArray *DTWItemsToURLs(NSArray *items) {
    NSMutableArray *out = [NSMutableArray array];
    for (id it in items) {
        if ([it isKindOfClass:NSURL.class]) [out addObject:it];
        else if ([it isKindOfClass:UIImage.class]) {
            NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"DTWIn-" stringByAppendingString:NSUUID.UUID.UUIDString]];
            [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
            NSString *f = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"图片%lu.png", (unsigned long)out.count + 1]];
            if ([UIImagePNGRepresentation(it) writeToFile:f atomically:NO]) [out addObject:[NSURL fileURLWithPath:f]];
        } else if ([it isKindOfClass:NSString.class]) {
            NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"DTWIn-" stringByAppendingString:NSUUID.UUID.UUIDString]];
            [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
            NSString *f = [dir stringByAppendingPathComponent:@"文字.txt"];
            if ([(NSString *)it writeToFile:f atomically:NO encoding:NSUTF8StringEncoding error:nil]) [out addObject:[NSURL fileURLWithPath:f]];
        }
    }
    return out;
}
// 收藏：WWKUtilityService addNormalAttachmentToFavoritesWithPath:fileName:sender:title:mailID:showLoading:（企业微信自带，按本地路径收藏）
static void DTWDumpFav(NSMutableString *m, NSString *name) {
    Class c = objc_getClass(name.UTF8String);
    [m appendFormat:@"== %@ %@\n", name, c ? @"" : @"(无)"];
    if (!c) return;
    for (int meta = 0; meta < 2; meta++) {
        Class k = meta ? object_getClass(c) : c;
        unsigned int n = 0; Method *ms = class_copyMethodList(k, &n);
        for (unsigned i = 0; i < n; i++) {
            NSString *nm = NSStringFromSelector(method_getName(ms[i]));
            if (![nm.lowercaseString containsString:@"fav"] && ![nm.lowercaseString containsString:@"file"] && ![nm.lowercaseString containsString:@"shared"]) continue;
            [m appendFormat:@"%@%@ %s\n", meta ? @"+" : @"-", nm, method_getTypeEncoding(ms[i])];
        }
        free(ms);
    }
}
static BOOL DTWHasLabel(UIView *x, NSString *t) {
    if ([x isKindOfClass:UILabel.class] && [((UILabel *)x).text containsString:t] && !x.hidden) return YES;
    for (UIView *y in x.subviews) if (DTWHasLabel(y, t)) return YES;
    return NO;
}
static NSString *DTWWWFav(NSArray *urls) {
    Class c = objc_getClass("WWKUtilityService");
    SEL ss = NSSelectorFromString(@"addNormalAttachmentToFavoritesWithPath:fileName:sender:title:mailID:showLoading:");
    id svc = DTWShared(c);
    if (!svc && [c instancesRespondToSelector:ss]) svc = [[c alloc] init];
    if (![svc respondsToSelector:ss]) return [NSString stringWithFormat:@"WWKUtilityService 实例=%@", svc ? NSStringFromClass([svc class]) : @"无"];
    @try {
        for (NSURL *u in urls)
            ((void (*)(id, SEL, id, id, id, id, id, BOOL))objc_msgSend)(svc, ss, u.path, u.lastPathComponent, nil, u.lastPathComponent, nil, YES);
    } @catch (NSException *e) { return [@"异常:" stringByAppendingString:e.reason ?: @"?"]; }
    // 自检：12 秒后「正在收藏」还在 → 卡住，把方法签名等诊断复制到剪贴板
    NSString *enc = @(method_getTypeEncoding(class_getInstanceMethod([svc class], ss)) ?: "?");
    NSString *p0 = [urls.firstObject path];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        BOOL stuck = NO;
        for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) if ([sc isKindOfClass:UIWindowScene.class]) for (UIWindow *ww in ((UIWindowScene *)sc).windows) if (DTWHasLabel(ww, @"正在收藏")) stuck = YES;
        if (!stuck) return;
        BOOL ex = [NSFileManager.defaultManager fileExistsAtPath:p0];
        unsigned long long sz = [[NSFileManager.defaultManager attributesOfItemAtPath:p0 error:nil] fileSize];
        NSMutableString *m = [NSMutableString stringWithFormat:@"DTW企业微信收藏卡住\n类=%@\n签名=%@\n文件=%@ 存在=%d 大小=%llu\n", NSStringFromClass([svc class]), enc, p0, ex, sz];
        DTWDumpFav(m, @"WWFavoritesMgr"); DTWDumpFav(m, @"WWFavoritesUIHelper"); DTWDumpFav(m, @"WWKUtilityService");
        UIPasteboard.generalPasteboard.string = m;
        DTWToast(DTWKeyWindow(), @"收藏卡住了，诊断已复制到剪贴板");
    });
    return nil;
}
// 微盘：WWKEDEntryService showForSystemSaveIntoDiskWithFileUrls:completion:（系统“存到微盘”入口，可选文件夹）
// 兜底：WWKEnterpriseDiskSaveManager saveFileToSelfSpace:defaultName:（直接存个人空间）
static void DTWDumpCls(NSMutableString *m, NSString *name) {
    Class c = objc_getClass(name.UTF8String);
    [m appendFormat:@"== %@ %@\n", name, c ? @"" : @"(无)"];
    if (!c) return;
    for (int meta = 0; meta < 2; meta++) {
        Class k = meta ? object_getClass(c) : c;
        unsigned int n = 0; Method *ms = class_copyMethodList(k, &n);
        for (unsigned i = 0; i < n; i++) [m appendFormat:@"%@%@ %s\n", meta ? @"+" : @"-", NSStringFromSelector(method_getName(ms[i])), method_getTypeEncoding(ms[i])];
        free(ms);
    }
}
static NSMutableString *gDiskLog;
static void DTWDiskLog(NSString *x) { if (!gDiskLog) gDiskLog = [NSMutableString string]; [gDiskLog appendFormat:@"%@\n", x]; }
// 给企业微信的存微盘管理器挂轻量跟踪：看它到底走到哪一步、弹没弹提示（只记录，原样调用）
static void DTWDiskTrace(void) {
    static BOOL done; if (done) return; done = YES;
    Class c = objc_getClass("WWKEnterpriseDiskSaveManager"); if (!c) return;
    SEL s1 = NSSelectorFromString(@"showHud:withModel:autoHide:");
    if (class_getInstanceMethod(c, s1)) { static void (*o1)(id, SEL, id, long long, BOOL);
        MSHookMessageEx(c, s1, imp_implementationWithBlock(^(id me, id t, long long m, BOOL a) { DTWDiskLog([NSString stringWithFormat:@"showHud %@ model=%lld", t, m]); o1(me, s1, t, m, a); }), (IMP *)&o1); }
    SEL s2 = NSSelectorFromString(@"showToast");
    if (class_getInstanceMethod(c, s2)) { static void (*o2)(id, SEL);
        MSHookMessageEx(c, s2, imp_implementationWithBlock(^(id me) { DTWDiskLog(@"showToast"); o2(me, s2); }), (IMP *)&o2); }
    SEL s3 = NSSelectorFromString(@"_saveFileToSelfSpace:defaultName:");
    if (class_getInstanceMethod(c, s3)) { static void (*o3)(id, SEL, id, id);
        MSHookMessageEx(c, s3, imp_implementationWithBlock(^(id me, id f, id n) { DTWDiskLog([NSString stringWithFormat:@"_saveFileToSelfSpace %@ %@", NSStringFromClass([f class]), n]); o3(me, s3, f, n); }), (IMP *)&o3); }
    SEL s4 = NSSelectorFromString(@"_saveFile:defaultName:toSelfSpace:");
    if (class_getInstanceMethod(c, s4)) { static void (*o4)(id, SEL, id, id, const void *);
        MSHookMessageEx(c, s4, imp_implementationWithBlock(^(id me, id f, id n, const void *sp) { DTWDiskLog([NSString stringWithFormat:@"_saveFile:toSelfSpace %@ sp=%p", n, sp]); o4(me, s4, f, n, sp); }), (IMP *)&o4); }
    SEL s5 = NSSelectorFromString(@"_getSelfSpaceItem:");
    if (class_getInstanceMethod(c, s5)) { static void (*o5)(id, SEL, id);
        MSHookMessageEx(c, s5, imp_implementationWithBlock(^(id me, id cb) { DTWDiskLog(@"_getSelfSpaceItem"); o5(me, s5, cb); }), (IMP *)&o5); }
    for (NSString *nm in @[@"isOverCapacityErrorCode:", @"isMyCorpOverCapacityErrorCode:"]) { // 上传回调会拿错误码来问这俩：能看到真实错误码
        SEL sx = NSSelectorFromString(nm); if (!class_getInstanceMethod(c, sx)) continue;
        __block BOOL (*ox)(id, SEL, long long) = NULL; NSString *nmc = nm;
        MSHookMessageEx(c, sx, imp_implementationWithBlock(^BOOL(id me, long long e) { DTWDiskLog([NSString stringWithFormat:@"%@ 错误码=%lld", nmc, e]); return ox(me, sx, e); }), (IMP *)&ox);
        static void *keep[4]; static int ki; keep[ki++ & 3] = (void *)&ox;
    }
    for (NSString *nm in @[@"hideHud", @"buttonClicked", @"_tryInitToastViews"]) {
        SEL sx = NSSelectorFromString(nm); if (!class_getInstanceMethod(c, sx)) continue;
        __block void (*ox)(id, SEL) = NULL; NSString *nmc = nm;
        MSHookMessageEx(c, sx, imp_implementationWithBlock(^(id me) { DTWDiskLog(nmc); ox(me, sx); }), (IMP *)&ox);
    }
    SEL s6 = NSSelectorFromString(@"showUploadOverCapacityAlert:");
    if (class_getInstanceMethod(c, s6)) { static void (*o6)(id, SEL, int);
        MSHookMessageEx(c, s6, imp_implementationWithBlock(^(id me, int e) { DTWDiskLog([NSString stringWithFormat:@"overCapacity %d", e]); o6(me, s6, e); }), (IMP *)&o6); }
}
static NSString *DTWWWDisk(NSArray *urls) {
    NSMutableString *why = [NSMutableString string];
    Class m = objc_getClass("WWKEnterpriseDiskSaveManager");
    SEL s2 = NSSelectorFromString(@"saveFileToSelfSpace:defaultName:");
    id mgr = DTWShared(m);
    if (!mgr && [m instancesRespondToSelector:s2]) mgr = [[m alloc] init];
    [why appendFormat:@"SaveMgr=%@ ", mgr ? NSStringFromClass([mgr class]) : @"无"];
    if ([mgr respondsToSelector:s2]) {
        DTWDiskTrace(); gDiskLog = [NSMutableString string];
        UIViewController *top = DTWTopVC(DTWKeyWindow().rootViewController);
        SEL sv = NSSelectorFromString(@"setCurrentVisibleViewController:");
        if (top && [mgr respondsToSelector:sv]) ((void (*)(id, SEL, id))objc_msgSend)(mgr, sv, top); // 它弹提示/进度要挂在当前页上，之前没给
        DTWDiskLog([NSString stringWithFormat:@"mgr=%p shared=%d top=%@", mgr, DTWShared(m) != nil, NSStringFromClass(top.class)]);
        @try { for (NSURL *u in urls) ((void (*)(id, SEL, id, id))objc_msgSend)(mgr, s2, u.path, u.lastPathComponent); }
        @catch (NSException *e) { DTWDiskLog([@"异常 " stringByAppendingString:e.reason ?: @"?"]); }
        __strong id keep = mgr; NSArray *keepUrls = urls;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            (void)keep; (void)keepUrls;
            UIPasteboard.generalPasteboard.string = [NSString stringWithFormat:@"DTW微盘跟踪 路径=%@\n%@", [keepUrls.firstObject path], gDiskLog];
            DTWToast(DTWKeyWindow(), @"微盘跟踪已复制到剪贴板，请到微盘看有没有，并把剪贴板发给 Hark");
        });
        return @"__dumped";
    }
    // 兜底：企业微信自己的存微盘界面
    Class c = objc_getClass("WWKEDEntryService");
    SEL ss = NSSelectorFromString(@"showForSystemSaveIntoDiskWithFileUrls:completion:");
    id svc = DTWShared(c);
    if (!svc && [c instancesRespondToSelector:ss]) svc = [[c alloc] init];
    [why appendFormat:@"EDEntry=%@", svc ? NSStringFromClass([svc class]) : @"无"];
    if ([svc respondsToSelector:ss]) {
        @try { ((void (*)(id, SEL, id, id))objc_msgSend)(svc, ss, urls, ^{}); return nil; }
        @catch (NSException *e) { [why appendFormat:@" 异常:%@", e.reason]; }
    }
    return why;
}
// 企业微信被打开时：剪贴板里有我们放的内容 → 存到收藏/微盘，然后清掉
static void DTWWWTakeIntent(void) {
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    if (![pb containsPasteboardTypes:@[@"com.hark.dtw.intent"]]) return;
    NSString *kind = nil; NSMutableArray *urls = [NSMutableArray array];
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"DTWIn-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSDictionary *it in pb.items) {
        NSData *k = it[@"com.hark.dtw.intent"], *n = it[@"com.hark.dtw.name"], *d = it[@"com.hark.dtw.file"];
        if (![k isKindOfClass:NSData.class] || ![d isKindOfClass:NSData.class]) continue;
        if (![[[NSString alloc] initWithData:k encoding:NSUTF8StringEncoding] hasPrefix:@"__ww"]) return; // 给 Sileo 的，不碰
        kind = [[NSString alloc] initWithData:k encoding:NSUTF8StringEncoding];
        NSString *nm = [n isKindOfClass:NSData.class] ? [[NSString alloc] initWithData:n encoding:NSUTF8StringEncoding] : @"文件";
        NSString *f = [dir stringByAppendingPathComponent:nm.length ? nm : @"文件"];
        if ([d writeToFile:f atomically:NO]) [urls addObject:[NSURL fileURLWithPath:f]];
    }
    pb.items = @[];
    if (!urls.count) return;
    UIWindow *w = DTWKeyWindow();
    BOOL fav = [kind isEqualToString:@"__wwfav"];
    NSString *err = fav ? DTWWWFav(urls) : DTWWWDisk(urls);
    if ([err isEqualToString:@"__dumped"]) { DTWToast(w, @"正在存微盘…"); return; }
    if (err) { pb.string = [NSString stringWithFormat:@"DTW企业微信%@失败\n%@", fav ? @"收藏" : @"微盘", err]; DTWToast(w, @"没存进去，诊断已复制到剪贴板"); }
    else DTWToast(w, fav ? @"已存到收藏" : @"已存到微盘");
}
static void DTWWWSave(UIWindow *w, NSString *kind, NSArray *items, BOOL files) {
    BOOL fav = [kind isEqualToString:@"__fav"];
    if (!fav) {
        NSArray *urls = DTWItemsToURLs(items);
        NSString *err = urls.count ? DTWWWDisk(urls) : @"没取到内容";
        if (!err) return;
        if ([err isEqualToString:@"__dumped"]) { DTWToast(w, @"正在存微盘…"); return; }
        UIPasteboard.generalPasteboard.string = [@"DTW企业微信微盘失败\n" stringByAppendingString:err];
        DTWToast(w, @"没存进微盘，诊断已复制到剪贴板");
        return;
    }
    if (fav) {
        NSArray *urls = DTWItemsToURLs(items);
        NSString *err = urls.count ? DTWWWFav(urls) : @"没取到内容";
        if (!err) return;
        UIPasteboard.generalPasteboard.string = [@"DTW企业微信收藏失败\n" stringByAppendingString:err];
        DTWToast(w, @"没存进收藏，诊断已复制到剪贴板");
        return;
    }
    NSArray *must = fav ? @[@"fav"] : @[@"disk", @"drive", @"wedrive", @"cloud"];
    NSArray *verb = @[@"add", @"save", @"upload", @"import", @"localfile", @"create"];
    NSMutableString *m = [NSMutableString stringWithFormat:@"DTW企业微信%@诊断 项=%lu 文件=%d 首项=%@\n页=%@\n", fav ? @"收藏" : @"微盘", (unsigned long)items.count, files, NSStringFromClass([items.firstObject class]), NSStringFromClass(DTWTopVC(w.rootViewController).class)];
    unsigned int n = 0; Class *cs = objc_copyClassList(&n); int hits = 0;
    for (unsigned i = 0; i < n && hits < 120; i++) {
        const char *cn = class_getName(cs[i]);
        if (strncmp(cn, "WW", 2) != 0) continue;
        NSString *cl = @(cn).lowercaseString;
        for (int meta = 0; meta < 2 && hits < 120; meta++) {
            Class c = meta ? object_getClass(cs[i]) : cs[i];
            unsigned int mc = 0; Method *ms = class_copyMethodList(c, &mc);
            for (unsigned j = 0; j < mc && hits < 120; j++) {
                NSString *nm = NSStringFromSelector(method_getName(ms[j]));
                NSString *l = nm.lowercaseString;
                if ([l hasPrefix:@"set"] || [l hasPrefix:@"p_"] || [l containsString:@"view"]) continue;
                BOOL hasMust = NO, hasVerb = NO;
                for (NSString *k in must) if ([l containsString:k] || [cl containsString:k]) { hasMust = YES; break; }
                for (NSString *k in verb) if ([l containsString:k]) { hasVerb = YES; break; }
                if (hasMust && hasVerb && ([l containsString:@"file"] || [l containsString:@"path"] || [l containsString:@"image"] || [l containsString:@"item"])) {
                    [m appendFormat:@"%s%s %@ %s\n", meta ? "+" : "-", cn, nm, method_getTypeEncoding(ms[j])]; hits++;
                }
            }
            free(ms);
        }
    }
    free(cs);
    UIPasteboard.generalPasteboard.string = m;
    DTWToast(w, [NSString stringWithFormat:@"「%@」接口还在摸，诊断已复制到剪贴板，粘给我", fav ? @"存到收藏" : @"存到微盘"]);
}
// 企业微信有个透明的 MZFormSheetWindow 浮在最上面，拖拽会落在它上；改用下面真正的主窗口
static UIWindow *DTWRealWin(UIWindow *w) {
    if (!DTWOther || !w) return w;
    NSString *n = NSStringFromClass(w.class);
    if (![n containsString:@"FormSheet"]) return w;
    UIViewController *top = DTWTopVC(w.rootViewController);
    // 弹窗里真有内容（不只是背景）就不换
    if (top && ![NSStringFromClass(top.class) containsString:@"FormSheetController"]) return w;
    id dw = [UIApplication.sharedApplication.delegate respondsToSelector:@selector(window)] ? [(id)UIApplication.sharedApplication.delegate window] : nil;
    if ([dw isKindOfClass:UIWindow.class] && dw != w && !((UIWindow *)dw).hidden) return dw;
    for (UIWindow *x in w.windowScene.windows) {
        NSString *xn = NSStringFromClass(x.class);
        if (x == w || x.hidden || [xn containsString:@"Keyboard"] || [xn containsString:@"TextEffects"] || [xn containsString:@"FormSheet"]) continue;
        if (CGRectEqualToRect(x.bounds, w.bounds)) return x;
    }
    return w;
}
static NSString *DTWWinList(UIWindow *w) {
    NSMutableString *m = [NSMutableString string];
    for (UIWindow *x in w.windowScene.windows) [m appendFormat:@"%@%@ 隐=%d a=%.2f lv=%.0f 根=%@\n", x == w ? @"*" : @"", NSStringFromClass(x.class), x.hidden, x.alpha, x.windowLevel, NSStringFromClass(x.rootViewController.class)];
    return m;
}
@implementation DTWDropDelegate
- (BOOL)dropInteraction:(UIDropInteraction *)i canHandleSession:(id<UIDropSession>)s {
    gDCanAsked = YES;
    gDCanImg = [s canLoadObjectsOfClass:UIImage.class] || [s hasItemsConformingToTypeIdentifiers:@[@"public.image"]] || [s canLoadObjectsOfClass:NSString.class] || DTWIsFileDrop(s);
    DTWDiagShow((UIWindow *)i.view);
    return gDCanImg;
}
- (void)dropInteraction:(UIDropInteraction *)i sessionDidEnter:(id<UIDropSession>)s {
    gDResult = @"-";
    gDEnter++; DTWDiagShow((UIWindow *)i.view);
    DTWClearHover();
}
- (UIDropProposal *)dropInteraction:(UIDropInteraction *)i sessionDidUpdate:(id<UIDropSession>)s {
    UIWindow *w = DTWRealWin((UIWindow *)i.view);
    gDUpd++; if (gDUpd % 10 == 1) DTWDiagShow(w);
    if (0) { // 用户不要企业微信里再弹底栏（2026-12-26 16:12），改在来源 App 的图标栏里放「企微收藏/企微微盘」
        gDockMode = 1; DTWDockShowLift(w);
        DTWDockHover([s locationInView:w]);
        if (gDockHot >= 0) { DTWClearHover(); return [[UIDropProposal alloc] initWithDropOperation:UIDropOperationCopy]; }
    }
    DTWHover(w, [s locationInView:w]);
    return [[UIDropProposal alloc] initWithDropOperation:UIDropOperationCopy];
}
- (void)dropInteraction:(UIDropInteraction *)i sessionDidExit:(id<UIDropSession>)s { DTWClearHover(); if (gIsWeCom) { DTWDockHide(); gDockMode = 0; } }
- (void)dropInteraction:(UIDropInteraction *)i sessionDidEnd:(id<UIDropSession>)s { DTWClearHover(); if (gIsWeCom) { DTWDockHide(); gDockMode = 0; } }
- (void)dropInteraction:(UIDropInteraction *)i performDrop:(id<UIDropSession>)s {
    DTWClearHover();
    DTWHaptic();
    UIWindow *w = DTWRealWin((UIWindow *)i.view);
    gDDrop++; gDResult = @"取图中"; DTWDiagShow(w);
    gLocalDrop = s.localDragSession != nil;
    CGPoint dp = [s locationInView:w];
    if ([DTWDockKind() isEqualToString:@"__sileo"]) { DTWDockHide(); gDockMode = 0; DTWLoadItems(s, ^(NSArray *items) { DTWSendToWW(@"__sileo", items); }); return; }
    NSString *saveKind = gIsWeCom ? DTWDockKind() : nil;
    if (gIsWeCom) { DTWDockHide(); gDockMode = 0; }
    if ([saveKind hasPrefix:@"__"]) {
        BOOL files = DTWIsFileDrop(s);
        DTWLoadItems(s, ^(NSArray *items) { DTWWWSave(w, saveKind, items, files); });
        return;
    }
    DTWLoadItems(s, ^(NSArray *imgs) {
        gDResult = [NSString stringWithFormat:@"取到%lu项", (unsigned long)imgs.count];
        DTWPlace(w, dp, imgs); DTWDiagShow(w);
    });
}
@end


static void DTWAddBubblePan(UIWindow *w);
static void DTWAttach(UIWindow *w) {
    if (!w) return;
    DTWAddBubblePan(w);
    NSString *n = NSStringFromClass(w.class);
    if ([n containsString:@"Keyboard"] || [n containsString:@"TextEffects"]) return;
    for (id<UIInteraction> it in w.interactions)
        if ([it isKindOfClass:UIDropInteraction.class] && ((UIDropInteraction *)it).delegate == gDropDelegate) return;
    UIDropInteraction *di = [[UIDropInteraction alloc] initWithDelegate:gDropDelegate];
    [w addInteraction:di];
}

// 微信里别的放置区（输入框、列表等）若抢走拖拽，也让它们驱动悬停/松手
static CFTimeInterval gLastPlace;
static void DTWHookOtherDrop(Class c) {
    if (!c || !DTWOnce(c, @"wxdrop")) return;
    @synchronized (gOthers) { [gOthers addObject:NSStringFromClass(c)]; }
    SEL su = @selector(dropInteraction:sessionDidUpdate:);
    if (class_getInstanceMethod(c, su)) {
        __block IMP o1 = NULL;
        MSHookMessageEx(c, su, imp_implementationWithBlock(^id(id me, UIDropInteraction *inter, id sess) {
            UIWindow *w = DTWRealWin(inter.view.window);
            gOUpd++; if (gOUpd % 10 == 1) DTWDiagShow(w);
            if (w) DTWHover(w, [(id<UIDropSession>)sess locationInView:w]);
            return ((DTWR2)o1)(me, su, inter, sess);
        }), &o1);
    }
    SEL sp = @selector(dropInteraction:performDrop:);
    if (class_getInstanceMethod(c, sp)) {
        __block IMP o2 = NULL;
        MSHookMessageEx(c, sp, imp_implementationWithBlock(^void(id me, UIDropInteraction *inter, id sess) {
            UIWindow *w = DTWRealWin(inter.view.window);
            gODrop++; DTWClearHover();
            UIViewController *top = DTWTopVC(w.rootViewController);
            int kind = 0;
            UIView *t = (w && !DTWIsChatVC(top)) ? DTWCellAt(w, [(id<UIDropSession>)sess locationInView:w], &kind) : nil;
            if (t && CACurrentMediaTime() - gLastPlace > 1) {
                gLastPlace = CACurrentMediaTime();
                CGPoint dp = [(id<UIDropSession>)sess locationInView:w];
                gDResult = @"他方松手→我方取图";
                gLocalDrop = [(id<UIDropSession>)sess localDragSession] != nil;
                DTWLoadItems((id<UIDropSession>)sess, ^(NSArray *imgs) { DTWPlace(w, dp, imgs); DTWDiagShow(w); });
            }
            DTWDiagShow(w);
            ((void (*)(id, SEL, id, id))o2)(me, sp, inter, sess);
        }), &o2);
    }
}

#pragma mark - 微信端：聊天气泡文字可拖（松到输入框）
static id DTWGet(id o, NSString *k) {
    if (!o) return nil;
    if (![o respondsToSelector:NSSelectorFromString(k)]) return nil;
    @try { return [o valueForKey:k]; } @catch (NSException *e) { return nil; }
}
// 企业微信消息模型里找本地文件：把模型（和下一层对象）的属性逐个读出来，哪个是存在的文件路径就用哪个；
// 找不到就按文件名在沙盒里搜；再不行把属性表复制出来供下一版对上
static NSString *DTWStr(id v);
static void DTWPropsInto(id o, NSMutableDictionary *out, NSString *prefix) {
    for (Class c = [o class]; c && c != NSObject.class; c = class_getSuperclass(c)) {
        const char *cn = class_getName(c);
        if (!strncmp(cn, "UI", 2) || !strncmp(cn, "NS", 2) || !strncmp(cn, "_", 1)) break; // 不读系统类的属性（UITableViewCell 的 imageView 之类会被懒创建）
        unsigned int n = 0; objc_property_t *ps = class_copyPropertyList(c, &n);
        for (unsigned i = 0; i < n; i++) {
            const char *at = property_getAttributes(ps[i]);
            if (!at || at[1] != '@') continue; // 只读对象属性
            NSString *k = @(property_getName(ps[i]));
            if (out[[prefix stringByAppendingString:k]]) continue;
            id v = nil; @try { v = [o valueForKey:k]; } @catch (NSException *e) {}
            if (v) out[[prefix stringByAppendingString:k]] = v;
        }
        free(ps);
    }
}
static NSString *DTWWWFilePath(id msg) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableDictionary *p1 = [NSMutableDictionary dictionary];
    DTWPropsInto(msg, p1, @"");
    NSMutableDictionary *all = [p1 mutableCopy];
    NSDictionary *layer = p1; NSMutableSet *seen = [NSMutableSet setWithObject:[NSValue valueWithNonretainedObject:msg]]; int objs = 0;
    for (int depth = 0; depth < 3 && objs < 80; depth++) { // 往下钻三层（收藏：cell → 收藏项 → 文件信息 → 本地路径）
        NSMutableDictionary *next = [NSMutableDictionary dictionary];
        NSMutableDictionary *lay2 = [layer mutableCopy];
        for (NSString *k in layer) { // 数组里的对象也展开（收藏项 favItem.dataList 里装的就是文件信息）
            id v = layer[k];
            if ([v isKindOfClass:NSArray.class]) { NSArray *a = v; for (NSUInteger i = 0; i < MIN(a.count, 5); i++) lay2[[NSString stringWithFormat:@"%@[%lu]", k, (unsigned long)i]] = a[i]; }
        }
        for (NSString *k in lay2) {
            id v = lay2[k];
            if ([v isKindOfClass:NSString.class] || [v isKindOfClass:NSNumber.class] || [v isKindOfClass:NSData.class] || [v isKindOfClass:NSArray.class] || [v isKindOfClass:NSDictionary.class] || [v isKindOfClass:NSSet.class] || [v isKindOfClass:UIView.class] || [v isKindOfClass:UIViewController.class] || [v isKindOfClass:NSURL.class] || [v isKindOfClass:UIImage.class] || [v isKindOfClass:NSDate.class]) continue;
            NSValue *key = [NSValue valueWithNonretainedObject:v];
            if ([seen containsObject:key] || ++objs > 80) continue;
            [seen addObject:key];
            NSMutableDictionary *sub = [NSMutableDictionary dictionary];
            DTWPropsInto(v, sub, [k stringByAppendingString:@"."]);
            [next addEntriesFromDictionary:sub];
        }
        [all addEntriesFromDictionary:next]; layer = next;
    }
    gWWFileName = nil;
    { NSString *t = DTWStr(DTWGet(DTWGet(msg, @"mainLabel"), @"text")); if (t.pathExtension.length) gWWFileName = t; } // 收藏行的文件名标签
    for (NSString *k in all) {
        NSString *v = [all[k] isKindOfClass:NSURL.class] ? [(NSURL *)all[k] path] : DTWStr(all[k]);
        if (!v.length) continue;
        NSString *lk = k.lowercaseString;
        if (!gWWFileName && ([lk hasSuffix:@"filename"] || [lk hasSuffix:@"name"] || [lk hasSuffix:@"title"]) && v.pathExtension.length && v.length < 200 && ![v hasPrefix:@"/"]) gWWFileName = v;
        BOOL dir = NO;
        if ([v hasPrefix:@"/"] && [fm fileExistsAtPath:v isDirectory:&dir] && !dir) { if (!gWWFileName) gWWFileName = v.lastPathComponent; return v; }
    }
    if (gWWFileName.length) { // 按文件名搜沙盒
        NSString *home = NSHomeDirectory();
        for (NSString *sub in @[@"Documents", @"Library/Caches", @"Library", @"tmp"]) {
            NSString *base = [home stringByAppendingPathComponent:sub];
            NSDirectoryEnumerator *en = [fm enumeratorAtPath:base]; NSString *rel; int n = 0;
            while ((rel = en.nextObject) && n++ < 200000) if ([rel.lastPathComponent isEqualToString:gWWFileName]) return [base stringByAppendingPathComponent:rel];
        }
    }
    NSMutableString *dg = [NSMutableString stringWithFormat:@"DTW企微文件诊断 消息类=%@ 文件名=%@\n", NSStringFromClass([msg class]), gWWFileName];
    for (NSString *k in [all.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *d = [[all[k] description] stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        [dg appendFormat:@"%@ = %@\n", k, d.length > 120 ? [d substringToIndex:120] : d];
        if (dg.length > 12000) break;
    }
    gFileWhy = dg;
    return nil;
}
static NSString *DTWStr(id v) {
    if ([v isKindOfClass:NSString.class]) return v;
    if ([v isKindOfClass:NSAttributedString.class]) return [(NSAttributedString *)v string];
    return nil;
}
static __weak UIView *gBubbleView;
static UIImage *gBubbleImage; static id gBubbleMsg;
// 只在手指下面找图，排除头像（小方块）；UIImageView 没图时读图层内容
static void DTWBiggestImage(UIView *v, UIImage **best, CGFloat *area, CGPoint pw, UIWindow *w) {
    if (v.hidden || v.alpha < 0.05) return;
    CGRect r = [v convertRect:v.bounds toView:w];
    if (!CGRectContainsPoint(r, pw)) return;
    CGSize sz = v.bounds.size;
    BOOL avatarLike = sz.width <= 64 && sz.height <= 64;
    if (!avatarLike && sz.width * sz.height > *area) {
        UIImage *im = [v isKindOfClass:UIImageView.class] ? ((UIImageView *)v).image : nil;
        if (!im) {
            id c = v.layer.contents;
            if (c && CFGetTypeID((__bridge CFTypeRef)c) == CGImageGetTypeID()) im = [UIImage imageWithCGImage:(__bridge CGImageRef)c];
        }
        if (im && im.size.width > 32) { *best = im; *area = sz.width * sz.height; }
    }
    for (UIView *sv in v.subviews) DTWBiggestImage(sv, best, area, pw, w);
}
// 优先用消息本身的图片（原图/高清/缩略），拿不到再用屏幕上的
static UIImage *DTWMsgImage(id mw) {
    Class c = [mw class];
    for (NSString *sel in @[@"getMsgHDImg:", @"getMsgImg:", @"getMsgThumbImg:"]) {
        SEL s = NSSelectorFromString(sel);
        if ([c respondsToSelector:s]) {
            @try { id im = ((id (*)(id, SEL, id))objc_msgSend)(c, s, mw); if ([im isKindOfClass:UIImage.class]) return im; } @catch (NSException *e) {}
        }
    }
    for (NSString *k in @[@"GetHDImg", @"GetImg", @"GetThumb"]) {
        id im = DTWGet(mw, k);
        if ([im isKindOfClass:UIImage.class]) return im;
    }
    return nil;
}static NSString *gBubbleWhy;
// 在聊天表格某点找消息文字：先读消息模型，再退回读视图上的文字
static UIView *DTWDeepestAt(UIView *v, CGPoint pw, UIWindow *w) {
    if (v.hidden || v.alpha < 0.05) return nil;
    if (!CGRectContainsPoint([v convertRect:v.bounds toView:w], pw)) return nil;
    for (UIView *sv in v.subviews.reverseObjectEnumerator) { UIView *d = DTWDeepestAt(sv, pw, w); if (d) return d; }
    return v;
}
static id DTWMsgOf(UIView *x) {
    id mw = DTWGet(DTWGet(x, @"viewModel"), @"messageWrap");
    if (!mw) mw = DTWGet(x, @"messageWrap");
    if (!mw) mw = DTWGet(DTWGet(x, @"cellViewModel"), @"messageWrap");
    return mw;
}
static id DTWFindMsgBelow(UIView *v, int depth) {
    if (depth > 6) return nil;
    id m = DTWMsgOf(v);
    if (m) return m;
    for (UIView *sv in v.subviews) { id r = DTWFindMsgBelow(sv, depth + 1); if (r) return r; }
    return nil;
}
// 在消息列表某点找消息文字：按位置找行（不靠 hitTest，菜单/高亮遮罩不影响）
static NSString *DTWBubbleText(UIScrollView *tv, CGPoint p) {
    gBubbleView = nil; gBubbleWhy = nil; gBubbleImage = nil; gBubbleMsg = nil;
    UIView *cell = nil;
    if ([tv isKindOfClass:UITableView.class]) {
        NSIndexPath *ip = [(UITableView *)tv indexPathForRowAtPoint:p];
        if (ip) cell = [(UITableView *)tv cellForRowAtIndexPath:ip];
    } else if ([tv isKindOfClass:UICollectionView.class]) {
        NSIndexPath *ip = [(UICollectionView *)tv indexPathForItemAtPoint:p];
        if (ip) cell = [(UICollectionView *)tv cellForItemAtIndexPath:ip];
    }
    if (!cell) { gBubbleWhy = @"没点在消息上"; return nil; }
    UIWindow *w = tv.window;
    CGPoint pw = [tv convertPoint:p toView:w];
    UIView *deep = DTWDeepestAt(cell, pw, w) ?: cell;
    // 按在头像上：拖头像图
    for (UIView *x = deep; x && x != cell; x = x.superview) {
        CGSize z = x.bounds.size;
        if (z.width > 72 || z.height > 72) break;
        if (z.width < 28 || fabs(z.width - z.height) > 8) continue;
        // 头像只在消息行的最左/最右边；气泡里面的方形图（比如文件消息的 deb 图标）不算头像
        CGPoint cx = [x convertPoint:CGPointMake(z.width / 2, z.height / 2) toView:cell];
        if (cx.x > 72 && cx.x < cell.bounds.size.width - 72) break;
        UIImage *im = nil;
        if ([x isKindOfClass:UIImageView.class]) im = ((UIImageView *)x).image;
        if (!im && [x isKindOfClass:UIButton.class]) im = [(UIButton *)x currentImage] ?: [(UIButton *)x currentBackgroundImage];
        if (!im) { id c = x.layer.contents; if (c && CFGetTypeID((__bridge CFTypeRef)c) == CGImageGetTypeID()) im = [UIImage imageWithCGImage:(__bridge CGImageRef)c]; }
        if (!im) for (UIView *sv in x.subviews) if ([sv isKindOfClass:UIImageView.class] && ((UIImageView *)sv).image && CGRectEqualToRect(sv.frame, x.bounds)) { im = ((UIImageView *)sv).image; break; }
        if (im) { gBubbleImage = im; gBubbleView = x; return nil; }
    }
    id mw = nil; UIView *owner = nil;
    for (UIView *x = deep; x; x = x.superview) { mw = DTWMsgOf(x); if (mw) { owner = x; break; } if (x == cell) break; }
    if (!mw) { mw = DTWFindMsgBelow(cell, 0); owner = cell; }
    // 气泡视图：最小的、够大的祖先
    UIView *bubble = nil;
    for (UIView *x = deep; x && x != cell; x = x.superview)
        if (x.bounds.size.width > 40 && x.bounds.size.height > 28) { bubble = x; break; }
    // 带消息模型的视图如果很宽（包含头像），就不用它当气泡
    if (owner && owner != cell && owner.bounds.size.width < cell.bounds.size.width * 0.8) bubble = owner;
    if (!bubble) bubble = deep;
    if (mw) {
        NSNumber *type = DTWGet(mw, @"m_uiMessageType");
        NSString *t = DTWStr(DTWGet(mw, @"m_nsContent"));
        if (t.length && (!type || type.intValue == 1)) { gBubbleView = bubble; return t; }
        if (type.intValue == 3) { // 图片消息：拿气泡里显示的图
            UIImage *im = DTWMsgImage(mw); CGFloat area = 0;
            if (!im) DTWBiggestImage(cell, &im, &area, pw, w);
            // 气泡视图：用装着这张图、手指下面的那块
            for (UIView *x = deep; x && x != cell; x = x.superview)
                if (x.bounds.size.width > 64 || x.bounds.size.height > 64) { bubble = x; break; }
            if (im) { gBubbleImage = im; gBubbleView = bubble; return nil; }
            gBubbleWhy = @"图片消息但没找到图";
            return nil;
        }
        // 表情、视频、文件等：整条转发到当前聊天
        gBubbleMsg = mw; gBubbleView = bubble;
        gBubbleWhy = [NSString stringWithFormat:@"type=%@", type];
        return nil;
    }
    for (UIView *x = deep; x; x = x.superview) {
        for (NSString *k in @[@"text", @"attributedText", @"attributedString", @"m_nsText"]) {
            NSString *t = DTWStr(DTWGet(x, k));
            if (t.length) { gBubbleView = x; return t; }
        }
        if (x == cell) break;
    }
    // 企业微信/QQ：没文字的气泡（文件等）→ 拿行上的 message 模型，按文件处理
    if (DTWOther) { id m = DTWGet(cell, @"message"); if (m) { gBubbleMsg = m; gBubbleView = bubble; gBubbleWhy = @"企微消息"; return nil; } }
    NSMutableArray *chain = [NSMutableArray array];
    for (UIView *x = deep; x && chain.count < 6; x = x.superview) { [chain addObject:NSStringFromClass(x.class)]; if (x == cell) break; }
    gBubbleWhy = [NSString stringWithFormat:@"读不到文字 %@", [chain componentsJoinedByString:@"<"]];
    return nil;
}

// 不用系统拖拽（会抢长按菜单）：跟着微信自己的长按走，长按后手指移动才变成拖动
static NSHashTable *gDimmed;
static void DTWRestoreMenus(void) {
    for (UIView *v in gDimmed.allObjects) v.alpha = 1;
    [gDimmed removeAllObjects];
}
static void DTWHideMenus(void) {
    if (!gDimmed) gDimmed = [NSHashTable weakObjectsHashTable];
    if (UIMenuController.sharedMenuController.isMenuVisible) [UIMenuController.sharedMenuController hideMenu];
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            NSString *wn = NSStringFromClass(w.class);
            if ([wn containsString:@"Keyboard"] || [wn containsString:@"TextEffects"]) continue;
            for (UIView *v in w.subviews.copy) {
                NSString *n = NSStringFromClass(v.class);
                if (![n containsString:@"Menu"]) continue;
                BOOL done = NO;
                for (NSString *sel in @[@"dismissMenu", @"hideMenu", @"dismiss", @"hide"]) {
                    if ([v respondsToSelector:NSSelectorFromString(sel)]) {
                        ((void (*)(id, SEL))objc_msgSend)(v, NSSelectorFromString(sel)); done = YES; break;
                    }
                }
                if (!done && v.alpha > 0.05) { v.alpha = 0; [gDimmed addObject:v]; } // 只是暂时透明，拖完恢复
            }
        }
    }
}

@interface DTWBubblePan : NSObject <UIGestureRecognizerDelegate>
@end
static UIView *gFloat; static NSString *gFloatText; static CGRect gFloatHome;
static __weak UITextView *gLitInput;
static void DTWLightInput(UITextView *tv) {
    UITextView *old = gLitInput;
    if (old == tv) return;
    if (old) { old.layer.borderWidth = 0; }
    if (tv) { tv.layer.borderWidth = 2; tv.layer.borderColor = [UIColor colorWithRed:0.03 green:0.76 blue:0.38 alpha:1].CGColor; tv.layer.cornerRadius = 6; }
    gLitInput = tv;
}
@implementation DTWBubblePan
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)o { return YES; }
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRequireFailureOfGestureRecognizer:(UIGestureRecognizer *)o { return NO; }
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)o { return NO; }
@end
static DTWBubblePan *gBubblePan;

// 语音模式下没有输入框：点左下角切换键盘按钮
static UIButton *DTWFindVoiceToggle(UIView *v, UIWindow *w) {
    if (v.hidden || v.alpha < 0.05) return nil;
    if ([v isKindOfClass:UIButton.class]) {
        CGRect r = [v convertRect:v.bounds toView:w];
        if (CGRectGetMinY(r) > w.bounds.size.height - 160 && CGRectGetMaxX(r) < 90 && r.size.width < 80) return (UIButton *)v;
    }
    for (UIView *sv in v.subviews) { UIButton *b = DTWFindVoiceToggle(sv, w); if (b) return b; }
    return nil;
}
static void DTWInsertWhenInput(UIWindow *w, UIViewController *vc, NSString *t, int tries) {
    UITextView *input = DTWFindInput(vc.view.window ? vc : DTWTopVC(w.rootViewController));
    if (input) {
        [input becomeFirstResponder];
        input.selectedRange = NSMakeRange(input.text.length, 0);
        [input insertText:t];
        return;
    }
    if (tries <= 0) { gDResult = @"没放进去：找不到文字输入框"; DTWDiagShow(w); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ DTWInsertWhenInput(w, vc, t, tries - 1); });
}


// 用微信自己的转发把整条消息发到当前聊天
static NSString *DTWChatUser(UIViewController *vc) {
    for (NSString *k in @[@"GetContact", @"getContact", @"m_contact", @"contact"]) {
        id c = DTWGet(vc, k);
        NSString *u = DTWStr(DTWGet(c, @"m_nsUsrName"));
        if (u.length) return u;
    }
    for (UIViewController *p = vc.parentViewController; p; p = p.parentViewController) {
        NSString *u = DTWStr(DTWGet(DTWGet(p, @"m_contact"), @"m_nsUsrName"));
        if (u.length) return u;
    }
    return nil;
}
static NSString *DTWSelsMatching(Class c, NSArray *keys, int maxN) {
    NSMutableArray *a = [NSMutableArray array];
    for (Class k = c; k && k != NSObject.class; k = class_getSuperclass(k)) {
        unsigned n = 0; Method *m = class_copyMethodList(k, &n);
        for (unsigned i = 0; i < n; i++) {
            NSString *nm = NSStringFromSelector(method_getName(m[i]));
            for (NSString *key in keys)
                if ([nm rangeOfString:key options:NSCaseInsensitiveSearch].location != NSNotFound) {
                    [a addObject:[NSString stringWithFormat:@"%@ %s", nm, method_getTypeEncoding(m[i])]]; break;
                }
            if ((int)a.count >= maxN) break;
        }
        free(m);
        if ((int)a.count >= maxN) break;
    }
    return [a componentsJoinedByString:@"\n"];
}
static NSString *DTWForwardSels(Class c) { return DTWSelsMatching(c, @[@"orward"], 6); }
static __weak UIView *gFwdBubble;
static id DTWChatContact(UIViewController *vc) {
    for (NSString *k in @[@"GetContact", @"getContact", @"m_contact", @"contact"]) {
        id c = DTWGet(vc, k);
        if (DTWStr(DTWGet(c, @"m_nsUsrName")).length) return c;
    }
    return nil;
}
static id gFwdLogic; // 保持住，转发是异步的
static void DTWForwardMsg(UIWindow *w, UIViewController *vc, id mw) {
    id contact = DTWChatContact(vc);
    NSString *used = @"无";
    if (contact) {
        Class fl = objc_getClass("ForwardMessageLogicController");
        SEL s1 = NSSelectorFromString(@"forwardNoConfirmForMsgList:toContacts:");
        @try {
            gFwdLogic = [[fl alloc] init];
            if ([gFwdLogic respondsToSelector:s1]) {
                used = @"forwardNoConfirmForMsgList:toContacts:";
                ((void (*)(id, SEL, id, id))objc_msgSend)(gFwdLogic, s1, @[mw], @[contact]);
                return;
            }
        } @catch (NSException *e) { used = [NSString stringWithFormat:@"异常:%@", e.reason]; }
    }
    // 兜底：打开微信自己的转发界面
    for (UIView *x = gFwdBubble; x; x = x.superview) {
        if ([x respondsToSelector:@selector(onForward:)]) {
            ((void (*)(id, SEL, id))objc_msgSend)(x, @selector(onForward:), nil);
            return;
        }
    }
    gDResult = [NSString stringWithFormat:@"没转发：contact=%@ 调用=%@", contact ? @"有" : @"无", used];
    DTWDiagShow(w);
}
static void DTWAskForward(UIWindow *w, UIViewController *vc, id mw, UIView *bubble) {
    gFwdBubble = bubble;
    id c = DTWChatContact(vc);
    NSString *nm = nil;
    for (NSString *k in @[@"m_nsRemark", @"m_nsNickName", @"m_nsUsrName"]) { nm = DTWStr(DTWGet(c, k)); if (nm.length) break; }
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:nm.length ? [NSString stringWithFormat:@"发送给 %@？", nm] : @"发送到当前聊天？" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"发送" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { DTWForwardMsg(w, vc, mw); }]];
    [DTWTopVC(w.rootViewController) presentViewController:ac animated:YES completion:nil];
}

// 图片：放进剪贴板再粘贴（微信会弹它自己的发送确认，不自动点）
static void DTWPasteImageWhenInput(UIWindow *w, UIViewController *vc, UIImage *img, int tries) {
    UITextView *input = DTWFindInput(vc.view.window ? vc : DTWTopVC(w.rootViewController));
    if (input) {
        DTWBorrowPasteboard(@[img]);
        [input becomeFirstResponder];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [input paste:nil]; });
        return;
    }
    if (tries <= 0) { gDResult = @"没放进去：找不到文字输入框"; DTWDiagShow(w); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ DTWPasteImageWhenInput(w, vc, img, tries - 1); });
}

// 等聊天页出现后放入：文字填进输入框，图片粘贴，其他消息确认后转发
static NSString *DTWEnc(Class c, NSString *sel, BOOL cls) {
    Method m = cls ? class_getClassMethod(c, NSSelectorFromString(sel)) : class_getInstanceMethod(c, NSSelectorFromString(sel));
    return m ? [NSString stringWithFormat:@"%s", method_getTypeEncoding(m)] : @"无";
}
static NSString *DTWSendFile(UIViewController *vc, NSURL *u) {
    NSString *to = DTWChatUser(vc);
    Class W = objc_getClass("CMessageWrap");
    Class SC = objc_getClass("MMServiceCenter");
    id center = [SC respondsToSelector:@selector(defaultCenter)] ? [SC performSelector:@selector(defaultCenter)] : nil;
    id mgr = [center respondsToSelector:NSSelectorFromString(@"getService:")] ? ((id (*)(id, SEL, Class))objc_msgSend)(center, NSSelectorFromString(@"getService:"), objc_getClass("CMessageMgr")) : nil;
    id cmgr = [center respondsToSelector:NSSelectorFromString(@"getService:")] ? ((id (*)(id, SEL, Class))objc_msgSend)(center, NSSelectorFromString(@"getService:"), objc_getClass("CContactMgr")) : nil;
    NSString *me = DTWStr(DTWGet(DTWGet(cmgr, @"getSelfContact"), @"m_nsUsrName"));
    SEL gen = NSSelectorFromString(@"genFileAppMsgWithFileName:filePath:fileData:");
    SEL add = NSSelectorFromString(@"AddAppMsg:MsgWrap:DataPath:Scene:");
    NSString *info = [NSString stringWithFormat:@"to=%@ me=%@ mgr=%@ gen=%@ add=%@", to, me, mgr ? @"有" : @"无", DTWEnc(W, @"genFileAppMsgWithFileName:filePath:fileData:", YES), DTWEnc([mgr class], @"AddAppMsg:MsgWrap:DataPath:Scene:", NO)];
    if (!to.length || !mgr || ![W respondsToSelector:gen] || ![mgr respondsToSelector:add]) return info;
    @try {
        NSData *d = [NSData dataWithContentsOfURL:u options:NSDataReadingMappedIfSafe error:nil];
        id wrap = ((id (*)(id, SEL, id, id, id))objc_msgSend)(W, gen, u.lastPathComponent, u.path, d);
        if (!wrap) return [info stringByAppendingString:@" wrap=nil"];
        @try { [wrap setValue:to forKey:@"m_nsToUsr"]; } @catch (NSException *e) {}
        if (me.length) @try { [wrap setValue:me forKey:@"m_nsFromUsr"]; } @catch (NSException *e) {}
        ((void (*)(id, SEL, id, id, id, unsigned int))objc_msgSend)(mgr, add, to, wrap, u.path, 0);
    } @catch (NSException *e) { return [info stringByAppendingFormat:@" 异常:%@", e.reason]; }
    return nil;
}
static void DTWAskSendFiles(UIWindow *w, UIViewController *vc, NSArray *urls) {
    id c = DTWChatContact(vc);
    NSString *nm = nil;
    for (NSString *k in @[@"m_nsRemark", @"m_nsNickName", @"m_nsUsrName"]) { nm = DTWStr(DTWGet(c, k)); if (nm.length) break; }
    NSString *what = urls.count == 1 ? [(NSURL *)urls.firstObject lastPathComponent] : [NSString stringWithFormat:@"%lu 个文件", (unsigned long)urls.count];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:nm.length ? [NSString stringWithFormat:@"发送给 %@？", nm] : @"发送到当前聊天？" message:what preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"发送" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *err = nil;
        for (NSURL *u in urls) { err = DTWSendFile(vc, u); if (err) break; }
        if (err) { UIPasteboard.generalPasteboard.string = [@"DTW发文件诊断\n" stringByAppendingString:err]; DTWToast(w, @"文件没发出去，诊断已复制到剪贴板"); }
    }]];
    [DTWTopVC(w.rootViewController) presentViewController:ac animated:YES completion:nil];
}
static void DTWFilesWhenChat(UIWindow *w, NSArray *urls, int tries) {
    UIViewController *top = DTWTopVC(w.rootViewController);
    if (DTWIsChatVC(top) && top.view.window && DTWChatUser(top).length) { DTWAskSendFiles(w, top, urls); return; }
    if (tries <= 0) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ DTWFilesWhenChat(w, urls, tries - 1); });
}
static void DTWDeliverWhenChat(UIWindow *w, UIViewController *vc, NSString *txt, UIImage *img, id fmsg, UIView *bubble, int tries) {
    UIViewController *top = vc ?: DTWTopVC(w.rootViewController);
    if (!DTWIsChatVC(top) || !top.view.window || (fmsg && !DTWChatContact(top))) {
        if (tries <= 0) { gDResult = @"没放进去：没等到聊天页"; DTWDiagShow(w); return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            DTWDeliverWhenChat(w, nil, txt, img, fmsg, bubble, tries - 1);
        });
        return;
    }
    DTWHaptic();
    if (fmsg) { DTWAskForward(w, top, fmsg, bubble); return; }
    if (!DTWFindInput(top)) {
        UIButton *b = DTWFindVoiceToggle(top.view, w);
        [b sendActionsForControlEvents:UIControlEventTouchUpInside];
    }
    if (img) DTWPasteImageWhenInput(w, top, img, 14);
    else DTWInsertWhenInput(w, top, txt, 14);
}

// ===== 文件拖到系统「文件」App =====
static NSString *DTWXmlTag(NSString *x, NSString *tag) {
    if (!x.length) return nil;
    NSRange a = [x rangeOfString:[NSString stringWithFormat:@"<%@>", tag]];
    if (a.location == NSNotFound) return nil;
    NSUInteger st = NSMaxRange(a);
    NSRange b = [x rangeOfString:[NSString stringWithFormat:@"</%@>", tag] options:0 range:NSMakeRange(st, x.length - st)];
    if (b.location == NSNotFound) return nil;
    NSString *v = [x substringWithRange:NSMakeRange(st, b.location - st)];
    if ([v hasPrefix:@"<![CDATA["] && [v hasSuffix:@"]]>"]) v = [v substringWithRange:NSMakeRange(9, v.length - 12)];
    v = [v stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
    v = [v stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    return v.length ? v : nil;
}
// 文件名：消息内容 XML 里的 <title>，没有扩展名就补 <fileext>
static NSString *DTWFileName(id mw) {
    if (DTWOther && ![mw respondsToSelector:NSSelectorFromString(@"m_nsContent")]) return gWWFileName;
    NSString *x = DTWStr(DTWGet(mw, @"m_nsContent"));
    NSString *t = DTWXmlTag(x, @"title");
    NSString *e = DTWXmlTag(x, @"fileext");
    if (t.length && e.length && ![t.pathExtension.lowercaseString isEqualToString:e.lowercaseString]) t = [t stringByAppendingPathExtension:e];
    return t;
}
static NSString *DTWWWFilePath(id msg);
static NSString *DTWFilePathOf(id mw) {
    gFileWhy = nil;
    if (!mw) return nil;
    if (DTWOther && ![mw respondsToSelector:NSSelectorFromString(@"m_nsContent")]) return DTWWWFilePath(mw); // 企业微信/QQ 的消息模型
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray *cands = [NSMutableArray array];
    Class c = [mw class];
    NSArray *users = @[DTWStr(DTWGet(mw, @"m_nsFromUsr")) ?: @"", DTWStr(DTWGet(mw, @"m_nsToUsr")) ?: @""];
    for (NSString *sel in @[@"GetPathOfAppDataByUserName:andMessageWrap:", @"GetPathOfAppDataTempByUserName:andMessageWrap:"]) {
        SEL ss = NSSelectorFromString(sel);
        if (![c respondsToSelector:ss]) continue;
        for (NSString *u in users) {
            if (!u.length) continue;
            @try { id r = ((id (*)(id, SEL, id, id))objc_msgSend)(c, ss, u, mw); if ([r isKindOfClass:NSString.class]) [cands addObject:r]; } @catch (NSException *e) {}
        }
    }
    for (NSString *k in @[@"msgFilePath", @"GetAppAttachmentPath", @"m_weappChatBotAttachFilePath", @"m_nsFilePath"]) { NSString *v = DTWStr(DTWGet(mw, k)); if (v.length) [cands addObject:v]; }
    for (NSString *pth in cands) { BOOL dir = NO; if ([fm fileExistsAtPath:pth isDirectory:&dir] && !dir) return pth; }
    // 兜底：按文件名在微信 Documents 里找
    NSString *title = DTWFileName(mw);
    if (title.length) {
        NSString *docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
        NSDirectoryEnumerator *en = [fm enumeratorAtPath:docs];
        NSString *rel; int n = 0; NSString *best = nil; NSDate *bestD = nil;
        while ((rel = en.nextObject) && n++ < 300000) {
            if (![rel.lastPathComponent isEqualToString:title]) continue;
            NSString *full = [docs stringByAppendingPathComponent:rel];
            NSDate *d = [fm attributesOfItemAtPath:full error:nil].fileModificationDate;
            if (!best || [d compare:bestD] == NSOrderedDescending) { best = full; bestD = d; }
        }
        if (best) return best;
    }
    // 找不到：诊断复制到剪贴板
    NSMutableString *dg = [NSMutableString stringWithFormat:@"DTW文件诊断\nclass=%@ type=%@ title=%@\ncands=%@\ncontent=%@\n", NSStringFromClass(c), DTWGet(mw, @"m_uiMessageType"), title, cands, [DTWStr(DTWGet(mw, @"m_nsContent")) substringToIndex:MIN(600, DTWStr(DTWGet(mw, @"m_nsContent")).length)]];
    gFileWhy = dg;
    return nil;
}

@interface DTWFileDragSource : NSObject <UIDragInteractionDelegate>
@property (nonatomic, strong) NSURL *url;
@property (nonatomic, strong) id obj;
@property (nonatomic, strong) UIView *host;
@property (nonatomic, strong) UIImage *preview;
@property (nonatomic) CGPoint at;
@end
static DTWFileDragSource *gFileSrc;
@implementation DTWFileDragSource
- (NSArray *)dragInteraction:(UIDragInteraction *)i itemsForBeginningSession:(id<UIDragSession>)s {
    if (self.obj) {
        NSItemProvider *pv = [[NSItemProvider alloc] initWithObject:self.obj];
        return pv ? @[[[UIDragItem alloc] initWithItemProvider:pv]] : @[];
    }
    if (!self.url) return @[];
    NSItemProvider *pv = [[NSItemProvider alloc] initWithContentsOfURL:self.url];
    if (!pv) return @[];
    pv.suggestedName = self.url.lastPathComponent;
    NSURL *u = self.url;
    [pv registerFileRepresentationForTypeIdentifier:@"public.content" fileOptions:0 visibility:NSItemProviderRepresentationVisibilityAll
                                        loadHandler:^NSProgress *(void (^done)(NSURL *, BOOL, NSError *)) { done(u, NO, nil); return nil; }];
    return @[[[UIDragItem alloc] initWithItemProvider:pv]];
}
- (UITargetedDragPreview *)dragInteraction:(UIDragInteraction *)i previewForLiftingItem:(UIDragItem *)item session:(id<UIDragSession>)s {
    UIImageView *iv = [[UIImageView alloc] initWithImage:self.preview ?: [UIImage systemImageNamed:@"doc.fill"]];
    CGSize z = self.preview ? self.preview.size : CGSizeMake(48, 48);
    CGFloat k = MIN(1, 200 / MAX(z.width, 1)); iv.bounds = CGRectMake(0, 0, z.width * k, z.height * k);
    iv.center = self.at;
    [self.host addSubview:iv];
    UIDragPreviewParameters *pp = [UIDragPreviewParameters new]; pp.backgroundColor = UIColor.clearColor;
    return [[UITargetedDragPreview alloc] initWithView:iv parameters:pp];
}
- (void)dragInteraction:(UIDragInteraction *)i willAnimateLiftWithAnimator:(id<UIDragAnimating>)a session:(id<UIDragSession>)s {
    UIView *h = self.host;
    [a addCompletion:^(UIViewAnimatingPosition p) { for (UIView *v in h.subviews) if ([v isKindOfClass:UIImageView.class]) [v removeFromSuperview]; }];
}
- (void)dragInteraction:(UIDragInteraction *)i session:(id<UIDragSession>)s didEndWithOperation:(UIDropOperation)op {
    UIView *h = self.host;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [h removeFromSuperview]; });
}
@end

static NSURL *DTWTempCopy(NSString *path, id mw) {
    NSString *name = DTWFileName(mw);
    if (!name.length) name = path.lastPathComponent;
    if (!name.pathExtension.length && path.pathExtension.length) name = [name stringByAppendingPathExtension:path.pathExtension];
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"DTW-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *dst = [dir stringByAppendingPathComponent:name];
    NSError *er = nil;
    if (![NSFileManager.defaultManager copyItemAtPath:path toPath:dst error:&er]) return [NSURL fileURLWithPath:path];
    return [NSURL fileURLWithPath:dst];
}
// 存储到文件（系统拖拽不可用时的兜底）
static void DTWExportPicker(UIWindow *w, NSURL *u) {
    UIViewController *top = DTWTopVC(w.rootViewController);
    UIDocumentPickerViewController *pk = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[u] asCopy:YES];
    [top presentViewController:pk animated:YES completion:nil];
}
// 表情(type 47)：按 md5 在微信 Documents 里找原文件（后台，拖起时开始找）
static NSString *gStickerPath; static id gStickerFor;
static NSString *DTWAttr(NSString *x, NSString *a) {
    NSRange r = [x rangeOfString:[a stringByAppendingString:@"=\""]];
    if (r.location == NSNotFound) return nil;
    NSUInteger st = NSMaxRange(r);
    NSRange e = [x rangeOfString:@"\"" options:0 range:NSMakeRange(st, x.length - st)];
    return e.location == NSNotFound ? nil : [x substringWithRange:NSMakeRange(st, e.location - st)];
}
static void DTWFindSticker(id mw) {
    gStickerPath = nil; gStickerFor = mw;
    NSString *md5 = DTWAttr(DTWStr(DTWGet(mw, @"m_nsContent")), @"md5");
    if (md5.length < 16) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *docs = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
        NSDirectoryEnumerator *en = [NSFileManager.defaultManager enumeratorAtPath:docs];
        NSString *rel; int n = 0;
        while ((rel = en.nextObject) && n++ < 400000) {
            NSString *lp = rel.lastPathComponent;
            if ([lp hasPrefix:md5] && ![lp hasSuffix:@"_thumb"]) {
                NSString *full = [docs stringByAppendingPathComponent:rel];
                dispatch_async(dispatch_get_main_queue(), ^{ if (gStickerFor == mw) gStickerPath = full; });
                return;
            }
        }
    });
}
static NSURL *DTWStickerURL(NSString *path) {
    NSData *d = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (d.length < 8) return nil;
    const unsigned char *b = d.bytes;
    NSString *ext = (b[0] == 'G' && b[1] == 'I' && b[2] == 'F') ? @"gif" : (b[0] == 0x89 && b[1] == 'P') ? @"png" : (b[0] == 0xFF && b[1] == 0xD8) ? @"jpg" : nil;
    if (!ext) return nil; // wxam 等私有格式不用
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"DTW-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *dst = [dir stringByAppendingPathComponent:[@"表情." stringByAppendingString:ext]];
    return [d writeToFile:dst atomically:NO] ? [NSURL fileURLWithPath:dst] : nil;
}
// 把手指交给真正的系统拖拽，然后打开选中的 App
static BOOL DTWHandOff(UIWindow *w, UITouch *t, NSString *txt, UIImage *img, id mw, UIImage *preview, NSArray *app) {
    NSURL *u = nil; id obj = img ?: (txt.length ? txt : nil);
    if (!obj && [DTWGet(mw, @"m_uiMessageType") intValue] == 47) { // 表情：原文件（GIF 能动），找不到就用屏幕上的样子
        if (gStickerFor == mw && gStickerPath) u = DTWStickerURL(gStickerPath);
        if (!u) obj = preview;
    }
    if (!obj && !u) {
        NSString *path = DTWFilePathOf(mw);
        if (!path) {
            if (gFileWhy) UIPasteboard.generalPasteboard.string = gFileWhy;
            DTWToast(w, @"这条消息的文件还没下载到手机（先点开一次）\n诊断已复制到剪贴板");
            return NO;
        }
        u = DTWTempCopy(path, mw);
    }
    SEL sel = NSSelectorFromString(@"_immediatelyBeginDragWithTouch:completion:");
    if (!t || ![UIDragInteraction instancesRespondToSelector:sel]) {
        if (u) DTWExportPicker(w, u); else DTWToast(w, @"系统不支持跨 App 拖拽交接");
        return NO;
    }
    UIView *host = [[UIView alloc] initWithFrame:w.bounds];
    host.userInteractionEnabled = NO; host.backgroundColor = UIColor.clearColor;
    [w addSubview:host];
    gFileSrc = [DTWFileDragSource new];
    gFileSrc.url = u; gFileSrc.obj = obj; gFileSrc.host = host; gFileSrc.preview = preview; gFileSrc.at = [t locationInView:w];
    UIDragInteraction *di = [[UIDragInteraction alloc] initWithDelegate:gFileSrc];
    di.enabled = YES;
    [host addInteraction:di];
    @try { ((void (*)(id, SEL, id, id))objc_msgSend)(di, sel, t, ^(BOOL ok) {}); }
    @catch (NSException *e) { [host removeFromSuperview]; if (u) DTWExportPicker(w, u); return NO; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ DTWOpenApp(app); });
    return YES;
}
__attribute__((unused)) static BOOL DTWIsFileMsg(id mw) {
    if (!mw) return NO;
    if ([DTWGet(mw, @"m_uiMessageType") intValue] != 49) return NO;
    NSNumber *at = DTWGet(mw, @"m_uiAppMsgInnerType");
    return !at || at.intValue == 6 || at.intValue == 74;
}


// 直接在窗口层跟踪手指（手势会被微信菜单/选字取消，触摸事件不会）
static __weak UITouch *gTrTouch; static CFTimeInterval gTrStart; static CGPoint gTrStartW; static BOOL gTrMoved, gTrGaveUp;
static __weak UIScrollView *gTrList; static NSString *gTrText, *gTrWhy; static UIImage *gTrImage, *gFloatImage; static id gTrMsg, gFloatMsg; static __weak UIView *gTrView; static __weak UIViewController *gTrVC;
static BOOL gTrFav;
static void DTWTrack(UIWindow *w, UIEvent *e) {
    if (e.type != UIEventTypeTouches) return;
    NSSet *all = [e allTouches];
    UITouch *t = gTrTouch;
    if (!t || ![all containsObject:t]) {
        if (all.count != 1) return;
        UITouch *n = all.anyObject;
        if (n.phase != UITouchPhaseBegan || n.window != w) return;
        if (!DTWEnabled()) return;
        gTrTouch = n; gTrStart = CACurrentMediaTime(); gTrStartW = [n locationInView:w];
        gTrFav = NO;
        gTrMoved = NO; gTrGaveUp = NO; gTrList = nil; gTrText = nil; gTrView = nil; gTrWhy = nil; gTrVC = nil; gTrImage = nil; gTrMsg = nil;
        // 按下那一刻就把消息读好（之后微信菜单/高亮会改动视图）
        UIScrollView *l = DTWListAt(w, w, gTrStartW);
        UIViewController *vc = nil;
        for (UIResponder *r = l.nextResponder; r; r = r.nextResponder)
            if ([r isKindOfClass:UIViewController.class]) { if (DTWIsChatVC((UIViewController *)r)) { vc = (UIViewController *)r; break; } }
        if (gIsWeCom && l && !vc) { // 企业微信收藏列表：按住的那一行整体当文件拖（用户 18:24 要试）
            UIViewController *top = DTWTopVC(w.rootViewController);
            if ([NSStringFromClass(top.class).lowercaseString containsString:@"fav"] && DTWFavSrcOn()) {
                UIView *cell = nil;
                if ([l isKindOfClass:UITableView.class]) { NSIndexPath *ip = [(UITableView *)l indexPathForRowAtPoint:[l convertPoint:gTrStartW fromView:w]]; if (ip) cell = [(UITableView *)l cellForRowAtIndexPath:ip]; }
                else if ([l isKindOfClass:UICollectionView.class]) { NSIndexPath *ip = [(UICollectionView *)l indexPathForItemAtPoint:[l convertPoint:gTrStartW fromView:w]]; if (ip) cell = [(UICollectionView *)l cellForItemAtIndexPath:ip]; }
                if (cell) { gTrList = l; gTrVC = top; gTrView = cell; gTrMsg = cell; gTrFav = YES; gTrWhy = [@"收藏行 " stringByAppendingString:NSStringFromClass(cell.class)]; return; }
                gTrWhy = [@"收藏页没找到行 " stringByAppendingString:NSStringFromClass(top.class)];
                return;
            }
        }
        if (!l || !vc) {
            UIViewController *top = DTWTopVC(w.rootViewController);
            if (DTWIsChatVC(top)) gTrWhy = l ? [NSString stringWithFormat:@"列表不在聊天页里(%@)", NSStringFromClass(l.class)] : @"按下处没找到消息列表";
            else gTrGaveUp = YES;
            return;
        }
        gTrList = l; gTrVC = vc;
        gTrText = DTWBubbleText(l, [l convertPoint:gTrStartW fromView:w]);
        gTrView = gBubbleView; gTrWhy = gBubbleWhy; gTrImage = gBubbleImage; gTrMsg = gBubbleMsg;
        if (!gTrText.length && !gTrImage && !gTrMsg && [gTrWhy isEqualToString:@"没点在消息上"]) gTrGaveUp = YES;
        return;
    }
    if (all.count > 1) { gTrGaveUp = YES; }
    CGPoint pw = [t locationInView:w];
    UIViewController *cvc = gTrVC ?: DTWTopVC(w.rootViewController);
    UITextView *input = DTWFindInput(cvc);
    CGRect zone = input ? CGRectInset([input convertRect:input.bounds toView:w], -20, -30)
                        : CGRectMake(0, w.bounds.size.height - 140, w.bounds.size.width, 140);
    if (t.phase == UITouchPhaseMoved && !gFloat && !gTrGaveUp) {
        CGFloat d = hypot(pw.x - gTrStartW.x, pw.y - gTrStartW.y);
        if (CACurrentMediaTime() - gTrStart < 0.4) { if (d > 10) gTrGaveUp = YES; return; } // 普通滑动/滚动
        if (d < 18) return;
        gTrGaveUp = YES; // 只判断一次
        UIScrollView *l = gTrList;
        NSString *txt = gTrText;
        UIView *bv = gTrView;
        if ((!txt.length && !gTrImage && !gTrMsg) || !bv.window || !l) {
            gDResult = [@"没拖起：" stringByAppendingString:gTrWhy ?: @"气泡视图没了"]; DTWDiagShow(w);
            if (DTWOther) { UIPasteboard.generalPasteboard.string = [NSString stringWithFormat:@"DTW诊断(拖消息)\n原因=%@\n%@", gTrWhy, DTWWWInfo(w, gTrStartW)]; DTWToast(w, @"这条消息拖不起来，诊断已复制到剪贴板"); }
            return;
        }
        DTWHideMenus();
        if (gTrMsg && [DTWGet(gTrMsg, @"m_uiMessageType") intValue] == 47) DTWFindSticker(gTrMsg);
        gFloatText = txt; gFloatImage = gTrImage; gFloatMsg = gTrMsg; gTrList = l;
        gFloatHome = [bv convertRect:bv.bounds toView:w];
        gFloat = [bv snapshotViewAfterScreenUpdates:NO] ?: [[UIView alloc] init];
        gFloat.frame = gFloatHome;
        gFloat.userInteractionEnabled = NO;
        gFloat.alpha = 0.9;
        gFloat.layer.shadowOpacity = 0.3; gFloat.layer.shadowRadius = 8; gFloat.layer.shadowOffset = CGSizeMake(0, 4);
        [w addSubview:gFloat];
        l.scrollEnabled = NO; l.scrollEnabled = YES; // 打断列表滚动
        l.scrollEnabled = NO;
        [UIView animateWithDuration:0.15 animations:^{ gFloat.transform = CGAffineTransformMakeScale(1.05, 1.05); }];
    }
    if (!gFloat) return;
    UIViewController *topNow = DTWTopVC(w.rootViewController);
    BOOL inChatNow = DTWIsChatVC(topNow);
    if (inChatNow) { cvc = topNow; input = DTWFindInput(cvc);
        zone = input ? CGRectInset([input convertRect:input.bounds toView:w], -20, -30)
                     : CGRectMake(0, w.bounds.size.height - 140, w.bounds.size.width, 140); }
    if (t.phase == UITouchPhaseMoved || t.phase == UITouchPhaseStationary) {
        gFloat.center = CGPointMake(pw.x, pw.y - 20);
        [w bringSubviewToFront:gFloat];
        BOOL overInput = inChatNow && CGRectContainsPoint(zone, pw) && gDockHot < 0;
        DTWLightInput(overInput ? input : nil);
        // 拖着换人：聊天页左边缘/左上角返回，列表上悬停会话打开
        // 底部选 App：停在图标上 0.4s → 交给系统拖拽并打开那个 App
        {
            { // 聊天页：浮在输入框上面，不挡输入框；其它页：贴底
                CGFloat bt = w.bounds.size.height - MAX(w.safeAreaInsets.bottom, 10);
                if (inChatNow && input) bt = MIN(bt, [input convertRect:input.bounds toView:w].origin.y - 14);
                DTWDockFloat(w, bt);
            }
            NSArray *ap = DTWDockHover(pw);
            if (ap) {
                UIView *fv = gFloat;
                UIGraphicsImageRenderer *rd = [[UIGraphicsImageRenderer alloc] initWithSize:fv.bounds.size];
                UIImage *pvImg = [rd imageWithActions:^(UIGraphicsImageRendererContext *cx) { [fv drawViewHierarchyInRect:fv.bounds afterScreenUpdates:NO]; }];
                NSString *tx = gFloatText; UIImage *im = gFloatImage; id fm = gFloatMsg;
                DTWClearHover(); DTWLightInput(nil); DTWDockHide();
                gTrList.scrollEnabled = YES;
                [gFloat removeFromSuperview]; gFloat = nil; gFloatText = nil; gFloatImage = nil; gFloatMsg = nil;
                gTrTouch = nil;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ DTWRestoreMenus(); });
                DTWHandOff(w, t, tx, im, fm, pvImg, ap);
                return;
            }
            if (gDockHot >= 0) { DTWClearHover(); DTWLightInput(nil); return; }
        }
        if (!overInput && !gTrFav) {
            UIViewController *before = topNow;
            DTWHover(w, pw);
            if (DTWTopVC(w.rootViewController) != before) gTrList.scrollEnabled = YES;
            if (gRingView) [w bringSubviewToFront:gRingView];
        } else DTWClearHover();
        return;
    }
    if (t.phase == UITouchPhaseEnded || t.phase == UITouchPhaseCancelled) {
        BOOL onDock = gDockHot >= 0;
        NSString *dockKind = DTWDockKind();
        BOOL onHere = DTWDockOnHere();
        DTWDockHide();
        DTWClearHover();
        gTrList.scrollEnabled = YES;
        DTWLightInput(nil);
        UIView *f = gFloat; gFloat = nil;
        NSString *txt = gFloatText; gFloatText = nil;
        UIImage *img = gFloatImage; gFloatImage = nil;
        id fmsg = gFloatMsg; gFloatMsg = nil;
        UIView *srcBubble = gTrView;
        gTrTouch = nil;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ DTWRestoreMenus(); });
        BOOL has = (txt.length || img || fmsg) && !onDock;
        if (DTWReleaseKind(dockKind) && t.phase == UITouchPhaseEnded) {
            [f removeFromSuperview];
            NSMutableArray *its = [NSMutableArray array];
            // 先认消息本身（文件/表情）；拿不到再用截图或文字。之前截图优先，文件消息有时被存成图片
            if (fmsg) {
                NSString *pth = nil;
                if ([DTWGet(fmsg, @"m_uiMessageType") intValue] == 47 && gStickerFor == fmsg && gStickerPath) { NSURL *su = DTWStickerURL(gStickerPath); if (su) [its addObject:su]; }
                else if ((pth = DTWFilePathOf(fmsg))) [its addObject:DTWTempCopy(pth, fmsg)];
            }
            if (!its.count && fmsg && [DTWGet(fmsg, @"m_uiMessageType") intValue] == 49) { // 文件消息没取到文件：不拿截图顶替（之前 deb 变成图片就是这样）
                UIPasteboard.generalPasteboard.string = gFileWhy ?: @"DTW文件诊断：没取到文件路径";
                DTWToast(w, @"没取到这个文件（可能还没下载），诊断已复制到剪贴板");
                return;
            }
            if (!its.count) { if (img) [its addObject:img]; else if (txt.length) [its addObject:txt]; }
            DTWSendToWW(dockKind, its);
            return;
        }
        int kind = 0;
        UIView *row = (!inChatNow && has && t.phase == UITouchPhaseEnded) ? DTWCellAt(w, pw, &kind) : nil;
        BOOL here = inChatNow && CGRectContainsPoint(zone, pw) && has && t.phase == UITouchPhaseEnded; (void)onHere;
        if (row || here) {
            CGPoint to = row ? pw : CGPointMake(CGRectGetMidX(zone), CGRectGetMidY(zone));
            [UIView animateWithDuration:0.2 animations:^{ f.center = to; f.transform = CGAffineTransformMakeScale(0.2, 0.2); f.alpha = 0; }
                             completion:^(BOOL x) { [f removeFromSuperview]; }];
            if (row) DTWActivate(w, row, kind); // 松在会话上：先进这个人的聊天
            DTWDeliverWhenChat(w, here ? cvc : nil, txt, img, fmsg, srcBubble, 27);
        } else {
            CGRect home = gFloatHome;
            [UIView animateWithDuration:0.2 animations:^{ f.transform = CGAffineTransformIdentity; f.frame = home; f.alpha = 0.3; }
                             completion:^(BOOL x) { [f removeFromSuperview]; }];
        }
    }
}
static void DTWAddBubblePan(UIWindow *w) {}

%group WeChat
%hook UIWindow
- (void)sendEvent:(UIEvent *)e {
    %orig;
    @try { DTWTrack(self, e); } @catch (NSException *x) {}
}
%end
%hook UIDropInteraction
- (instancetype)initWithDelegate:(id)delegate {
    if (delegate && delegate != gDropDelegate) DTWHookOtherDrop(object_getClass(delegate));
    return %orig;
}
%end
%hook UIWindow
- (void)becomeKeyWindow {
    %orig;
    DTWAttach(self);
}
- (void)makeKeyAndVisible {
    %orig;
    DTWAttach(self);
}
%end
%end


#pragma mark - 企业微信：诊断（摸清页面结构）
static NSString *DTWProps(Class c, NSArray *keys) {
    NSMutableArray *a = [NSMutableArray array];
    for (Class k = c; k && k != UIView.class && k != UIViewController.class && k != NSObject.class && a.count < 14; k = class_getSuperclass(k)) {
        unsigned int n = 0; objc_property_t *ps = class_copyPropertyList(k, &n);
        for (unsigned i = 0; i < n && a.count < 14; i++) {
            NSString *nm = @(property_getName(ps[i]));
            for (NSString *key in keys) if ([nm rangeOfString:key options:NSCaseInsensitiveSearch].location != NSNotFound) { [a addObject:nm]; break; }
        }
        free(ps);
    }
    return [a componentsJoinedByString:@","];
}
static NSString *DTWWWInfo(UIWindow *w, CGPoint p) {
    NSMutableString *m = [NSMutableString string];
    UIViewController *top = DTWTopVC(w.rootViewController);
    [m appendFormat:@"页=%@\n", NSStringFromClass(top.class)];
    [m appendFormat:@"页属性=%@\n", DTWProps(top.class, @[@"conv", @"session", @"contact", @"chat", @"input", @"table", @"list"])];
    NSMutableArray *chain = [NSMutableArray array];
    UIView *hit = [w hitTest:p withEvent:nil];
    UIView *cell = nil; UIScrollView *list = nil;
    for (UIView *x = hit; x && chain.count < 10; x = x.superview) {
        [chain addObject:NSStringFromClass(x.class)];
        if (!cell && ([x isKindOfClass:UITableViewCell.class] || [x isKindOfClass:UICollectionViewCell.class])) cell = x;
        if (!list && ([x isKindOfClass:UITableView.class] || [x isKindOfClass:UICollectionView.class])) list = (UIScrollView *)x;
    }
    [m appendFormat:@"命中=%@\n", [chain componentsJoinedByString:@"<"]];
    if (cell) [m appendFormat:@"行=%@ 属性=%@\n", NSStringFromClass(cell.class), DTWProps(cell.class, @[@"model", @"msg", @"message", @"conv", @"session", @"item", @"data"])];
    if (list) {
        UIViewController *lvc = nil;
        for (UIResponder *r = list.nextResponder; r; r = r.nextResponder) if ([r isKindOfClass:UIViewController.class]) { lvc = (UIViewController *)r; break; }
        [m appendFormat:@"列表=%@ 所在页=%@ 代理=%@\n", NSStringFromClass(list.class), NSStringFromClass(lvc.class), NSStringFromClass([(id)list delegate] ? [[(id)list delegate] class] : nil)];
    }
    NSMutableArray *tvs = [NSMutableArray array];
    DTWCollectTextViews(top.view, tvs);
    for (UITextView *tv in tvs) [m appendFormat:@"输入框=%@ 代理=%@\n", NSStringFromClass(tv.class), NSStringFromClass(tv.delegate.class)];
    return m;
}

#pragma mark - Sileo 端：取出来源 App 放进剪贴板的 .deb，交给 Sileo 自己的「打开本地 deb」
static void DTWSileoTake(void) {
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    if (![pb containsPasteboardTypes:@[@"com.hark.dtw.intent"]]) return;
    NSMutableArray *debs = [NSMutableArray array]; int other = 0;
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[@"CrossDrop-" stringByAppendingString:NSUUID.UUID.UUIDString]];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSDictionary *it in pb.items) {
        NSData *k = it[@"com.hark.dtw.intent"], *n = it[@"com.hark.dtw.name"], *d = it[@"com.hark.dtw.file"];
        if (![k isKindOfClass:NSData.class] || ![d isKindOfClass:NSData.class]) continue;
        if (![[[NSString alloc] initWithData:k encoding:NSUTF8StringEncoding] isEqualToString:@"__sileo"]) return; // 给企业微信的，不碰
        NSString *nm = [n isKindOfClass:NSData.class] ? [[NSString alloc] initWithData:n encoding:NSUTF8StringEncoding] : @"";
        if (![nm.pathExtension.lowercaseString isEqualToString:@"deb"]) { other++; continue; }
        NSString *f = [dir stringByAppendingPathComponent:nm.lastPathComponent];
        if ([d writeToFile:f atomically:NO]) [debs addObject:[NSURL fileURLWithPath:f]];
    }
    pb.items = @[];
    if (!debs.count) { DTWToast(nil, other ? @"Sileo 只能装 .deb 文件" : @"没取到 .deb"); return; }
    id<UIApplicationDelegate> ad = UIApplication.sharedApplication.delegate;
    SEL op = @selector(application:openURL:options:);
    if (![ad respondsToSelector:op]) {
        pb.string = [NSString stringWithFormat:@"DTW Sileo诊断：代理 %@ 不接 openURL", NSStringFromClass([(NSObject *)ad class])];
        DTWToast(nil, @"Sileo 没接住，诊断已复制到剪贴板"); return;
    }
    for (NSUInteger i = 0; i < debs.count; i++)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(i * 1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @try { [ad application:UIApplication.sharedApplication openURL:debs[i] options:@{}]; }
            @catch (NSException *e) { pb.string = [@"DTW Sileo诊断：" stringByAppendingString:e.reason ?: e.name]; DTWToast(nil, @"Sileo 打开失败，诊断已复制"); }
        });
    if (other) DTWToast(nil, [NSString stringWithFormat:@"跳过 %d 个不是 .deb 的文件", other]);
}

%ctor {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    if ([bid isEqualToString:@"com.apple.springboard"]) { // 只做一件事：把设置里的图标开关同步给各 App
        DTWMirrorPrefs();
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, (CFNotificationCallback)(void *)DTWPrefsChanged, CFSTR("com.hark.dragtowechat/changed"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, (CFNotificationCallback)(void *)DTWRespring, CFSTR("com.hark.dragtowechat/respring"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        return;
    }
    if ([bid isEqualToString:@"org.coolstar.SileoStore"]) {
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                                                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *nt) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ @try { DTWSileoTake(); } @catch (NSException *e) {} });
        }];
        return;
    }
    if ([bid isEqualToString:@"com.apple.mobileslideshow"] || [bid isEqualToString:@"com.apple.mobilenotes"] || [bid isEqualToString:@"com.apple.mobilesafari"] || [bid isEqualToString:@"com.apple.DocumentsApp"] || [bid isEqualToString:@"com.apple.MobileSMS"] || [bid isEqualToString:@"com.tigisoftware.Filza"]) {
        gIsPhotos = [bid isEqualToString:@"com.apple.mobileslideshow"];
        gHooked = [NSMutableSet set];
        gEdgeDrop = [DTWEdgeDrop new];
        gEdgeDropAny = gEdgeDrop;
        gDiag = [NSMutableArray array];
        %init(Photos);
        if ([bid isEqualToString:@"com.apple.DocumentsApp"]) [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                                                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *nt) {
            int tok = 0; uint64_t t = 0;
            if (notify_register_check("com.hark.dtw.files.local", &tok) != NOTIFY_STATUS_OK) return;
            notify_get_state(tok, &t);
            if (t && (uint64_t)time(NULL) - t <= 8) {
                notify_set_state(tok, 0);
                NSURL *g = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:@"group.com.apple.FileProvider.LocalStorage"];
                NSString *dir = [g.path stringByAppendingPathComponent:@"File Provider Storage"];
                if (dir && [NSFileManager.defaultManager fileExistsAtPath:dir]) {
                    NSString *enc = [dir stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet];
                    [UIApplication.sharedApplication openURL:[NSURL URLWithString:[@"shareddocuments://" stringByAppendingString:enc]] options:@{} completionHandler:nil];
                } else {
                    UIPasteboard.generalPasteboard.string = [NSString stringWithFormat:@"DTW文件跳我的iPhone失败 group=%@", g.path ?: @"nil"];
                    DTWToast(nil, @"没找到「我的 iPhone」目录，诊断已复制");
                }
            }
            notify_cancel(tok);
        }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                                                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *nt) {
            DTWAttachEdge(DTWKeyWindow());
        }];
    } else if ([bid isEqualToString:kWX] || [bid hasPrefix:@"com.tencent.xin"] || [bid isEqualToString:@"com.tencent.ww"] || [bid isEqualToString:@"com.tencent.mqq"]) {
        gIsWeCom = [bid isEqualToString:@"com.tencent.ww"];
        gIsQQ = [bid isEqualToString:@"com.tencent.mqq"];
        if (gIsWeCom) [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                                                                      queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *nt) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ @try { DTWWWTakeIntent(); } @catch (NSException *e) {} });
        }];
        gHooked = [NSMutableSet set];
        gOthers = [NSMutableOrderedSet orderedSet];
        gDropDelegate = [DTWDropDelegate new];
        gBubblePan = [DTWBubblePan new];
        %init(WeChat);
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil
                                                         queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *nt) {
            DTWAttach(DTWKeyWindow());
        }];
    }
}
