#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

#define KEY_HIDDEN @"WWTB_hidden"
#define KEY_SC @"WWTB_shortcuts"
static NSMutableArray *gCrumbs;
static void WWLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1,2);
static void WWLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt); NSString *m = [[NSString alloc] initWithFormat:fmt arguments:ap]; va_end(ap);
    if (!gCrumbs) gCrumbs = [NSMutableArray array];
    [gCrumbs addObject:m]; if (gCrumbs.count > 40) [gCrumbs removeObjectAtIndex:0];
    [[NSUserDefaults standardUserDefaults] setObject:gCrumbs forKey:@"WWTB_crumbs"];
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"WWTB_busy"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    static NSUInteger gen = 0; NSUInteger my = ++gen;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (my == gen) [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"WWTB_busy"]; });
}
static void WWDone(void) { [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"WWTB_busy"]; }
static void WWExc(NSException *e) {
    WWLog(@"EXC %@: %@ %@", e.name, e.reason, [[e.callStackSymbols subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)12, e.callStackSymbols.count))] componentsJoinedByString:@" / "]);
}
static NSUncaughtExceptionHandler *gPrevHandler;
static void WWUncaught(NSException *e) { WWExc(e); if (gPrevHandler) gPrevHandler(e); }
static void WWRecordStart(NSString *name, UITabBarController *tbc);
static WKWebView *WWFindWeb(UIView *v);
static NSArray *kAllShortcuts;   // 审批 收藏 微盘
static NSArray *gOrig;           // original tab VCs
static __weak UITabBarController *gTBC;
static BOOL gInternal;
static BOOL gSafe;

@interface WWShortcutVC : UIViewController
@property (nonatomic, copy) NSString *target;
@property (nonatomic) BOOL opened;
@property (nonatomic) int tries;
@property (nonatomic, strong) UILabel *status;
@property (nonatomic, weak) UIViewController *capRoot;
@property (nonatomic, weak) UINavigationController *capTabNav;
@property (nonatomic) BOOL captured;
@property (nonatomic, copy) NSString *nextTarget;
@property (nonatomic, copy) NSString *viaMore;
@property (nonatomic) BOOL replaying;
@property (nonatomic) int presentRetries;
@property (nonatomic) int ptRetry;
@property (nonatomic) NSInteger curStep;
@property (nonatomic) int waitLast;
@property (nonatomic) BOOL hostTried;
@property (nonatomic) BOOL skipDirect;
@property (nonatomic) BOOL infoDone;
@property (nonatomic) BOOL usedPath;
@property (nonatomic) BOOL checkWaiting;
@property (nonatomic) BOOL fastCheck;
@property (nonatomic, strong) UIViewController *deferredPage;
@property (nonatomic) BOOL subDone;
@property (nonatomic) CFAbsoluteTime lastReopen;
@property (nonatomic) int subGen;
@property (nonatomic) int autoRetry;
@property (nonatomic) int subTaps;
@property (nonatomic) BOOL jumped;
@property (nonatomic, weak) UIViewController *subVC;
@property (nonatomic, copy) NSString *homeURL;
- (void)hostPage:(UIViewController *)last;
- (void)attempt;
- (void)checkHosted:(UINavigationController *)pn tries:(int)n;
@property (nonatomic, strong) UINavigationController *tempNav;
@property (nonatomic, strong) NSHashTable *preViews;
@property (nonatomic, strong) UIViewController *embedded;
@property (nonatomic, strong) UIView *backCover;
- (void)closeDrawerIfShifted;
- (void)dropTemp;
- (void)fitPresented;
- (void)closeEmbedded;
- (void)reopen;
@property (nonatomic, strong) NSArray *steps;
@property (nonatomic, weak) UINavigationController *ctxNav;
- (void)capture:(UIViewController *)vc;
- (void)hostPage:(UIViewController *)last;
- (void)attempt;
- (void)selectSub:(NSString *)name in:(UIViewController *)vc tries:(int)n;
- (void)capturePresentedNav:(UINavigationController *)vc animated:(BOOL)a completion:(void (^)(void))c;
@end

static NSString *WWTitle(UIViewController *vc) {
    NSString *c = objc_getAssociatedObject(vc, "wwtbTitle");
    if (c) return c;
    NSString *t = vc.tabBarItem.title;
    if (!t.length) t = vc.title;
    if (!t.length && [vc isKindOfClass:[UINavigationController class]]) t = ((UINavigationController *)vc).viewControllers.firstObject.title;
    if (!t.length) {
        NSString *rc = [vc isKindOfClass:[UINavigationController class]] ? NSStringFromClass([((UINavigationController *)vc).viewControllers.firstObject class]) : @"";
        if ([gOrig containsObject:vc] || [rc rangeOfString:@"Workbench" options:NSCaseInsensitiveSearch].location != NSNotFound || [rc rangeOfString:@"App" ].location != NSNotFound) t = @"工作台";
    }
    if (t.length) objc_setAssociatedObject(vc, "wwtbTitle", t, OBJC_ASSOCIATION_COPY);
    return t ?: @"";
}
static NSUserDefaults *WWDefs(void) { return [NSUserDefaults standardUserDefaults]; }
static NSArray *WWHidden(void) { return [WWDefs() arrayForKey:KEY_HIDDEN] ?: @[@"邮件", @"文档", @"工作台"]; }
static NSArray *WWShortcutsOn(void) { return [WWDefs() arrayForKey:KEY_SC] ?: kAllShortcuts; }
static BOOL WWIsMain(NSArray *vcs) {
    if (vcs.count < 3) return NO;
    for (UIViewController *vc in vcs) if ([WWTitle(vc) isEqualToString:@"消息"]) return YES;
    return NO;
}

static NSMutableDictionary *gSCNavs;
static CGSize WWNativeIconSize(void) {
    for (UIViewController *vc in gOrig) { UIImage *im = vc.tabBarItem.image; if (im.size.width > 10) return im.size; }
    return CGSizeMake(28, 28);
}
static UIImage *WWFit(UIImage *src, CGSize box, CGFloat fill, BOOL tmpl) {
    if (!src) return nil;
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat]; f.opaque = NO;
    UIImage *out = [[[UIGraphicsImageRenderer alloc] initWithSize:box format:f] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGFloat s = MIN(box.width * fill / src.size.width, box.height * fill / src.size.height);
        CGSize d = CGSizeMake(src.size.width * s, src.size.height * s);
        [src drawInRect:CGRectMake((box.width - d.width) / 2, (box.height - d.height) / 2, d.width, d.height)];
    }];
    return [out imageWithRenderingMode:tmpl ? UIImageRenderingModeAlwaysTemplate : UIImageRenderingModeAlwaysOriginal];
}
static UIImage *WWTabIcon(NSString *name) {
    CGSize box = WWNativeIconSize();
    // all monochrome, same line style and canvas as WeCom's own tab icons; 收藏 uses a box like WeCom's 收藏 icon
    NSString *sym = [name isEqualToString:@"审批"] ? @"checkmark.seal" : [name isEqualToString:@"收藏"] ? @"cube" : @"externaldrive";
    box = CGSizeMake(round(box.width * 1.15), round(box.height * 1.15));   // WeCom's glyphs fill their canvas; SF Symbols have more padding
    UIImage *si = [UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:box.height weight:UIImageSymbolWeightMedium]];
    return WWFit([si imageWithTintColor:UIColor.blackColor], box, 1.0, YES);
}
static UINavigationController *WWShortcutNav(NSString *name) {
    if (!gSCNavs) gSCNavs = [NSMutableDictionary dictionary];
    UINavigationController *n = gSCNavs[name];
    if (!n) {
        WWShortcutVC *s = [WWShortcutVC new]; s.target = name; s.title = name;
        if (!n) n = [[UINavigationController alloc] initWithRootViewController:s];
        n.tabBarItem = [[UITabBarItem alloc] initWithTitle:name image:WWTabIcon(name) tag:0x5757];
        gSCNavs[name] = n;
    }
    return n;
}

static void WWApply(UITabBarController *tbc) {
    if (!gOrig) return;
    NSArray *hidden = WWHidden();
    NSMutableArray *out = [NSMutableArray array];
    for (UIViewController *vc in gOrig) if (![hidden containsObject:WWTitle(vc)]) [out addObject:vc];
    for (NSString *s in kAllShortcuts) if ([WWShortcutsOn() containsObject:s]) [out addObject:WWShortcutNav(s)];
    if (!out.count) out = [gOrig mutableCopy];
    gInternal = YES;
    [tbc setViewControllers:out animated:NO];
    if ([tbc.selectedViewController.tabBarItem tag] == 0x5757 || !tbc.selectedViewController) tbc.selectedIndex = 0;
    gInternal = NO;
}

static NSString *WWTextOf(UIView *v) {
    NSString *t = nil;
    @try {
        if ([v isKindOfClass:[UIButton class]]) t = [(UIButton *)v titleForState:UIControlStateNormal];
        if (!t.length && [v respondsToSelector:@selector(text)]) { id x = [(id)v text]; if ([x isKindOfClass:[NSString class]]) t = x; }
        if (!t.length && [v respondsToSelector:@selector(attributedText)]) { id x = [(id)v attributedText]; if ([x isKindOfClass:[NSAttributedString class]]) t = [x string]; }
        if (!t.length) for (CALayer *l in v.layer.sublayers) if ([l isKindOfClass:[CATextLayer class]]) { id x = ((CATextLayer *)l).string; t = [x isKindOfClass:[NSString class]] ? x : [x isKindOfClass:[NSAttributedString class]] ? [x string] : nil; if (t.length) break; }
        if (!t.length) t = v.accessibilityLabel;
    } @catch (NSException *e) {}
    return [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}
static void WWCollectD(UIView *v, NSMutableArray *labels, NSMutableArray *texts, int depth) {
    if (depth > 0 && (v.hidden || v.alpha < 0.01)) return;
    if ([v isKindOfClass:[UITabBar class]]) return;
    NSString *t = WWTextOf(v);
    if (t.length && t.length < 40) { [labels addObject:v]; [texts addObject:t]; }
    for (UIView *s in v.subviews) WWCollectD(s, labels, texts, depth + 1);
}
static void WWDump2(UIView *v, int d, NSMutableString *o) {
    if (d > 14) return;
    NSString *t = WWTextOf(v);
    [o appendFormat:@"%*s%@%@%@\n", d, "", NSStringFromClass([v class]), v.hidden ? @" H" : @"", t.length ? [NSString stringWithFormat:@" \"%@\"", t.length > 12 ? [t substringToIndex:12] : t] : @""];
    for (UIView *s in v.subviews) WWDump2(s, d + 1, o);
}
static void WWPrime(UIView *v) {
    if ([v isKindOfClass:[UICollectionView class]]) {
        UICollectionView *cv = (UICollectionView *)v;
        if ([cv.delegate respondsToSelector:@selector(collectionView:willDisplayCell:forItemAtIndexPath:)])
            for (UICollectionViewCell *c in cv.visibleCells) { NSIndexPath *ip = [cv indexPathForCell:c]; if (ip) @try { [cv.delegate collectionView:cv willDisplayCell:c forItemAtIndexPath:ip]; } @catch (NSException *e) {} }
    }
    for (UIView *s in v.subviews) WWPrime(s);
}
static void WWCollect(UIView *v, NSMutableArray *labels, NSMutableArray *texts) { WWPrime(v); WWCollectD(v, labels, texts, 0); }
static NSUInteger WWFind(NSArray *ts, NSString *target) {
    NSUInteger i = [ts indexOfObject:target];
    if (i != NSNotFound) return i;
    for (NSUInteger k = 0; k < ts.count; k++) { NSString *t = ts[k]; if ([t containsString:target] && t.length <= target.length + 3) return k; }
    return NSNotFound;
}

static BOOL WWFireGestures(UIView *v, BOOL broad);
static BOOL WWTrigger(UIView *v) {
    for (UIView *p = v; p; p = p.superview) {
        if ([p isKindOfClass:[UICollectionViewCell class]]) {
            UIView *cv = p.superview; while (cv && ![cv isKindOfClass:[UICollectionView class]]) cv = cv.superview;
            UICollectionView *c = (UICollectionView *)cv; NSIndexPath *ip = [c indexPathForCell:(UICollectionViewCell *)p];
            if (c && ip && [c.delegate respondsToSelector:@selector(collectionView:didSelectItemAtIndexPath:)]) { [c.delegate collectionView:c didSelectItemAtIndexPath:ip]; return YES; }
        }
        if ([p isKindOfClass:[UITableViewCell class]]) {
            UIView *tv = p.superview; while (tv && ![tv isKindOfClass:[UITableView class]]) tv = tv.superview;
            UITableView *t = (UITableView *)tv; NSIndexPath *ip = [t indexPathForCell:(UITableViewCell *)p];
            if (t && ip && [t.delegate respondsToSelector:@selector(tableView:didSelectRowAtIndexPath:)]) { [t.delegate tableView:t didSelectRowAtIndexPath:ip]; return YES; }
        }
        if ([p isKindOfClass:[UIControl class]] && ((UIControl *)p).allTargets.count) {
            UIControl *cc = (UIControl *)p; UIControlEvents ev = cc.allControlEvents, use = 0;
            if (ev & UIControlEventTouchUpInside) use = UIControlEventTouchUpInside;
            else if (ev & UIControlEventPrimaryActionTriggered) use = UIControlEventPrimaryActionTriggered;
            else if (ev & UIControlEventValueChanged) use = UIControlEventValueChanged;
            else if (ev & UIControlEventTouchDown) use = UIControlEventTouchDown;
            else use = ev;
            WWLog(@"ctl %@ ev=%lx", NSStringFromClass([cc class]), (unsigned long)ev);
            [cc sendActionsForControlEvents:use]; return YES;
        }
        if ([p isKindOfClass:[UISegmentedControl class]]) {
            UISegmentedControl *sc = (UISegmentedControl *)p; NSString *t = [v isKindOfClass:[UILabel class]] ? ((UILabel *)v).text : nil;
            for (NSUInteger k = 0; k < sc.numberOfSegments; k++) if ([[sc titleForSegmentAtIndex:k] isEqualToString:t]) { sc.selectedSegmentIndex = k; [sc sendActionsForControlEvents:UIControlEventValueChanged]; return YES; }
        }
        for (UIGestureRecognizer *g in p.gestureRecognizers) {
            if (!g.enabled || ![g isKindOfClass:[UITapGestureRecognizer class]] || [NSStringFromClass([g class]) hasPrefix:@"_"]) continue;
            @try {
                Ivar ti = class_getInstanceVariable([UIGestureRecognizer class], "_targets");
                NSArray *targets = ti ? object_getIvar(g, ti) : nil;
                BOOL fired = NO;
                for (id tg in targets) {
                    Ivar it = class_getInstanceVariable([tg class], "_target"), ia = class_getInstanceVariable([tg class], "_action");
                    if (!it || !ia) continue;
                    id target = object_getIvar(tg, it);
                    SEL action = *(SEL *)((uint8_t *)(__bridge void *)tg + ivar_getOffset(ia));
                    if (target && action) { ((void (*)(id, SEL, id))objc_msgSend)(target, action, g); fired = YES; }
                }
                if (fired) return YES;
            } @catch (NSException *e) {}
        }
    }
    return NO;
}

static NSString *WWAncestry(UIView *v) {
    NSMutableArray *a = [NSMutableArray array];
    for (UIView *p = v; p && a.count < 14; p = p.superview) {
        NSMutableArray *gs = [NSMutableArray array]; for (UIGestureRecognizer *g in p.gestureRecognizers) [gs addObject:NSStringFromClass([g class])];
        [a addObject:[NSString stringWithFormat:@"%@%@%@", NSStringFromClass([p class]), [p isKindOfClass:[UIControl class]] ? [NSString stringWithFormat:@"(t%lu)", (unsigned long)((UIControl *)p).allTargets.count] : @"", gs.count ? [NSString stringWithFormat:@"[%@]", [gs componentsJoinedByString:@","]] : @""]];
    }
    return [a componentsJoinedByString:@" < "];
}
static BOOL WWFireGestures(UIView *v, BOOL broad) {
    for (UIView *p = v; p && ![p isKindOfClass:[UIWindow class]]; p = p.superview) {
        for (UIGestureRecognizer *g in p.gestureRecognizers) {
            NSString *cn = NSStringFromClass([g class]);
            if (!g.enabled || [cn hasPrefix:@"_UI"] || [g isKindOfClass:[UIPanGestureRecognizer class]] || [g isKindOfClass:[UILongPressGestureRecognizer class]] || [g isKindOfClass:[UISwipeGestureRecognizer class]] || [g isKindOfClass:[UIPinchGestureRecognizer class]] || [g isKindOfClass:[UIRotationGestureRecognizer class]]) continue;
            if (!broad && ![g isKindOfClass:[UITapGestureRecognizer class]]) continue;
            @try {
                Ivar ti = class_getInstanceVariable([UIGestureRecognizer class], "_targets");
                NSArray *targets = ti ? object_getIvar(g, ti) : nil;
                BOOL fired = NO;
                for (id tg in targets) {
                    Ivar it = class_getInstanceVariable([tg class], "_target"), ia = class_getInstanceVariable([tg class], "_action");
                    if (!it || !ia) continue;
                    id target = object_getIvar(tg, it);
                    SEL action = *(SEL *)((uint8_t *)(__bridge void *)tg + ivar_getOffset(ia));
                    if (target && action) { WWLog(@"fire %@ %@ -%@", cn, NSStringFromClass([target class]), NSStringFromSelector(action)); ((void (*)(id, SEL, id))objc_msgSend)(target, action, g); fired = YES; }
                }
                if (fired) return YES;
            } @catch (NSException *e) { WWExc(e); }
        }
    }
    return NO;
}
static BOOL WWFakeTouches(UIView *v) {
    IMP base = class_getMethodImplementation([UIView class], @selector(touchesEnded:withEvent:));
    for (UIView *p = v; p && ![p isKindOfClass:[UIWindow class]]; p = p.superview) {
        NSString *cn = NSStringFromClass([p class]);
        if ([cn hasPrefix:@"UI"] || [cn hasPrefix:@"_UI"]) continue;
        IMP m = class_getMethodImplementation([p class], @selector(touchesEnded:withEvent:));
        if (m && m != base) {
            WWLog(@"faketouch %@", cn);
            @try { [p touchesBegan:[NSSet set] withEvent:nil]; [p touchesEnded:[NSSet set] withEvent:nil]; return YES; } @catch (NSException *e) { WWExc(e); }
        }
    }
    return NO;
}
static UIView *WWFindMask(UIView *v, int depth) {
    CGRect sb = [UIScreen mainScreen].bounds;
    CGRect r = [v convertRect:v.bounds toView:nil];
    if (!v.hidden && v.alpha > 0.01 && r.size.width * r.size.height > sb.size.width * sb.size.height * 0.15)
        for (UIGestureRecognizer *g in v.gestureRecognizers) if ([g isKindOfClass:[UITapGestureRecognizer class]] && g.enabled) return v;
    if (depth > 4) return nil;
    for (UIView *s in v.subviews.reverseObjectEnumerator) { UIView *m = WWFindMask(s, depth + 1); if (m) return m; }
    return nil;
}
static void WWDumpF(UIView *v, int d, NSMutableString *out) {
    if (d > 5 || out.length > 3000) return;
    CGRect r = [v convertRect:v.bounds toView:nil];
    NSMutableString *g = [NSMutableString string];
    for (UIGestureRecognizer *x in v.gestureRecognizers) [g appendFormat:@"%@,", NSStringFromClass([x class])];
    if (r.size.width * r.size.height > 20000) [out appendFormat:@"%*s%@ (%.0f,%.0f %.0fx%.0f)%@%@\n", d * 2, "", NSStringFromClass([v class]), r.origin.x, r.origin.y, r.size.width, r.size.height, v.hidden ? @" H" : @"", g.length ? [@" [" stringByAppendingFormat:@"%@]", g] : @""];
    for (UIView *s in v.subviews) WWDumpF(s, d + 1, out);
}
static BOOL WWCloseDrawer(UIViewController *keep) {
    UIWindow *w = gTBC.view.window; if (!w) return NO;
    CGRect sb = [UIScreen mainScreen].bounds;
    NSMutableArray *q = [NSMutableArray arrayWithObject:w]; NSMutableArray *hits = [NSMutableArray array];
    for (NSUInteger i = 0; i < q.count && i < 400; i++) {
        UIView *v = q[i];
        CGRect r = [v convertRect:v.bounds toView:nil];
        BOOL big = r.size.width * r.size.height > sb.size.width * sb.size.height * 0.15;
        if (!v.hidden && v.alpha > 0.001 && big && r.origin.x > 40 && v != w)
            for (UIGestureRecognizer *g in v.gestureRecognizers)
                if ([g isKindOfClass:[UITapGestureRecognizer class]] && g.enabled && ![NSStringFromClass([g class]) hasPrefix:@"_"]) { [hits addObject:v]; break; }
        if ([v isKindOfClass:[UIScrollView class]] && v != w) continue;
        for (UIView *s in v.subviews) [q addObject:s];
    }
    WWLog(@"drawer close cands %lu", (unsigned long)hits.count);
    for (UIView *h in hits.reverseObjectEnumerator) {
        if (keep && [keep.view isDescendantOfView:h] && hits.count > 1) continue;
        WWLog(@"drawer close fire %@", NSStringFromClass([h class]));
        if (WWFireGestures(h, NO)) return YES;
    }
    return NO;
}
static NSArray *WWNormalizePath(NSArray *path) {
    if (!path.count) return path;
    NSMutableArray *p = [path mutableCopy];
    // legacy 收藏 path: 菜单 -> avatar(pt) -> ...  ==> open the profile page directly
    NSUInteger mi = [p indexOfObject:@"text:菜单"];
    if (mi != NSNotFound && mi + 1 < p.count && [p[mi + 1] hasPrefix:@"pt:"] && NSClassFromString(@"WWKMeNewViewController")) {
        NSMutableArray *q = [NSMutableArray arrayWithObject:@"vc:WWKMeNewViewController"];
        for (NSUInteger i = mi + 2; i < p.count; i++) if (![p[i] hasPrefix:@"vc:"]) [q addObject:p[i]];
        return q;
    }
    NSUInteger first = NSNotFound;
    for (NSUInteger i = 0; i < p.count; i++) if ([p[i] hasPrefix:@"vc:"]) { first = i; break; }
    if (first == NSNotFound) return p;
    NSString *cn = [p[first] substringFromIndex:3];
    if (!NSClassFromString(cn) || first == p.count - 1) {   // nothing after it, or class missing: plain replay
        NSMutableArray *q = [NSMutableArray array]; for (NSString *x in p) if (![x hasPrefix:@"vc:"]) [q addObject:x]; return q;
    }
    NSMutableArray *q = [NSMutableArray arrayWithObject:p[first]];
    for (NSUInteger i = first + 1; i < p.count; i++) if (![p[i] hasPrefix:@"vc:"]) [q addObject:p[i]];
    return q;
}
static __weak WWShortcutVC *gPending;
static BOOL gTabSwitched;
static __weak id gLateSV; static CFAbsoluteTime gLateUntil;
static CFAbsoluteTime gLaunch;
static UICollectionView *WWFirstCV(UIView *v) {
    if ([v isKindOfClass:[UICollectionView class]]) return (UICollectionView *)v;
    for (UIView *s in v.subviews) { UICollectionView *c = WWFirstCV(s); if (c) return c; }
    return nil;
}
// scroll through every item until a cell with the target text shows up
static UIView *WWScan(UIView *root, NSString *target) {
    UICollectionView *cv = WWFirstCV(root);
    if (!cv) return nil;
    CGPoint saved = cv.contentOffset;
    NSInteger ns = [cv numberOfSections];
    for (NSInteger sec = 0; sec < ns; sec++) {
        NSInteger ni = [cv numberOfItemsInSection:sec];
        for (NSInteger it = 0; it < ni; it++) {
            NSIndexPath *ip = [NSIndexPath indexPathForItem:it inSection:sec];
            @try { [cv scrollToItemAtIndexPath:ip atScrollPosition:UICollectionViewScrollPositionCenteredVertically animated:NO]; } @catch (NSException *e) { continue; }
            [cv layoutIfNeeded];
            UICollectionViewCell *c = [cv cellForItemAtIndexPath:ip];
            if (!c) continue;
            if ([cv.delegate respondsToSelector:@selector(collectionView:willDisplayCell:forItemAtIndexPath:)]) @try { [cv.delegate collectionView:cv willDisplayCell:c forItemAtIndexPath:ip]; } @catch (NSException *e) {}
            NSMutableArray *ls = [NSMutableArray array], *ts = [NSMutableArray array];
            WWCollectD(c, ls, ts, 0);
            NSUInteger i = WWFind(ts, target);
            if (i != NSNotFound) return ls[i];
        }
    }
    cv.contentOffset = saved;
    return nil;
}
static NSString *WWTabBarState(void) {
    UITabBar *b = gTBC.tabBar;
    CGRect r = [b convertRect:b.bounds toView:nil];
    NSMutableString *o = [NSMutableString stringWithFormat:@"tbc=%@ bar=%@ hid=%d a=%.2f win=%d rect=(%.0f,%.0f %.0fx%.0f) tf=%d sup=%@ supHid=%d tbcHidAPI=%d",
        NSStringFromClass([gTBC class]), NSStringFromClass([b class]), b.hidden, b.alpha, b.window != nil, r.origin.x, r.origin.y, r.size.width, r.size.height,
        !CGAffineTransformIsIdentity(b.transform), NSStringFromClass([b.superview class]), b.superview.hidden,
        [gTBC respondsToSelector:@selector(isTabBarHidden)] ? (int)((BOOL (*)(id, SEL))objc_msgSend)(gTBC, @selector(isTabBarHidden)) : -1];
    NSMutableArray *q = [NSMutableArray arrayWithObject:gTBC.view.window ?: (UIView *)gTBC.view];
    for (NSUInteger i = 0; i < q.count && i < 600; i++) {
        UIView *v = q[i];
        NSString *cn = NSStringFromClass([v class]);
        if ([cn rangeOfString:@"TabBar"].location != NSNotFound && [cn rangeOfString:@"Button"].location == NSNotFound && v != b) {
            CGRect vr = [v convertRect:v.bounds toView:nil];
            [o appendFormat:@"\n %@ hid=%d a=%.2f (%.0f,%.0f %.0fx%.0f)", cn, v.hidden, v.alpha, vr.origin.x, vr.origin.y, vr.size.width, vr.size.height];
        }
        for (UIView *sv in v.subviews) [q addObject:sv];
    }
    return o;
}
static void WWForceTabBar(void) {
    UITabBar *b = gTBC.tabBar; if (!b) return;
    if ([gTBC respondsToSelector:@selector(setTabBarHidden:animated:)]) ((void (*)(id, SEL, BOOL, BOOL))objc_msgSend)(gTBC, @selector(setTabBarHidden:animated:), NO, NO);
    if (b.hidden) b.hidden = NO;
    if (b.alpha < 0.99) b.alpha = 1;
    if (!CGAffineTransformIsIdentity(b.transform)) b.transform = CGAffineTransformIdentity;
    for (UIView *p = b.superview; p && p != gTBC.view.superview; p = p.superview) { if (p.hidden) p.hidden = NO; if (p.alpha < 0.99) p.alpha = 1; }
    CGRect sb = gTBC.view.bounds, f = b.frame;
    if (b.superview == gTBC.view && (f.origin.y > sb.size.height - f.size.height + 1)) { f.origin.y = sb.size.height - f.size.height; b.frame = f; }
    [b.superview bringSubviewToFront:b];
}
static UIImageView *WWFirstImageView(UIView *v) {
    for (UIView *s in v.subviews) { if ([s isKindOfClass:[UIImageView class]]) return (UIImageView *)s; }
    for (UIView *s in v.subviews) { UIImageView *r = WWFirstImageView(s); if (r) return r; }
    return nil;
}
static UIView *WWTabButtonFor(UIViewController *n) {
    UITabBarController *t = gTBC; if (!t || !n) return nil;
    NSUInteger idx = [t.viewControllers indexOfObject:n]; if (idx == NSNotFound) return nil;
    NSMutableArray *bs = [NSMutableArray array];
    CGFloat bw = t.tabBar.bounds.size.width;
    for (UIView *v in t.tabBar.subviews) if (!v.hidden && v.alpha > 0.01 && v.bounds.size.width > 20 && v.bounds.size.width < bw * 0.6 && WWFirstImageView(v)) [bs addObject:v];   // 0.1.119: WeCom's tab items aren't UITabBarButton
    [bs sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) { return a.frame.origin.x < b.frame.origin.x ? NSOrderedAscending : (a.frame.origin.x > b.frame.origin.x ? NSOrderedDescending : NSOrderedSame); }];
    return idx < bs.count ? bs[idx] : nil;
}
static void WWTabPulse(UIViewController *n, BOOL on) {
    // the tab's icon breathes while its page is still loading (UI only, touches nothing else)
    @try {
        UIView *b = WWTabButtonFor(n); if (!b) return;
        UIView *iv = WWFirstImageView(b) ?: b;
        if (!on) { for (UIView *x in @[b, iv]) [x.layer removeAnimationForKey:@"wwtbLoad"]; return; }
        if ([iv.layer animationForKey:@"wwtbLoad"]) return;
        CABasicAnimation *sc = [CABasicAnimation animationWithKeyPath:@"transform.scale"]; sc.fromValue = @1.0; sc.toValue = @0.8;
        CABasicAnimation *op = [CABasicAnimation animationWithKeyPath:@"opacity"]; op.fromValue = @1.0; op.toValue = @0.4;
        CAAnimationGroup *g = [CAAnimationGroup animation]; g.animations = @[sc, op]; g.duration = 0.55; g.autoreverses = YES; g.repeatCount = HUGE_VALF;
        g.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]; g.removedOnCompletion = NO;
        [iv.layer addAnimation:g forKey:@"wwtbLoad"];
    } @catch (NSException *e) { WWExc(e); }
}
static void WWHideWABackIn(UIView *root, UIView *v, int depth, NSMutableString *seen) {
    if (depth > 18) return;
    for (UIView *c in v.subviews) {
        if (c.hidden || c.alpha < 0.01) continue;
        CGRect f = [c convertRect:c.bounds toView:root];   // 0.1.119: measured inside 审批's own view, not the window (in the background preload the window position is off)
        if (f.origin.x < 60 && CGRectGetMidY(f) < 150 && f.size.width > 4 && f.size.width <= 80 && f.size.height <= 64) {
            NSString *cn = NSStringFromClass([c class]);
            if (seen.length < 600) [seen appendFormat:@"%@(%.0f,%.0f,%.0f,%.0f) ", cn, f.origin.x, f.origin.y, f.size.width, f.size.height];
            if ([c isKindOfClass:[UIControl class]] || [c isKindOfClass:[UIImageView class]] || [cn rangeOfString:@"Back"].location != NSNotFound || [cn rangeOfString:@"Button"].location != NSNotFound) {
                c.hidden = YES; c.userInteractionEnabled = NO; WWLog(@"WA back hidden %@", cn); continue;
            }
        }
        WWHideWABackIn(root, c, depth + 1, seen);
    }
}
static void WWHideWABack(UIViewController *e) {
    // 审批 (mini-program) shows its own "‹" on its first page; in a tab it has nowhere to go back to, so hide it. Pages opened inside it keep theirs.
    @try {
        if (![NSStringFromClass([e class]) hasPrefix:@"WA"] || !e.view.window) return;
        if ([e isKindOfClass:[UINavigationController class]] && ((UINavigationController *)e).viewControllers.count > 1) return;
        UIViewController *top0 = [e isKindOfClass:[UINavigationController class]] ? ((UINavigationController *)e).topViewController : e;
        if (top0 && (top0.navigationItem.leftBarButtonItems.count || !top0.navigationItem.hidesBackButton)) {
            top0.navigationItem.hidesBackButton = YES; top0.navigationItem.leftBarButtonItems = nil; top0.navigationItem.leftBarButtonItem = nil;
        }
        NSMutableString *seen = [NSMutableString string];
        WWHideWABackIn(e.view, e.view, 0, seen);
        static int dumped = 0;
        if (dumped < 3 && seen.length) { dumped++; WWLog(@"WA top-left views: %@", seen); }
    } @catch (NSException *x) { WWExc(x); }
}
static void WWHideWABackWeb(UIViewController *e) {
    // only called once the page has text (never while it is still loading)
    if (![NSStringFromClass([e class]) hasPrefix:@"WA"]) return;
    if ([e isKindOfClass:[UINavigationController class]] && ((UINavigationController *)e).viewControllers.count > 1) return;
        // 0.1.119: 0.1.118 found nothing native at the top-left, so the "‹" is drawn by the page itself (custom nav bar in the web view): hide that element by its position
    @try {
        WKWebView *w = WWFindWeb(e.view);
        if (w) [w evaluateJavaScript:@"(function(){var bars=document.querySelectorAll('[class*=navigationbar]');if(!bars.length)return 'none; no navigationbar';var out='',dump='';for(var i=0;i<bars.length;i++){var all=bars[i].querySelectorAll('*');for(var j=0;j<all.length;j++){var e=all[j];var r=e.getBoundingClientRect();if(r.width<1||r.height<1)continue;if(r.left<44&&r.width<64&&r.height<64&&r.top>20&&r.top<100){if(e.style.visibility!=='hidden'){e.style.visibility='hidden';e.style.pointerEvents='none';out+=e.tagName+'.'+String(e.className).slice(0,40)+'['+Math.round(r.left)+','+Math.round(r.top)+','+Math.round(r.width)+'] ';}}else if(dump.length<300&&r.left<44&&r.top<100){dump+=e.tagName+'.'+String(e.className).slice(0,40)+'['+Math.round(r.left)+','+Math.round(r.top)+','+Math.round(r.width)+','+Math.round(r.height)+'] ';}}}return out?('hid '+out):('none; left side: '+dump);})()" completionHandler:^(id r, NSError *err) {
            if ([r isKindOfClass:[NSString class]]) { static int wn = 0; if ([(NSString *)r hasPrefix:@"hid"] || wn++ < 2) WWLog(@"WA web back: %@", r); }
            else if (err) WWLog(@"WA web back err %@", err.localizedDescription);
        }];
    } @catch (NSException *x) { WWExc(x); }
}
static BOOL WWCanHost(UIViewController *vc) {
    if ([NSStringFromClass([vc class]) rangeOfString:@"Flutter"].location != NSNotFound) return ![[NSUserDefaults standardUserDefaults] boolForKey:@"WWTB_hostFlutter_bad"];
    return YES;
}
static BOOL WWIsFlutterVC(UIViewController *vc) { return [NSStringFromClass([vc class]) rangeOfString:@"Flutter"].location != NSNotFound; }
@implementation WWShortcutVC
- (BOOL)hidesBottomBarWhenPushed { return NO; }
static UIControl *WWFindControl(UIView *v) {
    if ([v isKindOfClass:[UIControl class]] && ((UIControl *)v).allTargets.count) return (UIControl *)v;
    for (UIView *s in v.subviews) { UIControl *c = WWFindControl(s); if (c) return c; }
    return nil;
}
static void WWLayoutNav(UINavigationController *n) {
    if (!n) return;
    if (!n.view.window) n.view.frame = [UIScreen mainScreen].bounds;
    [n.view setNeedsLayout]; [n.view layoutIfNeeded];
    [n.topViewController.view layoutIfNeeded];
}
- (void)attemptAvatar {
    WWLog(@"avatar start");
    UINavigationController *tabNav = nil;
    for (UIViewController *vc in gOrig) if ([WWTitle(vc) isEqualToString:@"消息"] && [vc isKindOfClass:[UINavigationController class]]) tabNav = (UINavigationController *)vc;
    UIViewController *root = tabNav.viewControllers.firstObject;
    if (!root) { [self fail:@"没找到消息页"]; return; }
    if (tabNav.viewControllers.count > 1) [tabNav popToRootViewControllerAnimated:NO];
    WWLayoutNav(tabNav);
    UIView *av = nil; UIBarButtonItem *bi = nil;
    for (UIBarButtonItem *b in root.navigationItem.leftBarButtonItems ?: @[]) { if (b.customView) { av = b.customView; break; } if (b.target && b.action) { bi = b; break; } }
    WWLog(@"avatar av=%@ bi=%@", av ? NSStringFromClass([av class]) : @"-", bi);
    self.capRoot = root; self.capTabNav = tabNav; self.captured = NO; self.nextTarget = @"收藏";
    gPending = self;
    BOOL ok = NO;
    if (bi) { ((void (*)(id, SEL, id))objc_msgSend)(bi.target, bi.action, bi); ok = YES; }
    else if (av) {
        UIControl *ctl = WWFindControl(av);
        WWLog(@"avatar ctl=%@", ctl ? NSStringFromClass([ctl class]) : @"-");
        if (ctl) { [ctl sendActionsForControlEvents:UIControlEventTouchUpInside]; ok = YES; }
        else ok = WWTrigger(av);
    }
    WWLog(@"avatar tap ok=%d", ok);
    // the menu is a side drawer in the main window: look for 收藏 anywhere on screen
    __block int wt = 0;
    __block void (^look)(void);
    __weak WWShortcutVC *ws = self;
    __block __weak void (^weakLook)(void);
    look = ^{
        WWShortcutVC *me = ws; if (!me || me.captured || me.opened) return;
        UIWindow *win = gTBC.view.window;
        NSMutableArray *ls = [NSMutableArray array], *ts = [NSMutableArray array];
        WWCollectD(win, ls, ts, 0);
        NSUInteger i = NSNotFound;
        for (NSUInteger k = 0; k < ts.count; k++) if ([ts[k] isEqualToString:@"收藏"] && ls[k] != me.status) { i = k; break; }
        if (i != NSNotFound) {
            WWLog(@"drawer found 收藏 %@", NSStringFromClass([ls[i] class]));
            me.nextTarget = nil; me.capRoot = nil;
            gPending = me;
            BOOL ok2 = WWTrigger(ls[i]);
            WWLog(@"drawer trigger ok=%d", ok2);
            if (!ok2) WWLog(@"anc %@", WWAncestry(ls[i]));
            return;
        }
        void (^again)(void) = weakLook;
        if (++wt < 6 && again) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), again);
    };
    weakLook = look;
    static NSMutableArray *keep; if (!keep) keep = [NSMutableArray array]; [keep addObject:[look copy]]; if (keep.count > 4) [keep removeObjectAtIndex:0];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), look);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.captured || self.opened) return;
        gPending = nil;
        [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WWTabBar 0.1.129\n%@", [gCrumbs componentsJoinedByString:@"\n"]]; [self fail:@"没点开收藏。诊断已复制，发给我就行。"];
    });
}
- (void)reopen {
    if (gPending || self.replaying || self.embedded || self.presentedViewController) return;
    self.opened = NO; self.tries = 0; self.steps = nil; self.presentRetries = 0;
    @try { [self attempt]; } @catch (NSException *e) { WWExc(e); }
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.status = [UILabel new];
    self.status.textAlignment = NSTextAlignmentCenter; self.status.numberOfLines = 0;
    self.status.textColor = [UIColor secondaryLabelColor];
    self.status.frame = CGRectInset(self.view.bounds, 24, 0);
    self.status.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.status.text = [self.target isEqualToString:@"收藏"] ? @"" : [NSString stringWithFormat:@"正在打开%@…", self.target];
    [self.view addSubview:self.status];
}
- (void)viewDidAppear:(BOOL)a {
    [super viewDidAppear:a];
    if (self.deferredPage) {
        UIViewController *p = self.deferredPage; self.deferredPage = nil;
        WWLog(@"finish deferred %@", NSStringFromClass([p class]));
        if (WWCanHost(p)) [self hostPage:p];
        else { UINavigationController *nav = self.navigationController; NSMutableArray *st = [nav.viewControllers mutableCopy]; [st addObject:p]; @try { [nav setViewControllers:st animated:NO]; } @catch (NSException *e) { WWExc(e); } }
        if ([self.target isEqualToString:@"审批"] && !self.subDone) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ UIViewController *t = self.embedded; if ([t isKindOfClass:[UINavigationController class]]) t = ((UINavigationController *)t).topViewController; if (t) [self selectSub:@"已提交" in:t tries:0]; });
    }
    if ([self.target isEqualToString:@"审批"]) {
        BOOL ghost = [objc_getAssociatedObject(self.navigationController, "wwtbGhost") boolValue];
        if (!ghost) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [WWDefs() setBool:NO forKey:@"WWTB_preload_trying"]; });
        WWLog(@"审批 shown embedded=%d ghost=%d", self.embedded != nil, ghost);
        if (self.checkWaiting && [self.embedded isKindOfClass:[UINavigationController class]]) { self.checkWaiting = NO; self.fastCheck = YES; [self checkHosted:(UINavigationController *)self.embedded tries:1]; }   // tab just shown: look now, and a page that loaded blank in the background is reopened right away
    }
    if ([self.target isEqualToString:@"审批"] && !self.subDone && (self.embedded || self.presentedViewController)) {
        UIViewController *t = self.embedded ?: self.presentedViewController;
        if ([t isKindOfClass:[UINavigationController class]]) t = ((UINavigationController *)t).topViewController;
        [self selectSub:@"已提交" in:t tries:0];
    }
    if (self.embedded && [NSStringFromClass([self.embedded class]) hasPrefix:@"WA"] && !self.checkWaiting && ![objc_getAssociatedObject(self.navigationController, "wwtbGhost") boolValue]) { UIViewController *e2 = self.embedded; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WWHideWABackWeb(e2); }); }
    if (self.embedded && [NSStringFromClass([self.embedded class]) hasPrefix:@"WA"]) { UIViewController *e = self.embedded; WWHideWABack(e); dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WWHideWABack(e); }); }
    if (self.embedded && WWIsFlutterVC(self.embedded)) { [self hideOuterBarFor:self.embedded]; UIViewController *e = self.embedded; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self coverBackFor:e]; }); }
    if ((self.embedded && self.embedded.parentViewController == self) || self.presentedViewController) { gTabSwitched = NO; [self fitPresented]; if (self.embedded) { WWForceTabBar(); dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WWForceTabBar(); }); } return; }
    if (self.replaying || gPending == self) { gTabSwitched = NO; return; }   // already opening (e.g. background preload): don't start a second copy
    if (CFAbsoluteTimeGetCurrent() - gLaunch < 3 && !gTabSwitched) { self.status.text = [NSString stringWithFormat:@"点底栏「%@」打开", self.target]; return; }
    if (self.opened && !gTabSwitched) return;
    gTabSwitched = NO;
    if (self.presentedViewController || gTBC.presentedViewController) return;
    if (self.opened && self.navigationController.viewControllers.count > 1) return;
    self.opened = NO;
    self.tries = 0; self.steps = nil; self.replaying = NO; self.presentRetries = 0;
    self.autoRetry = 0;
    @try { [self attempt]; } @catch (NSException *e) { WWExc(e); [self fail:[NSString stringWithFormat:@"出错：%@", e.reason]]; }
    [self watchOpen];
}
- (void)watchOpen {
    // if the page didn't end up in the tab, open it again by itself instead of asking for another tap
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(7.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if ([self.target isEqualToString:@"审批"]) return;   // slow page: late arrival is caught by the push/present safety net instead
        if (self.embedded || self.presentedViewController || gPending || self.replaying) return;
        if (self.navigationController.viewControllers.count > 1) return;
        if (gTBC.selectedViewController != self.navigationController) return;
        if (self.autoRetry >= 2) { WWLog(@"autoretry exhausted"); [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WWTabBar 0.1.129 %@ 两次自动重开都没成功\n%@", self.target, [gCrumbs componentsJoinedByString:@"\n"]]; return; }
        self.autoRetry++;
        WWLog(@"autoretry %@ %d", self.target, self.autoRetry);
        self.opened = NO; self.tries = 0; self.steps = nil; self.replaying = NO; self.presentRetries = 0; self.captured = NO; self.hostTried = NO;
        self.status.text = [self.target isEqualToString:@"收藏"] ? @"" : [NSString stringWithFormat:@"正在打开%@…", self.target];
        @try { [self attempt]; } @catch (NSException *e) { WWExc(e); }
        [self watchOpen];
    });
}
- (void)startLoadPulse {
    if (objc_getAssociatedObject(self, "wwtbPulseTimer")) return;
    if (!self.navigationController) return;
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    __weak WWShortcutVC *ws = self;
    WWTabPulse(self.navigationController, YES); WWLog(@"tab pulse on");
    NSTimer *tm = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
        WWShortcutVC *me = ws;
        if (!me) { [t invalidate]; return; }
        if (CFAbsoluteTimeGetCurrent() - t0 > 30) { [me stopLoadPulse]; return; }
        WWTabPulse(me.navigationController, YES);   // re-add if switching tabs redrew the icon; nothing here reads the page
    }];
    objc_setAssociatedObject(self, "wwtbPulseTimer", tm, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (void)stopLoadPulse {
    NSTimer *tm = objc_getAssociatedObject(self, "wwtbPulseTimer"); if (!tm) return;
    [tm invalidate]; objc_setAssociatedObject(self, "wwtbPulseTimer", nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    WWTabPulse(self.navigationController, NO); WWLog(@"tab pulse off");
}
- (void)attempt {
    if ([self.target isEqualToString:@"审批"]) [self startLoadPulse];
    NSString *dest = [WWDefs() stringForKey:[@"WWTB_dest_" stringByAppendingString:self.target]];
    if ([self.target isEqualToString:@"收藏"] && NSClassFromString(@"WWFavoritesListController")) {
        dest = @"WWFavoritesListController";
        if (![WWDefs() boolForKey:@"WWTB_favtried"]) { [WWDefs() setBool:YES forKey:@"WWTB_favtried"]; [WWDefs() removeObjectForKey:@"WWTB_destbad_收藏"]; }
    }
    if (dest.length && ![dest hasPrefix:@"P:"] && ![dest hasPrefix:@"WA"] && self.tries == 0 && ![WWDefs() boolForKey:[@"WWTB_destbad_" stringByAppendingString:self.target]]) {
        Class dc = NSClassFromString(dest);
        UIViewController *dv = nil;
        [WWDefs() setBool:YES forKey:[@"WWTB_destbad_" stringByAppendingString:self.target]]; [WWDefs() synchronize];   // if this crashes, never try again
        @try { dv = [[dc alloc] init]; } @catch (NSException *e) { WWExc(e); dv = nil; }
        if (dv) {
            WWLog(@"direct %@", dest);
            UINavigationController *nav = self.navigationController;
            dv.hidesBottomBarWhenPushed = NO;
            @try {
                // host the page inside the tab itself (no push), so the tab bar never hides and nothing needs "back"
                if (nav.viewControllers.count > 1) [nav setViewControllers:@[self] animated:NO];
                [self closeEmbedded];
                [self addChildViewController:dv];
                dv.view.frame = self.view.bounds;
                dv.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [self.view addSubview:dv.view];
                [dv didMoveToParentViewController:self];
                self.embedded = dv;
                self.navigationItem.title = dv.navigationItem.title ?: dv.title ?: self.target;
                if (dv.navigationItem.titleView) self.navigationItem.titleView = dv.navigationItem.titleView;
                self.navigationItem.rightBarButtonItems = dv.navigationItem.rightBarButtonItems;
                self.opened = YES;
                for (double t = 0.05; t < 1.6; t += 0.3) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (self.embedded == dv) WWForceTabBar(); });
            } @catch (NSException *e) { WWExc(e); dv = nil; }
            if (dv) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    NSMutableArray *ls = [NSMutableArray array], *ts = [NSMutableArray array];
                    WWCollect(dv.view, ls, ts);
                    WWLog(@"direct check %lu texts: %@", (unsigned long)ts.count, [[ts subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)8, ts.count))] componentsJoinedByString:@"|"]);
                    if (ts.count < 2) {   // looks empty: fall back to tapping through, and stop using direct mode
                        WWLog(@"direct empty, fallback");
                        [self closeEmbedded]; [nav setViewControllers:@[self] animated:NO];
                        self.opened = NO; self.tries = 0;
                        NSArray *path = WWNormalizePath([WWDefs() arrayForKey:[@"WWTB_path_" stringByAppendingString:self.target]]);
                        if (path.count) { self.captured = YES; self.steps = path; self.replaying = YES; [self runStep:0]; }
                        return;
                    }
                    [WWDefs() setBool:NO forKey:[@"WWTB_destbad_" stringByAppendingString:self.target]]; WWDone();
                });
                return;
            }
        }
    }
    // 审批 is a WeCom mini-program: open it directly by its id (no 工作台 tap), fall back to the tap path if that doesn't work
    Class wu = NSClassFromString(@"WWKWeAppUtil");
    SEL wsel = NSSelectorFromString(@"openWeAppWithAppId:orUserName:naviCtrlr:enterPath:scene:");
    if ([self.target isEqualToString:@"审批"] && !self.skipDirect && self.tries == 0 && wu && [wu respondsToSelector:wsel] && ![WWDefs() boolForKey:@"WWTB_direct_bad"] && self.navigationController) {
        self.hostTried = NO; self.captured = NO; self.replaying = NO; self.steps = nil;
        gPending = self; gLateSV = self; gLateUntil = CFAbsoluteTimeGetCurrent() + 25;
        [WWDefs() setBool:YES forKey:@"WWTB_direct_trying"]; [WWDefs() synchronize];
        WWLog(@"direct open 审批");
        BOOL ok = YES;
        NSString *ep = [WWDefs() stringForKey:@"WWTB_waSubPath"];   // open straight onto 已提交 (path read from the mini-program's own tab list)
        if (ep.length && ![ep hasSuffix:@".html"]) ep = [ep stringByAppendingString:@".html"];
        self.usedPath = ep.length > 0; self.infoDone = NO;
        WWLog(@"enterPath %@", ep ?: @"-");
        // 0.1.119: open it from another tab's navigation (as WeCom's own 工作台 does), not from ours: when 审批 is presented from our own tab it comes up blank (logs: "own present" → text=0 forever)
        UINavigationController *via = nil;
        for (UIViewController *vc in gTBC.viewControllers) if ([vc isKindOfClass:[UINavigationController class]] && vc != self.navigationController && vc != gTBC.selectedViewController && ![gSCNavs.allValues containsObject:vc]) { via = (UINavigationController *)vc; break; }   // 0.1.121: not the tab on screen (opening from 消息 while it was showing made the tab bar vanish for a moment)
        if (!via) for (UIViewController *vc in gTBC.viewControllers) if ([vc isKindOfClass:[UINavigationController class]] && vc != self.navigationController && ![gSCNavs.allValues containsObject:vc]) { via = (UINavigationController *)vc; break; }
        for (double t = 0.02; t < 1.5; t += 0.12) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WWForceTabBar(); });
        WWLog(@"direct via %@", via ? @"other tab" : @"own tab");
        @try { ((void (*)(id, SEL, id, id, id, id, unsigned long))objc_msgSend)(wu, wsel, @"wx403094a4d093a136", @"gh_1ceda0fbcd42@app", via ?: self.navigationController, ep.length ? ep : nil, 1119); } @catch (NSException *e) { WWExc(e); ok = NO; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [WWDefs() setBool:NO forKey:@"WWTB_direct_trying"]; [WWDefs() synchronize]; });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((ok ? 5.0 : 0.1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (self.captured || self.embedded || self.presentedViewController) { WWLog(@"direct ok"); return; }
            WWLog(@"direct no page, use tap path");
            NSInteger fails = [WWDefs() integerForKey:@"WWTB_direct_fails"] + 1; [WWDefs() setInteger:fails forKey:@"WWTB_direct_fails"];
            if (fails >= 3) [WWDefs() setBool:YES forKey:@"WWTB_direct_bad"];
            if (gPending == self) gPending = nil;
            self.skipDirect = YES; self.tries = 0;
            @try { [self attempt]; } @catch (NSException *e) { WWExc(e); }
            self.skipDirect = NO;
        });
        return;
    }
    NSArray *path = [WWDefs() arrayForKey:[@"WWTB_path_" stringByAppendingString:self.target]];
    if (!path.count && [self.target isEqualToString:@"收藏"] && NSClassFromString(@"WWKMeNewViewController")) path = @[@"vc:WWKMeNewViewController", @"text:收藏"];
    if (!path.count && ([self.target isEqualToString:@"审批"] || [self.target isEqualToString:@"微盘"])) path = @[@"tab:工作台", [@"text:" stringByAppendingString:self.target]];   // built-in: no recording needed
    NSArray *norm = WWNormalizePath(path);
    if (norm.count && ![norm isEqualToArray:path]) [WWDefs() setObject:norm forKey:[@"WWTB_path_" stringByAppendingString:self.target]];
    path = norm;
    if (path.count && self.tries == 0) {
        self.preViews = [NSHashTable weakObjectsHashTable]; self.ptRetry = 0; self.curStep = -1; self.waitLast = 0;
        for (UIView *v in gTBC.view.window.subviews) [self.preViews addObject:v];
        for (UIView *v in gTBC.view.window.rootViewController.view.subviews) [self.preViews addObject:v];
        if ([self.target isEqualToString:@"审批"]) { gLateSV = self; gLateUntil = CFAbsoluteTimeGetCurrent() + 25; }
        self.captured = YES; WWLog(@"replay %@ %@", self.target, [path componentsJoinedByString:@">"]); self.steps = path; self.replaying = YES; [self runStep:0]; return; }
    WWLog(@"attempt %@ try=%d", self.target, self.tries);
    if ([self.target isEqualToString:@"收藏"]) { [self attemptAvatar]; return; }
    NSMutableArray *diag = [NSMutableArray array];
    for (UIViewController *vc in gOrig) {
        if (![vc isKindOfClass:[UINavigationController class]]) continue;
        UINavigationController *tabNav = (UINavigationController *)vc;
        NSString *tt = WWTitle(tabNav);
        if (![tt isEqualToString:@"工作台"] && ![tt isEqualToString:@"文档"]) continue;
        if (tabNav.viewControllers.count > 1) [tabNav popToRootViewControllerAnimated:NO];
        UIViewController *root = tabNav.viewControllers.firstObject;
        if (!root) continue;
        WWLayoutNav(tabNav);   // lay it out where it lives; never move it
        NSMutableArray *ls = [NSMutableArray array], *ts = [NSMutableArray array];
        WWCollect(root.view, ls, ts);
        NSUInteger i = WWFind(ts, self.target);
        if (i == NSNotFound && self.tries >= 2) { UIView *hit = WWScan(root.view, self.target); if (hit) { [self triggerView:hit root:root tabNav:tabNav]; return; } }
        if (i != NSNotFound) { [self triggerView:ls[i] root:root tabNav:tabNav]; return; }
        NSUInteger m = [ts indexOfObject:@"更多"];
        BOOL known = [[WWDefs() stringForKey:[@"WWTB_via_" stringByAppendingString:self.target]] isEqualToString:@"更多"];
        if (m != NSNotFound && (self.tries >= 3 || known) && [tt isEqualToString:@"工作台"]) { self.nextTarget = self.target; self.viaMore = @"更多"; [self triggerView:ls[m] root:root tabNav:tabNav]; return; }
        [diag addObject:[NSString stringWithFormat:@"[%@ %@] %@", tt, NSStringFromClass([root class]), [ts componentsJoinedByString:@"|"]]];
    }
    if (++self.tries < 10) { [self performSelector:@selector(attempt) withObject:nil afterDelay:0.5]; return; }
    [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WWTabBar 0.1.129 target=%@\n%@", self.target, [diag componentsJoinedByString:@"\n"]];
    [self fail:[NSString stringWithFormat:@"没找到「%@」入口。诊断已复制，发给我就行。", self.target]];
}
- (void)runStep:(NSUInteger)i {
    if (i >= self.steps.count) { [self finishReplay]; return; }
    NSString *st = self.steps[i];
    if ([st hasPrefix:@"tab:"]) {
        NSString *t = [st substringFromIndex:4];
        UINavigationController *n = nil;
        for (UIViewController *vc in gOrig) if ([WWTitle(vc) isEqualToString:t] && [vc isKindOfClass:[UINavigationController class]]) n = (UINavigationController *)vc;
        if (n) { if (n.viewControllers.count > 1) [n popToRootViewControllerAnimated:NO]; WWLayoutNav(n); self.ctxNav = n; self.capTabNav = n; }
        [self runStep:i + 1];
        return;
    }
    if (i == 0 && gOrig.count) { UINavigationController *n = (UINavigationController *)gOrig.firstObject; if ([n isKindOfClass:[UINavigationController class]]) { WWLayoutNav(n); self.ctxNav = n; self.capTabNav = n; } }
    if ([st hasPrefix:@"pt:"]) { [self pointStep:i n:0]; return; }
    if ([st hasPrefix:@"vc:"]) {
        NSString *cn = [st substringFromIndex:3];
        UIViewController *v = nil;
        @try { v = [[NSClassFromString(cn) alloc] init]; } @catch (NSException *e) { WWExc(e); }
        WWLog(@"vc step %@ %d", cn, v != nil);
        if (v && i + 1 < self.steps.count) {
            // build the intermediate page off-screen; only the final page is shown in the tab
            UINavigationController *tn = [[UINavigationController alloc] initWithRootViewController:v];
            [self dropTemp];
            self.tempNav = tn;
            [self addChildViewController:tn];
            tn.view.frame = self.view.bounds;
            tn.view.alpha = 0.011;          // in the window so it really loads, but invisible
            tn.view.userInteractionEnabled = NO;
            [self.view insertSubview:tn.view atIndex:0];
            [tn didMoveToParentViewController:self];
            [tn.view layoutIfNeeded];
            self.ctxNav = tn; self.capTabNav = tn;
        } else if (v) {
            UINavigationController *nav = self.navigationController;
            @try { [nav setViewControllers:@[self, v] animated:NO]; v.navigationItem.hidesBackButton = YES; } @catch (NSException *e) { WWExc(e); }
            self.ctxNav = nil; self.capTabNav = nil;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self runStep:i + 1]; });
        return;
    }
    [self pollStep:i n:0];
}
static void WWFindClass(UIView *v, Class c, NSMutableArray *out) {
    if (v.hidden || v.alpha < 0.01) return;
    if ([v isMemberOfClass:c]) [out addObject:v];
    for (UIView *s in v.subviews) WWFindClass(s, c, out);
}
- (void)pointStep:(NSUInteger)i n:(int)n {
    if (!self.replaying) return;
    NSString *st = [self.steps[i] substringFromIndex:3];
    NSRange at = [st rangeOfString:@"@" options:NSBackwardsSearch];
    NSString *cn = [st substringToIndex:at.location];
    NSArray *xy = [[st substringFromIndex:at.location + 1] componentsSeparatedByString:@","];
    CGPoint pt = CGPointMake([xy[0] doubleValue], [xy[1] doubleValue]);
    Class c = NSClassFromString(cn);
    NSMutableArray *cands = [NSMutableArray array];
    UIWindow *win = gTBC.view.window;
    if (c) WWFindClass(win, c, cands);
    if (self.ctxNav && c) WWFindClass(self.ctxNav.view, c, cands);
    UIView *hit = nil; CGFloat bd = CGFLOAT_MAX; BOOL exact = NO;
    for (int pass = 0; pass < 2 && !hit; pass++) {
        for (UIView *v in cands) {
            BOOL act = ([v isKindOfClass:[UIControl class]] && ((UIControl *)v).allTargets.count) || v.gestureRecognizers.count;
            if (pass == 0 && !act) continue;
            CGRect r = [v convertRect:v.bounds toView:nil];
            if (CGRectContainsPoint(r, pt)) { hit = v; exact = YES; break; }
        }
    }
    if (!hit) for (UIView *v in cands) {
        CGRect r = [v convertRect:v.bounds toView:nil];
        CGFloat d = hypot(CGRectGetMidX(r) - pt.x, CGRectGetMidY(r) - pt.y);
        if (d < bd) { bd = d; hit = v; }
    }
    if (!hit || (!exact && n < 40)) {
        if (n < 60) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self pointStep:i n:n + 1]; }); return; }
        self.replaying = NO; gPending = nil;
        [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WWTabBar 0.1.129 pt step %lu %@ not found (%lu cands)\n%@", (unsigned long)i, st, (unsigned long)cands.count, [self.steps componentsJoinedByString:@">"]];
        [self fail:@"按录制路径有一步没找到，诊断已复制。"];
        return;
    }
    self.capRoot = self.ctxNav.topViewController; self.captured = NO; gPending = self; self.curStep = i;
    BOOL ok = WWTrigger(hit);
    if (!ok) { UIControl *cc = WWFindControl(hit); if (cc) { [cc sendActionsForControlEvents:UIControlEventTouchUpInside]; ok = YES; } }
    if (!ok) ok = WWFireGestures(hit, YES);
    if (!ok) ok = WWFakeTouches(hit);
    WWLog(@"step %lu pt %@ ok=%d", (unsigned long)i, cn, ok);
    if (!ok) {
        self.replaying = NO; gPending = nil;
        [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WWTabBar 0.1.129 pt step %lu %@ no-tap\nanc: %@", (unsigned long)i, st, WWAncestry(hit)];
        [self fail:@"有一步点不动，诊断已复制，发给我就行。"];
        return;
    }
    self.ctxNav = nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self.replaying) return;
        if (!self.captured && self.ptRetry < 3) { self.ptRetry++; WWLog(@"pt retry %d", self.ptRetry); [self pointStep:i n:0]; return; }
        self.ptRetry = 0;
        [self runStep:i + 1];
    });
}
- (void)pollStep:(NSUInteger)i n:(int)n {
    if (!self.replaying) return;
    NSString *t = [self.steps[i] hasPrefix:@"text:"] ? [self.steps[i] substringFromIndex:5] : self.steps[i];
    UIView *hit = nil; UIView *titleHit = nil;
    NSMutableArray *places = [NSMutableArray array];
    if (self.ctxNav) [places addObject:self.ctxNav.view];
    UIViewController *pres = gTBC.view.window.rootViewController; while (pres.presentedViewController) pres = pres.presentedViewController;
    if (pres && pres != gTBC.view.window.rootViewController) [places addObject:pres.view];
    if (gTBC.view.window) [places addObject:gTBC.view.window];
    for (UIView *pl in places) {
        NSMutableArray *ls = [NSMutableArray array], *ts = [NSMutableArray array];
        if (n == 0) WWPrime(pl);
        WWCollectD(pl, ls, ts, 0);
        for (NSUInteger k = 0; k < ts.count; k++) {
            if (![ts[k] isEqualToString:t] || ls[k] == self.status || [ls[k] isDescendantOfView:self.navigationController.navigationBar] || [ls[k] isDescendantOfView:gTBC.tabBar]) continue;
            BOOL inBar = NO; if ([ls[k] isMemberOfClass:[UILabel class]]) for (UIView *q = ls[k]; q; q = q.superview) if ([q isKindOfClass:[UINavigationBar class]]) { inBar = YES; break; }
            if (inBar) { if (!titleHit) titleHit = ls[k]; continue; }
            hit = ls[k]; break;
        }
        if (!hit) { NSUInteger k = WWFind(ts, t); if (k != NSNotFound && ls[k] != self.status && ![ls[k] isDescendantOfView:self.navigationController.navigationBar] && ![ls[k] isDescendantOfView:gTBC.tabBar]) { BOOL inBar = NO; if ([ls[k] isMemberOfClass:[UILabel class]]) for (UIView *q = ls[k]; q; q = q.superview) if ([q isKindOfClass:[UINavigationBar class]]) inBar = YES; if (!inBar) hit = ls[k]; } }
        if (hit) break;
    }
    if (!hit && n > 6 && self.ctxNav) hit = WWScan(self.ctxNav.topViewController.view, t);
    if (!hit && titleHit && n >= 10 && i == self.steps.count - 1) { WWLog(@"step %lu %@ already open (title)", (unsigned long)i, t); [self finishReplay]; return; }
    if (!hit) {
        if (n < 35) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self pollStep:i n:n + 1]; }); return; }
        self.replaying = NO; gPending = nil;
        [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WWTabBar 0.1.129 replay %@ stuck at step %lu (%@)\n%@", self.target, (unsigned long)i, t, [gCrumbs componentsJoinedByString:@"\n"]];
        [self closeDrawerIfShifted];
        [self fail:[NSString stringWithFormat:@"按录制路径走到「%@」这步卡住了。可以长按底栏重新录制，或把诊断发我。", t]];
        return;
    }
    self.capRoot = self.ctxNav.topViewController; self.captured = NO; gPending = self; self.curStep = i;
    BOOL ok = WWTrigger(hit);
    if (!ok) { UIControl *c = WWFindControl(hit); if (c) { [c sendActionsForControlEvents:UIControlEventTouchUpInside]; ok = YES; } }
    if (!ok) ok = WWFireGestures(hit, YES);
    if (!ok) ok = WWFakeTouches(hit);
    WWLog(@"step %lu %@ ok=%d", (unsigned long)i, t, ok);
    if (!ok) {
        NSString *anc = WWAncestry(hit);
        WWLog(@"anc %@", anc);
        self.replaying = NO; gPending = nil;
        [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WWTabBar 0.1.129 step %lu %@ no-tap\nanc: %@\n%@", (unsigned long)i, t, anc, [self.steps componentsJoinedByString:@">"]];
        [self fail:[NSString stringWithFormat:@"「%@」这一步点不动，诊断已复制，发给我就行。", t]];
        return;
    }
    self.ctxNav = nil;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self runStep:i + 1]; });
}
- (void)finishReplay {
    if (self.embedded) { self.replaying = NO; return; }
    // the last tap may push its page a moment later: keep catching it for a while
    if (self.replaying && self.waitLast < 15 && !self.captured) {
        self.waitLast++;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self finishReplay]; });
        return;
    }
    self.waitLast = 0;
    self.replaying = NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gPending == self) gPending = nil;
        UINavigationController *nav = self.navigationController;
        if (nav.viewControllers.count > 2) [nav setViewControllers:@[self, nav.viewControllers.lastObject] animated:NO];
        UIViewController *last = nav.viewControllers.count == 2 ? nav.viewControllers.lastObject : nil;
        if (last && WWCanHost(last)) {
            // show the final page as the tab's own content, not as a pushed page (pushed pages hide the tab bar)
            @try {
                [nav setViewControllers:@[self] animated:NO];
                [self closeEmbedded];
                [self addChildViewController:last];
                last.view.frame = self.view.bounds;
                last.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [self.view addSubview:last.view];
                [last didMoveToParentViewController:self];
                self.embedded = last;
                self.navigationItem.title = last.navigationItem.title ?: last.title ?: self.target;
                if (last.navigationItem.titleView) self.navigationItem.titleView = last.navigationItem.titleView;
                self.navigationItem.rightBarButtonItems = last.navigationItem.rightBarButtonItems;
                WWLog(@"hosted %@", NSStringFromClass([last class]));
        if (WWIsFlutterVC(last)) { [self hideOuterBarFor:last]; for (double t = 0.6; t < 3; t += 0.9) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self coverBackFor:last]; }); } if ([NSStringFromClass([last class]) hasPrefix:@"WA"]) for (double t = 0.5; t < 8; t += 1.5) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WWHideWABack(last); });
        if ([last isKindOfClass:[UINavigationController class]]) {
            UIViewController *r = ((UINavigationController *)last).viewControllers.firstObject;
            r.navigationItem.hidesBackButton = YES; r.navigationItem.leftBarButtonItems = nil;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ r.navigationItem.hidesBackButton = YES; r.navigationItem.leftBarButtonItems = nil; });
        }
        if ([NSStringFromClass([last class]) rangeOfString:@"Flutter"].location != NSNotFound) {
            [WWDefs() setBool:YES forKey:@"WWTB_hostFlutter_trying"]; [WWDefs() synchronize];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [WWDefs() setBool:NO forKey:@"WWTB_hostFlutter_trying"]; });
        }
                for (double t = 0.05; t < 1.0; t += 0.3) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WWForceTabBar(); });
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WWLog(@"tabbar %@", WWTabBarState()); WWDone(); });
            } @catch (NSException *e) { WWExc(e); }
        } else nav.viewControllers.lastObject.navigationItem.hidesBackButton = nav.viewControllers.count == 2;
        self.opened = YES; WWLog(@"replay done"); WWDone();
        [self dropTemp];
        [self closeDrawerIfShifted];
        if (self.preViews) {
            NSMutableArray *fresh = [NSMutableArray array];
            for (UIView *v in gTBC.view.window.subviews) if (![self.preViews containsObject:v] && v != self.presentedViewController.view) [fresh addObject:v];
            for (UIView *v in gTBC.view.window.rootViewController.view.subviews) if (![self.preViews containsObject:v]) [fresh addObject:v];
            for (UIView *v in fresh) {
                if ([self.presentedViewController.view isDescendantOfView:v] || [self.view isDescendantOfView:v]) continue;
                UIView *m = WWFindMask(v, 0);
                WWLog(@"leftover %@ mask=%@", NSStringFromClass([v class]), NSStringFromClass([m class]));
                if (m) WWFireGestures(m, NO);
            }
            self.preViews = nil;
        }
        if (nav.viewControllers.count == 1 && !self.embedded) self.status.text = [NSString stringWithFormat:@"%@已关闭，再点一下底栏「%@」打开", self.target, self.target];
        if (!self.embedded && [self.presentedViewController isKindOfClass:[UINavigationController class]] && [NSStringFromClass([self.presentedViewController class]) hasPrefix:@"WA"]) {
            WWLog(@"presented over tab -> host");
            self.hostTried = NO;
            UINavigationController *pn = (UINavigationController *)self.presentedViewController;
            @try { [self dismissViewControllerAnimated:NO completion:^{ [self capturePresentedNav:pn animated:NO completion:nil]; }]; } @catch (NSException *e) { WWExc(e); }
            return;
        }
        if ([self.target isEqualToString:@"审批"]) {
            UIViewController *top = gTBC.view.window.rootViewController; while (top.presentedViewController) top = top.presentedViewController;
            if ([top isKindOfClass:[UINavigationController class]]) top = ((UINavigationController *)top).topViewController;
            if (nav.viewControllers.count > 1) top = nav.viewControllers.lastObject;
            if (self.presentedViewController) top = self.presentedViewController;
            if (self.embedded) top = [self.embedded isKindOfClass:[UINavigationController class]] ? ((UINavigationController *)self.embedded).topViewController : self.embedded;
            [self selectSub:@"已提交" in:top tries:0];
        }
    });
}
- (void)triggerView:(UIView *)v root:(UIViewController *)root tabNav:(UINavigationController *)tabNav {
    self.capRoot = root; self.capTabNav = tabNav; self.captured = NO;
    gPending = self;
    WWLog(@"trigger %@ in %@ next=%@", WWTextOf(v), NSStringFromClass([root class]), self.nextTarget);
    BOOL ok = WWTrigger(v);
    WWLog(@"triggered ok=%d", ok);
    BOOL slow = [self.target isEqualToString:@"审批"];
    if (slow) { gLateSV = self; gLateUntil = CFAbsoluteTimeGetCurrent() + 25; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((slow ? 10.0 : 2.5) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.captured) return;
        gPending = nil;
        [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WWTabBar 0.1.129 target=%@ trigger=%d view=%@ tabNavTop=%@", self.target, ok, v, NSStringFromClass([tabNav.topViewController class])];
        [self fail:[NSString stringWithFormat:@"找到了「%@」但没点开。诊断已复制，发给我就行。", self.target]];
    });
}
- (void)chainFind:(NSString *)name in:(UIViewController *)page tries:(int)n {
    [page.view layoutIfNeeded];
    NSMutableArray *ls = [NSMutableArray array], *ts = [NSMutableArray array];
    WWCollect(page.view, ls, ts);
    NSUInteger i = WWFind(ts, name);
    UIView *hit = i != NSNotFound ? ls[i] : nil;
    if (!hit && n >= 2) hit = WWScan(page.view, name);
    if (!hit) {
        if (n < 10) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self chainFind:name in:page tries:n + 1]; }); return; }
        NSMutableString *tree = [NSMutableString string]; WWDump2(page.view, 0, tree);
        [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WWTabBar 0.1.129 chain %@ page=%@ labels=%@\n%@", name, NSStringFromClass([page class]), [ts componentsJoinedByString:@"|"], tree.length > 4000 ? [tree substringToIndex:4000] : tree];
        page.view.alpha = 1; WWDone(); self.opened = YES; self.status.text = [NSString stringWithFormat:@"没找到「%@」。诊断已复制，发给我就行。", name];
        return;
    }
    WWLog(@"chain found %@ in %@", name, NSStringFromClass([page class]));
    self.capRoot = page; self.capTabNav = page.navigationController; self.captured = NO;
    gPending = self;
    BOOL ok = WWTrigger(hit);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.captured) return;
        gPending = nil; self.opened = YES; WWDone();
        [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WWTabBar 0.1.129 chain-trigger %@ ok=%d view=%@", name, ok, hit];
    });
}
- (void)capturePresentedNav:(UINavigationController *)pn animated:(BOOL)a completion:(void (^)(void))c {
    WWLog(@"embed %@", NSStringFromClass([pn class]));
    if ([self.target isEqualToString:@"审批"]) [WWDefs() setInteger:0 forKey:@"WWTB_direct_fails"];
    self.captured = YES; if (!self.replaying) gPending = nil;
    NSString *next = self.nextTarget; self.nextTarget = nil;
    self.opened = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.hostTried) {
            // first choice: put the page inside the tab like 收藏 (tab bar stays, nothing to close)
            self.hostTried = YES;
            if (self.presentedViewController) { @try { [self dismissViewControllerAnimated:NO completion:nil]; } @catch (NSException *e) {} }
            [self hostPage:pn];
            [self.navigationController setNavigationBarHidden:YES animated:NO];
            self.replaying = NO; if (gPending == self) gPending = nil;
            WWDone();
            if (c) c();
            if ([self.target isEqualToString:@"审批"]) [self selectSub:@"已提交" in:pn tries:0];
            [self checkHosted:pn tries:0];
            return;
        }
        self.hostTried = NO;
        [self closeEmbedded];
        if (self.presentedViewController) { @try { [self dismissViewControllerAnimated:NO completion:nil]; } @catch (NSException *e) {} }
        self.definesPresentationContext = YES;
        self.navigationController.definesPresentationContext = YES;
        pn.modalPresentationStyle = UIModalPresentationCurrentContext;
        WWLog(@"present in tab %@", NSStringFromClass([pn class]));
        @try {
            [self presentViewController:pn animated:NO completion:^{
                WWDone();
                if (c) c();
                UIViewController *top = pn;
                [self fitPresented];
                if (self.steps) {
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        CGRect r = [self.view convertRect:self.view.bounds toView:nil];
                        WWLog(@"tab x=%.0f", r.origin.x);
                        if (r.origin.x > 20) {
                            WWCloseDrawer(pn);
                            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                                CGRect r2 = [self.view convertRect:self.view.bounds toView:nil];
                                WWLog(@"tab x after=%.0f", r2.origin.x);
                                if (r2.origin.x > 20) {
                                    NSMutableString *d = [NSMutableString string]; WWDumpF(gTBC.view.window, 0, d);
                                    [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WWTabBar 0.1.129 drawer still open\n%@\n%@", [gCrumbs componentsJoinedByString:@"\n"], d];
                                }
                            });
                        }
                    });
                    return;
                }
                if (next) [self chainFind:next in:top tries:0];
                else if ([self.target isEqualToString:@"审批"]) [self selectSub:@"已提交" in:top tries:0];
            }];
        } @catch (NSException *e) { WWExc(e); }
    });
}
- (void)fitPresented {
    UIViewController *pv = self.presentedViewController; if (!pv) return;
    UITabBar *bar = gTBC.tabBar; if (!bar || bar.hidden) return;
    CGRect br = [bar convertRect:bar.bounds toView:nil];
    UIView *cont = pv.view.superview;   // UITransitionView of the presentation
    UIView *target = (cont && cont != self.view && cont != self.navigationController.view) ? cont : pv.view;
    CGRect f = target.frame;
    CGRect inWin = [target.superview convertRect:f toView:nil];
    CGFloat over = CGRectGetMaxY(inWin) - br.origin.y;
    if (over > 1) { f.size.height -= over; target.frame = f; if (target != pv.view) pv.view.frame = target.bounds; }
    [bar.superview bringSubviewToFront:bar];
    WWLog(@"fit over=%.0f", over);
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (self.embedded && self.navigationController.viewControllers.count == 1 && gTBC.selectedViewController == self.navigationController) {
        WWForceTabBar();
    }
    if (self.presentedViewController) [self fitPresented];
}
static void WWEarlyPreload(int n);
static BOOL WWEngineWarm(void) {
    // WeCom's own mini-program engine preload. 0.1.88 called it during the splash screen and crashed a few seconds later, so now:
    // only after the main screen has been up 2 s, only if WeCom's own switch allows client preload, and a crash within 60 s turns it off for good
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    Class waw = NSClassFromString(@"WeAppWrapper"); SEL gsel = NSSelectorFromString(@"genWeAppNewPreloadTaskIfNoTask");
    static BOOL once = NO;   // the main tab bar can appear more than once (0.1.119 log: engine + 审批 preload fired 5 times)
    if (once) return YES;
    if (gSafe || [d boolForKey:@"WWTB_rtwarm_bad"] || !waw || ![waw respondsToSelector:gsel]) return NO;
    once = YES;
    // 0.1.123: user asked for 1.5 s in total before 审批 starts (was 1.5 + 0.8). If WeCom dies during this faster start, the next launch goes back to 1.5 + 0.8 by itself and keeps the engine on
    BOOL fast = ![d boolForKey:@"WWTB_fast_bad"];
    double engAt = fast ? 1.0 : 1.5, preAfter = fast ? 0.5 : 0.8;
    if (fast) { [d setBool:YES forKey:@"WWTB_fast_trying"]; [d synchronize]; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [d setBool:NO forKey:@"WWTB_fast_trying"]; [d synchronize]; }); }
    // order matters: engine first, then open 审批 on top of the warm engine (0.1.119 had it backwards: 审批 opened at 0 s, engine at 2 s)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(engAt * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        BOOL ran = NO;
        Class cfg = NSClassFromString(@"WWKWeAppConfigHelper"); SEL csel = NSSelectorFromString(@"isCloseClientPreload");
        if (cfg && [cfg respondsToSelector:csel] && ((BOOL (*)(id, SEL))objc_msgSend)(cfg, csel)) WWLog(@"weapp preload closed by WeCom");
        else if ([UIApplication sharedApplication].applicationState == UIApplicationStateActive) {
            [d setBool:YES forKey:@"WWTB_rtwarm_trying"]; [d synchronize];
            @try { ((void (*)(id, SEL))objc_msgSend)(waw, gsel); ran = YES; WWLog(@"weapp engine preload"); } @catch (NSException *e) { WWExc(e); }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [d setBool:NO forKey:@"WWTB_rtwarm_trying"]; [d synchronize]; });
        }
        WWLog(@"start timing %.1f+%.1f", engAt, preAfter); dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((ran ? preAfter : 0.0) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WWLog(@"审批 preload after engine"); WWEarlyPreload(0); });
    });
    return YES;
}
- (BOOL)ownBarMode {
    // 微盘 draws its own top bar: keep ours hidden from the start so the page never jumps
    return [self.target isEqualToString:@"微盘"] && ![WWDefs() boolForKey:@"WWTB_ownbar_bad"] && ![WWDefs() boolForKey:@"WWTB_hostFlutter_bad"];
}
- (void)viewWillAppear:(BOOL)a {
    [super viewWillAppear:a];
    if ([self.target isEqualToString:@"收藏"] && !self.embedded && !self.presentedViewController && !self.replaying && gPending != self && self.navigationController.viewControllers.count == 1 && NSClassFromString(@"WWFavoritesListController") && ![WWDefs() boolForKey:@"WWTB_destbad_收藏"] && ![WWDefs() boolForKey:@"WWTB_favearly_bad"] && (gTabSwitched || CFAbsoluteTimeGetCurrent() - gLaunch >= 3)) {
        // put 收藏 in before the tab is on screen, so no blank page shows first
        [WWDefs() setBool:YES forKey:@"WWTB_favearly_bad"]; [WWDefs() synchronize];   // a crash here turns this off for good
        WWLog(@"收藏 early embed");
        self.tries = 0; self.steps = nil; self.presentRetries = 0; self.autoRetry = 0;
        @try { [self attempt]; } @catch (NSException *e) { WWExc(e); }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [WWDefs() setBool:NO forKey:@"WWTB_favearly_bad"]; [WWDefs() synchronize]; });
    }
    if ([self ownBarMode] && self.navigationController.viewControllers.count == 1 && !self.navigationController.navigationBarHidden) {
        [WWDefs() setBool:YES forKey:@"WWTB_ownbar_trying"]; [WWDefs() synchronize];
        @try { [self.navigationController setNavigationBarHidden:YES animated:NO]; } @catch (NSException *e) { WWExc(e); }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [WWDefs() setBool:NO forKey:@"WWTB_ownbar_trying"]; [WWDefs() synchronize]; });
    }
}
- (void)coverBackFor:(UIViewController *)last {
    // the page's own "‹" has nothing to go back to inside a tab: cover it with its own background so it can't be seen or tapped
    if (self.embedded != last || !last.view.window || [WWDefs() boolForKey:@"WWTB_noback_off"]) return;
    @try {
        UIView *pv = last.view;
        CGFloat top = pv.safeAreaInsets.top;
        if (top < 20) top = pv.window.safeAreaInsets.top;
        CGRect r = CGRectMake(0, top, 56, 44);
        UIColor *bg = nil;
        UIGraphicsImageRenderer *ren = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1, 1)];
        UIImage *img = [ren imageWithActions:^(UIGraphicsImageRendererContext *c) { [pv drawViewHierarchyInRect:CGRectMake(-62, -(top + 6), pv.bounds.size.width, pv.bounds.size.height) afterScreenUpdates:NO]; }];
        CGImageRef cg = img.CGImage;
        if (cg) {
            unsigned char px[4] = {0};
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            CGContextRef ctx = CGBitmapContextCreate(px, 1, 1, 8, 4, cs, kCGImageAlphaPremultipliedLast);
            if (ctx) { CGContextDrawImage(ctx, CGRectMake(0, 0, 1, 1), cg); CGContextRelease(ctx); }
            CGColorSpaceRelease(cs);
            if (px[3] > 200) bg = [UIColor colorWithRed:px[0] / 255.0 green:px[1] / 255.0 blue:px[2] / 255.0 alpha:1];
        }
        if (!bg) bg = [UIColor systemBackgroundColor];
        if (!self.backCover) { self.backCover = [UIView new]; self.backCover.userInteractionEnabled = YES; }
        self.backCover.backgroundColor = bg;
        self.backCover.frame = [pv convertRect:r toView:self.view];
        [self.view addSubview:self.backCover];
        [self.view bringSubviewToFront:self.backCover];
        WWLog(@"back covered y=%.0f", self.backCover.frame.origin.y);
    } @catch (NSException *e) { WWExc(e); }
}
- (void)hideOuterBarFor:(UIViewController *)last {
    // 微盘 (Flutter) draws its own top bar: hide ours once it has settled, only while its tab is the one on screen
    if ([WWDefs() boolForKey:@"WWTB_ownbar_bad"]) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.embedded != last || gTBC.selectedViewController != self.navigationController || self.navigationController.viewControllers.count != 1 || self.navigationController.navigationBarHidden) return;
        WWLog(@"hide outer bar");
        [WWDefs() setBool:YES forKey:@"WWTB_ownbar_trying"]; [WWDefs() synchronize];
        @try { [self.navigationController setNavigationBarHidden:YES animated:NO]; } @catch (NSException *e) { WWExc(e); }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [WWDefs() setBool:NO forKey:@"WWTB_ownbar_trying"]; [WWDefs() synchronize]; });
    });
}
- (void)hostPage:(UIViewController *)last {
    UINavigationController *nav = self.navigationController;
    @try {
        if ([nav.viewControllers containsObject:last]) [nav setViewControllers:@[self] animated:NO];
        else if (nav.viewControllers.count > 1) [nav setViewControllers:@[self] animated:NO];
        [self dropTemp];
        [self closeEmbedded];
        [self addChildViewController:last];
        CGRect fr = self.view.bounds;
        if ([NSStringFromClass([last class]) hasPrefix:@"WA"] && gTBC.tabBar) fr.size.height -= gTBC.tabBar.frame.size.height;   // web mini-app has its own bottom bar: keep it above ours
        last.view.frame = fr;
        last.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self.view addSubview:last.view];
        [last didMoveToParentViewController:self];
        self.embedded = last;
        self.opened = YES;
        if (gLateSV == self) gLateSV = nil;
        self.navigationItem.title = last.navigationItem.title ?: last.title ?: self.target;
        if (last.navigationItem.titleView) self.navigationItem.titleView = last.navigationItem.titleView;
        self.navigationItem.rightBarButtonItems = last.navigationItem.rightBarButtonItems;
        WWLog(@"hosted %@", NSStringFromClass([last class]));
        if (WWIsFlutterVC(last)) { [self hideOuterBarFor:last]; for (double t = 0.6; t < 3; t += 0.9) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self coverBackFor:last]; }); } if ([NSStringFromClass([last class]) hasPrefix:@"WA"]) for (double t = 0.5; t < 8; t += 1.5) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WWHideWABack(last); });
        if ([last isKindOfClass:[UINavigationController class]]) {
            UIViewController *r = ((UINavigationController *)last).viewControllers.firstObject;
            r.navigationItem.hidesBackButton = YES; r.navigationItem.leftBarButtonItems = nil;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ r.navigationItem.hidesBackButton = YES; r.navigationItem.leftBarButtonItems = nil; });
        }
        if ([NSStringFromClass([last class]) rangeOfString:@"Flutter"].location != NSNotFound) {
            [WWDefs() setBool:YES forKey:@"WWTB_hostFlutter_trying"]; [WWDefs() synchronize];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [WWDefs() setBool:NO forKey:@"WWTB_hostFlutter_trying"]; });
        }
        for (double t = 0.05; t < 1.0; t += 0.3) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WWForceTabBar(); });
    } @catch (NSException *e) { WWExc(e); }
}
- (void)checkHosted:(UINavigationController *)pn tries:(int)n {
    // check sooner (1.5 s, then every 2 s) so a page that came up blank (started too early) is reloaded before you get to it
    double dl = n == 0 ? 1.5 : (self.fastCheck ? 0.2 : 2.0); self.fastCheck = NO;
    if ([NSStringFromClass([pn class]) hasPrefix:@"WA"] && [objc_getAssociatedObject(self.navigationController, "wwtbGhost") boolValue]) dl = n == 0 ? 1.0 : 0.5;   // 0.1.122: background 审批: look sooner and more often (only reads the page; the open timing itself is unchanged)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(dl * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.embedded != pn) return;
        if (!pn.view.window) { self.checkWaiting = YES; WWLog(@"hosted check waits for tab"); return; }   // loaded in the background: never reload an off-screen page
        WKWebView *w = WWFindWeb(pn.view);
        if (!w) {   // mini-program still on its loading screen: its web page appears a bit later, keep checking
            if (n < 8 && [NSStringFromClass([pn class]) hasPrefix:@"WA"]) { WWLog(@"hosted waits for web %d", n); [self checkHosted:pn tries:n + 1]; return; }
            self.hostTried = NO; [self stopLoadPulse]; WWLog(@"hosted native"); return; }
        [w evaluateJavaScript:@"document.body ? document.body.innerText.trim().length : 0" completionHandler:^(id r, NSError *err) {
            NSInteger len = err ? 0 : [r integerValue];
            WWLog(@"hosted web text=%ld try=%d", (long)len, n);
            if (len > 0) { [self stopLoadPulse]; WWHideWABack(pn); WWHideWABackWeb(pn); { UINavigationController *pp = pn; for (double t = 1.5; t < 7; t += 2.5) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WWHideWABackWeb(pp); }); } self.hostTried = NO; return; }
            // still blank: keep it in the tab (never fall back to a pop-up), just reload and wait
            BOOL onScreen = gTBC.selectedViewController == self.navigationController && ![objc_getAssociatedObject(self.navigationController, "wwtbGhost") boolValue];
            BOOL ghostNow = [objc_getAssociatedObject(self.navigationController, "wwtbGhost") boolValue];
            BOOL isWA = [NSStringFromClass([pn class]) hasPrefix:@"WA"];   // 0.1.119: never close + reopen a mini-program (审批) — doing it right after the old one crashed WeCom
            if (isWA && n >= 1 && n < 8) WWLog(@"hosted WA blank, wait (no reopen)");
            if ((!isWA || ghostNow) && (onScreen || ghostNow) && (n >= 1 || (isWA && ghostNow)) && CFAbsoluteTimeGetCurrent() - self.lastReopen > 30) {   // 0.1.120: in the background the first 审批 open is always blank (every log): reopen at the first check (1.5 s) instead of the second (3.5 s)
   // 0.1.119: 审批 is reopened only while still preloading in the background (that is how direct open + reopen worked before); never once it is on screen (that crashed)   // also during background preload: an open started too early comes up blank, a fresh one works
                // a blank page that reloading doesn't fix (its web process was most likely killed for memory): throw it away and open 审批 fresh
                self.lastReopen = CFAbsoluteTimeGetCurrent();
                WWLog(@"hosted blank, reopen fresh"); if (self.usedPath) { [WWDefs() removeObjectForKey:@"WWTB_waSubPath"]; WWLog(@"forget enterPath"); }
                @try { [self closeEmbedded]; } @catch (NSException *x) { WWExc(x); }
                self.hostTried = NO; self.subDone = NO; self.opened = NO; self.tries = 0; self.steps = nil; self.replaying = NO; self.presentRetries = 0; self.captured = NO;
                self.status.text = @"正在重新打开审批…";
                @try { [self attempt]; } @catch (NSException *x) { WWExc(x); }
                return;
            }
            if (n < 8) { if (n == 1 || n == 3 || n == 6) { WWLog(@"hosted blank, reload"); self.subDone = NO; if (![NSStringFromClass([pn class]) hasPrefix:@"WA"]) [w reload]; if ([self.target isEqualToString:@"审批"]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self selectSub:@"已提交" in:pn.topViewController ?: pn tries:0]; }); } [self checkHosted:pn tries:n + 1]; return; }
        }];
    });
}
- (void)dropTemp {
    UINavigationController *t = self.tempNav; if (!t) return;
    self.tempNav = nil;
    @try { [t willMoveToParentViewController:nil]; [t.view removeFromSuperview]; [t removeFromParentViewController]; } @catch (NSException *e) { WWExc(e); }
}
- (void)closeDrawerIfShifted {
    CGRect r = [self.view convertRect:self.view.bounds toView:nil];
    WWLog(@"tab x=%.0f", r.origin.x);
    if (r.origin.x <= 20) return;
    WWCloseDrawer(nil);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        CGRect r2 = [self.view convertRect:self.view.bounds toView:nil];
        WWLog(@"tab x after=%.0f", r2.origin.x);
        if (r2.origin.x > 20) {
            NSMutableString *d = [NSMutableString string]; WWDumpF(gTBC.view.window, 0, d);
            [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WWTabBar 0.1.129 drawer still open\n%@\n%@", [gCrumbs componentsJoinedByString:@"\n"], d];
        }
    });
}
- (void)closeEmbedded {
    UIViewController *e = self.embedded;
    if (!e) return;
    self.embedded = nil;
    @try { [e willMoveToParentViewController:nil]; [e.view removeFromSuperview]; [e removeFromParentViewController]; } @catch (NSException *x) { WWExc(x); }
    [self.backCover removeFromSuperview];
    if (![self ownBarMode]) [self.navigationController setNavigationBarHidden:NO animated:NO];
    self.navigationItem.rightBarButtonItems = nil; self.navigationItem.titleView = nil; self.navigationItem.title = self.target;
    self.opened = NO;
    self.status.text = [NSString stringWithFormat:@"%@已关闭，再点一下底栏「%@」打开", self.target, self.target];
}
- (void)capture:(UIViewController *)vc {
    WWLog(@"pushed %@ next=%@", NSStringFromClass([vc class]), self.nextTarget);
    if (self.captured) return;
    if (self.replaying || self.steps) {
        self.captured = YES;
        if (self.curStep >= (NSInteger)self.steps.count - 1 && !self.view.window) {
            // the user left this tab while it was opening: don't build the page in a hidden tab (Flutter crashed there); finish when the tab is shown again
            self.replaying = NO; if (gPending == self) gPending = nil;
            self.deferredPage = vc; WWLog(@"defer %@ until tab shown", NSStringFromClass([vc class])); WWDone();
            return;
        }
        if (self.curStep >= (NSInteger)self.steps.count - 1 && WWCanHost(vc)) {
            // the page the path ends on: show it as the tab's own content
            self.replaying = NO; if (gPending == self) gPending = nil;
            [self hostPage:vc];
            WWDone();
            return;
        }
        UINavigationController *nav = self.navigationController;
        NSMutableArray *st = [nav.viewControllers mutableCopy]; [st addObject:vc];
        @try { [nav setViewControllers:st animated:NO]; } @catch (NSException *e) { WWExc(e); }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self closeDrawerIfShifted]; });
        return;
    }
    self.captured = YES; gPending = nil;
    NSString *next = self.nextTarget; self.nextTarget = nil;
    UINavigationController *nav = self.navigationController;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSMutableArray *st = [nav.viewControllers mutableCopy];
        if (st.count > 1 && !next) [st removeObjectsInRange:NSMakeRange(1, st.count - 1)];   // drop the intermediate page once the final one arrives
        [st addObject:vc];
        @try { [nav setViewControllers:st animated:NO]; } @catch (NSException *e) { WWExc(e); }
        self.opened = YES; WWLog(@"shown"); WWDone();
        vc.navigationItem.hidesBackButton = (st.count == 2);
        if (next) { vc.view.alpha = 0; [WWDefs() setObject:self.viaMore forKey:[@"WWTB_via_" stringByAppendingString:self.target]]; [self chainFind:next in:vc tries:0]; }
        else if ([self.target isEqualToString:@"审批"]) [self selectSub:@"已提交" in:vc tries:0];
    });
}
static WKWebView *WWFindWeb(UIView *v) {
    if ([v isKindOfClass:[WKWebView class]]) return (WKWebView *)v;
    for (UIView *s in v.subviews) { WKWebView *w = WWFindWeb(s); if (w) return w; }
    return nil;
}

// hide the 我审批的 / 模板 sub-tabs of the 审批 mini-app (kept hidden across reloads and re-renders)
static NSString *const kWWHideJS = @"(function(){if(window.__wwtbHide)return;window.__wwtbHide=1;"
 "var H=['我审批的','模板'];"
 "function off(){try{return window.__wwtbShow==1||localStorage.getItem('__wwtbShow')=='1';}catch(e){return window.__wwtbShow==1;}}"
 "window.__wwtbRun=function(){if(off()){document.querySelectorAll('[data-wwtb]').forEach(function(e){e.style.removeProperty('display');e.removeAttribute('data-wwtb');});return;}run();};"
 "function run(){try{if(off())return;var b=document.body;if(!b)return;var tw=document.createTreeWalker(b,NodeFilter.SHOW_TEXT,null);var t,hit=[];"
 "while(t=tw.nextNode()){var s=(t.nodeValue||'').trim();if(H.indexOf(s)>=0)hit.push(t.parentElement);}"
 "hit.forEach(function(e){var c=e;for(var k=0;k<8&&c&&c.parentElement;k++){var p=c.parentElement;var tx=p.innerText||'';"
 "if(p.children.length>=3&&tx.indexOf('已提交')>=0&&tx.indexOf('发起申请')>=0){var r=p.getBoundingClientRect();if(r.top>innerHeight*0.5&&c.style.display!='none'){c.style.setProperty('display','none','important');c.setAttribute('data-wwtb','1');}return;}c=p;}});"
 "}catch(e){}}"
 "run();new MutationObserver(function(){clearTimeout(window.__wwtbT);window.__wwtbT=setTimeout(run,60);}).observe(document.documentElement,{childList:true,subtree:true,characterData:true});})();";
static void WWHideSubTabs(WKWebView *w) {
    if (!w || [WWDefs() boolForKey:@"WWTB_showSub"]) return;
    if (![objc_getAssociatedObject(w, "wwtbHide") boolValue]) {
        objc_setAssociatedObject(w, "wwtbHide", @YES, OBJC_ASSOCIATION_RETAIN);
        @try {
            WKUserScript *us = [[WKUserScript alloc] initWithSource:kWWHideJS injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:YES];
            [w.configuration.userContentController addUserScript:us];
        } @catch (NSException *e) { WWExc(e); }
        WWLog(@"hide subtabs installed");
    }
    [w evaluateJavaScript:kWWHideJS completionHandler:nil];
}
- (void)selectSub:(NSString *)name in:(UIViewController *)vc tries:(int)n {
    // start a fresh selection run; older runs stop themselves
    if (n == 0) { self.subGen++; self.subDone = NO; self.subTaps = 0; if (vc != self.subVC) { self.jumped = NO; self.homeURL = nil; } self.subVC = vc; }
    [self subRun:name in:vc n:n gen:self.subGen last:-1 stable:0];
}
- (void)subRun:(NSString *)name in:(UIViewController *)vc n:(int)n gen:(int)gen last:(NSInteger)last stable:(int)stable {
    if (gen != self.subGen || self.subDone || !vc) return;
    if (n > 60) {   // ~30 s
        WWLog(@"sub %@ gave up", name);
        [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WWTabBar 0.1.129 审批 已提交 没点上\n%@", [gCrumbs componentsJoinedByString:@"\n"]];
        return;
    }
    void (^again)(NSInteger, int) = ^(NSInteger l, int st) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self subRun:name in:vc n:n + 1 gen:gen last:l stable:st]; });
    };
    if (!vc.view.window) { WWLog(@"sub %@ waits for tab", name); return; }   // loaded in the background: picked up again when the tab is shown
    WKWebView *w = WWFindWeb(vc.view);
    if (w && [name isEqualToString:@"已提交"]) WWHideSubTabs(w);
    if (!w) {
        NSMutableArray *ls = [NSMutableArray array], *ts = [NSMutableArray array];
        WWCollect(vc.view, ls, ts);
        NSUInteger i = WWFind(ts, name);
        if (i != NSNotFound) { BOOL ok = WWTrigger(ls[i]); if (!ok) ok = WWFireGestures(ls[i], YES); if (!ok) ok = WWFakeTouches(ls[i]); WWLog(@"sub %@ native ok=%d", name, ok); if (ok) { self.subDone = YES; return; } }
        again(-1, 0); return;
    }
    // web page: wait until it has finished loading (text stops changing), then tap, then check the page really switched
    NSString *probe = [NSString stringWithFormat:@"(function(){var n='%@';var t=document.body?document.body.innerText:'';var h=0;for(var i=0;i<t.length;i++){h=(h*31+t.charCodeAt(i))|0;}var c=[].slice.call(document.querySelectorAll('body *')).filter(function(e){return (e.innerText||'').trim()===n&&e.getBoundingClientRect().width>0;});return (c.length?1:0)+','+h+','+t.length;})()", name];
    [w evaluateJavaScript:probe completionHandler:^(id r, NSError *err) {
        NSArray *pp = [r isKindOfClass:[NSString class]] ? [r componentsSeparatedByString:@","] : nil;
        if (err || pp.count < 3) { again(-1, 0); return; }
        BOOL has = [pp[0] intValue] == 1; NSInteger h = [pp[1] integerValue]; NSInteger len = [pp[2] integerValue];
        if (!has || len < 4) { again(-1, 0); return; }
        int st = (h == last) ? stable + 1 : 0;
        if (st < 2) { again(h, st); return; }   // still loading
        // fast path: go straight to the 已提交 address we saw last time (same web view, keeps sign-in)
        NSString *saved = [WWDefs() stringForKey:@"WWTB_waSubURL"];
        NSString *cur = w.URL.absoluteString;
        BOOL miniApp = [NSStringFromClass([self.embedded class]) hasPrefix:@"WA"] || [NSStringFromClass([vc.navigationController class]) hasPrefix:@"WA"];   // mini-program: jumping by address reloads the whole page (a 2nd refresh); tapping the tab switches in place
        if (saved.length && (!miniApp || self.subTaps >= 2) && !self.jumped && cur.length && ![cur isEqualToString:saved]) {
            self.jumped = YES; self.homeURL = cur;
            WWLog(@"sub jump");
            [w evaluateJavaScript:[NSString stringWithFormat:@"location.replace(%@)", [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:@[saved] options:0 error:nil] encoding:NSUTF8StringEncoding]] completionHandler:nil];
            // check it landed on a real page; if not, forget the address and go back
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(6.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [w evaluateJavaScript:probe completionHandler:^(id r4, NSError *e4) {
                    NSArray *q4 = [r4 isKindOfClass:[NSString class]] ? [r4 componentsSeparatedByString:@","] : nil;
                    if (q4.count >= 3 && [q4[0] intValue] == 1 && [q4[2] integerValue] > 4) { WWLog(@"sub jump ok"); self.subDone = YES; self.subGen++; return; }
                    WWLog(@"sub jump bad, forget");
                    [WWDefs() removeObjectForKey:@"WWTB_waSubURL"];
                    if (self.homeURL) [w loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:self.homeURL]]];
                }];
            });
            again(-1, 0); return;
        }
        if (!self.homeURL && cur.length) self.homeURL = cur;
        if (miniApp && !self.infoDone) {
            self.infoDone = YES;
            NSString *info = [NSString stringWithFormat:@"(function(){try{var n='%@';var L=(window.__wxConfig&&__wxConfig.tabBar&&__wxConfig.tabBar.list)||[];var p='';for(var i=0;i<L.length;i++){if(L[i].text===n)p=L[i].pagePath;}return JSON.stringify({r:window.__route__||'',p:p,c:L.length,u:String(location.href).slice(0,160)});}catch(e){return 'err '+e;}})()", name];
            [w evaluateJavaScript:info completionHandler:^(id ri, NSError *ei) {
                WWLog(@"wa info %@", ri ?: ei.localizedDescription);
                WWLog(@"saved sub url %@", [[WWDefs() stringForKey:@"WWTB_waSubURL"] ?: @"-" substringToIndex:MIN((NSUInteger)160, ([WWDefs() stringForKey:@"WWTB_waSubURL"] ?: @"-").length)]);
                NSDictionary *j = [ri isKindOfClass:[NSString class]] ? [NSJSONSerialization JSONObjectWithData:[ri dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] : nil;
                NSString *pp2 = [j isKindOfClass:[NSDictionary class]] ? j[@"p"] : nil;
                if ([pp2 isKindOfClass:[NSString class]] && pp2.length) [WWDefs() setObject:pp2 forKey:@"WWTB_waSubPath"];
            }];
        }
        if (self.subTaps >= 3) { WWLog(@"sub %@ stop after 3 taps", name); self.subDone = YES; return; }
        NSString *act = [NSString stringWithFormat:@"(function(){var n='%@';if(n==='已提交'){var T=document.body?document.body.innerText:'';return (T.indexOf('审批状态')>=0&&T.indexOf('提交日期')>=0)?1:0;}try{var L=(window.__wxConfig&&__wxConfig.tabBar&&__wxConfig.tabBar.list)||[];var R=String(window.__route__||'').replace(/\\.html$/,'');if(R){for(var i=0;i<L.length;i++){if(L[i].text===n){return R===String(L[i].pagePath).replace(/\\.html$/,'')?1:0;}}}}catch(e){}var others=['发起申请','我审批的','模板','待处理','已处理'];function col(t){var c=[].slice.call(document.querySelectorAll('body *')).filter(function(e){return (e.innerText||'').trim()===t&&e.getBoundingClientRect().width>0;});if(!c.length)return null;return getComputedStyle(c[c.length-1]).color;}var me=col(n);if(!me)return 0;var seen=0;for(var i=0;i<others.length;i++){var o=col(others[i]);if(o){seen++;if(o===me)return 0;}}return seen?1:0;})()", name];
        [w evaluateJavaScript:act completionHandler:^(id ra, NSError *ea) {
        if ([ra intValue] == 1) { WWLog(@"sub %@ already active", name); self.subDone = YES;
            NSString *u = w.URL.absoluteString; if (u.length && self.homeURL && ![u isEqualToString:self.homeURL]) [WWDefs() setObject:u forKey:@"WWTB_waSubURL"];
            return; }
        self.subTaps++;
        NSString *tap = [NSString stringWithFormat:@"(function(){var n='%@';var c=[].slice.call(document.querySelectorAll('body *')).filter(function(e){return (e.innerText||'').trim()===n&&e.getBoundingClientRect().width>0;});if(!c.length)return 0;var e=c[c.length-1];var r=e.getBoundingClientRect();var x=r.left+r.width/2,y=r.top+r.height/2;var tg=document.elementFromPoint(x,y)||e;function fire(el){try{var t=new Touch({identifier:Date.now(),target:el,clientX:x,clientY:y,pageX:x,pageY:y});el.dispatchEvent(new TouchEvent('touchstart',{bubbles:true,cancelable:true,touches:[t],targetTouches:[t],changedTouches:[t]}));el.dispatchEvent(new TouchEvent('touchend',{bubbles:true,cancelable:true,touches:[],targetTouches:[],changedTouches:[t]}));}catch(x1){}['pointerdown','mousedown','pointerup','mouseup'].forEach(function(k){try{el.dispatchEvent(new MouseEvent(k,{bubbles:true,cancelable:true,clientX:x,clientY:y}));}catch(x2){}});}fire(tg);tg.click();if(tg!==e)e.click();return 1;})()", name];
        [w evaluateJavaScript:tap completionHandler:^(id r2, NSError *e2) {
            WWLog(@"sub %@ tap=%@ try=%d", name, r2, n);
            // verify: the list under the tab must change; if not, tap again
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (gen != self.subGen) return;
                [w evaluateJavaScript:probe completionHandler:^(id r3, NSError *e3) {
                    NSArray *q = [r3 isKindOfClass:[NSString class]] ? [r3 componentsSeparatedByString:@","] : nil;
                    NSInteger h2 = q.count >= 3 ? [q[1] integerValue] : h;
                    WWLog(@"sub %@ changed=%d", name, h2 != h);
                    if (h2 != h && [name isEqualToString:@"已提交"]) {   // changed is not enough: make sure it is the 已提交 list
                        [w evaluateJavaScript:@"(function(){var T=document.body?document.body.innerText:'';return (T.indexOf('审批状态')>=0&&T.indexOf('提交日期')>=0)?1:0;})()" completionHandler:^(id rv, NSError *ev) {
                            WWLog(@"sub 已提交 verified=%@", rv);
                            if ([rv intValue] == 1) self.subDone = YES; else again(-1, 0);
                        }];
                        return; }
                    if (h2 != h) { self.subDone = YES;
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            NSString *u = w.URL.absoluteString;
                            if (u.length && ![u isEqualToString:self.homeURL]) { [WWDefs() setObject:u forKey:@"WWTB_waSubURL"]; WWLog(@"sub url saved"); }
                        });
                        return; }
                                        again(-1, 0);
                }];
            });
        }];
        }];
    }];
}
- (void)fail:(NSString *)msg { [self dropTemp]; WWLog(@"fail %@", msg); WWDone(); self.status.text = msg; self.opened = NO; }
@end

static void WWUnghost(UIViewController *n) {
    if (![objc_getAssociatedObject(n, "wwtbGhost") boolValue]) return;
    objc_setAssociatedObject(n, "wwtbGhost", nil, OBJC_ASSOCIATION_RETAIN);
    if (gTBC && n.view.superview == gTBC.view && gTBC.selectedViewController != n) [n.view removeFromSuperview];   // was parked in the tab bar controller's own view; let it put the page where it belongs
    n.view.alpha = 1; n.view.userInteractionEnabled = YES;
    [WWDefs() setBool:YES forKey:@"WWTB_unghost_trying"]; [WWDefs() synchronize];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [WWDefs() setBool:NO forKey:@"WWTB_unghost_trying"]; [WWDefs() synchronize]; });
    WWLog(@"preload unghost");
}
static NSString *gRecTarget;
static void WWPreload(NSString *name) {
    if (gSafe || gPending || !gSCNavs[name]) return;
    UINavigationController *n = gSCNavs[name];
    if (![gTBC.viewControllers containsObject:n] || gTBC.selectedViewController == n) return;
    WWShortcutVC *sv = (WWShortcutVC *)n.viewControllers.firstObject;
    if (![sv isKindOfClass:[WWShortcutVC class]] || sv.embedded || sv.presentedViewController || sv.replaying) return;
    if ([WWDefs() boolForKey:@"WWTB_preload_bad"]) return;
    WWLog(@"preload %@", name);
    [WWDefs() setBool:YES forKey:@"WWTB_preload_trying"]; [WWDefs() synchronize];
    [sv loadViewIfNeeded];
    // keep the tab's page in the window, invisible and untouchable, so the web page really loads in the background
    if (!n.view.window && gTBC.view.window) {
        n.view.frame = gTBC.view.bounds;
        n.view.alpha = 0.011; n.view.userInteractionEnabled = NO;
        objc_setAssociatedObject(n, "wwtbGhost", @YES, OBJC_ASSOCIATION_RETAIN);
        [gTBC.view insertSubview:n.view atIndex:0];
        [n.view layoutIfNeeded];
        // a nav controller that never "appeared" doesn't put its page in its view: then the hidden page isn't in the window,
        // and 审批 (a mini-program web view) never loads in the background — which is why it was always blank and reloaded on tap
        if (!sv.view.window) { sv.view.frame = n.view.bounds; [n.view addSubview:sv.view]; [sv.view layoutIfNeeded]; WWLog(@"ghost: page attached"); }
        WWLog(@"preload ghost in window %d", sv.view.window != nil);
    }
    sv.opened = NO; sv.tries = 0; sv.steps = nil; sv.presentRetries = 0;
    @try { [sv attempt]; } @catch (NSException *e) { WWExc(e); }
}
static void WWEarlyPreload(int n) {
    if (gRecTarget) return;
    UINavigationController *pn = gSCNavs[@"审批"]; WWShortcutVC *psv = (WWShortcutVC *)pn.viewControllers.firstObject;
    if ([psv isKindOfClass:[WWShortcutVC class]] && (psv.embedded || psv.replaying)) return;
    if ((gPending || !pn) && n < 10) { dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WWEarlyPreload(n + 1); }); return; }
    WWPreload(@"审批");
}
@interface UITabBarController (WWTB)
- (void)wwtb_manage:(UILongPressGestureRecognizer *)g;
@end

%hook UITabBarController
- (void)setViewControllers:(NSArray *)vcs animated:(BOOL)a {
    if (gSafe) { %orig; return; }
    if (gInternal || !WWIsMain(vcs)) { %orig; return; }
    gOrig = [vcs copy]; gTBC = self;
    %orig;
    WWApply(self);
}
- (void)viewDidAppear:(BOOL)a {
    if (gSafe) { %orig; return; }
    %orig;
    if (!gOrig && WWIsMain(self.viewControllers)) { gOrig = [self.viewControllers copy]; gTBC = self; WWApply(self); }
    if (self == gTBC && ![objc_getAssociatedObject(self, "wwtbLP") boolValue]) {
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(wwtb_manage:)];
        lp.minimumPressDuration = 0.8;
        [self.tabBar addGestureRecognizer:lp];
        objc_setAssociatedObject(self, "wwtbLP", @YES, OBJC_ASSOCIATION_RETAIN);
        // preload 审批 as soon as the main screen exists (the splash screen has no tabs to work with yet); retry while WeCom is still busy
        static BOOL kicked = NO;
        if (kicked) {} else if ((kicked = YES) && !WWEngineWarm()) {   // engine warm-up off/unavailable: old timing
            double pd = [WWDefs() objectForKey:@"WWTB_preDelay"] ? [WWDefs() doubleForKey:@"WWTB_preDelay"] : 1.0;   // user picks it in the long-press menu (default 1 s)
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(pd * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ WWEarlyPreload(0); });
        }
    }
}
%new
- (void)wwtb_manage:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || self.presentedViewController) return;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"底栏管理" message:@"点一项切换显示/隐藏（最多 5 个，多了会出现“更多”）" preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *hidden = WWHidden(), *on = WWShortcutsOn();
    for (UIViewController *vc in gOrig) {
        NSString *t = WWTitle(vc); if (!t.length) continue;
        BOOL vis = ![hidden containsObject:t];
        [ac addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@ %@", vis ? @"✓" : @"　", t] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            NSMutableArray *h = [WWHidden() mutableCopy];
            if (vis) [h addObject:t]; else [h removeObject:t];
            [WWDefs() setObject:h forKey:KEY_HIDDEN]; WWApply(self);
        }]];
    }
    for (NSString *s in kAllShortcuts) {
        BOOL vis = [on containsObject:s];
        [ac addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@ %@（快捷）", vis ? @"✓" : @"　", s] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            NSMutableArray *o = [WWShortcutsOn() mutableCopy];
            if (vis) [o removeObject:s]; else [o addObject:s];
            [WWDefs() setObject:o forKey:KEY_SC]; WWApply(self);
        }]];
    }
    BOOL showSub = [WWDefs() boolForKey:@"WWTB_showSub"];
    [ac addAction:[UIAlertAction actionWithTitle:showSub ? @"审批页隐藏「我审批的」「模板」" : @"审批页恢复「我审批的」「模板」" style:UIAlertActionStyleDefault handler:^(UIAlertAction *z) {
        BOOL nowShow = !showSub;
        [WWDefs() setBool:nowShow forKey:@"WWTB_showSub"];
        UINavigationController *n = gSCNavs[@"审批"];
        WKWebView *w = n ? WWFindWeb(n.view) : nil;
        if (w) {
            if (!nowShow) WWHideSubTabs(w);
            NSString *js = nowShow ? @"try{localStorage.setItem('__wwtbShow','1')}catch(e){};window.__wwtbShow=1;window.__wwtbRun&&window.__wwtbRun();"
                                   : @"try{localStorage.removeItem('__wwtbShow')}catch(e){};window.__wwtbShow=0;window.__wwtbRun&&window.__wwtbRun();";
            [w evaluateJavaScript:js completionHandler:nil];
        }
    }]];
    BOOL preOff = [WWDefs() boolForKey:@"WWTB_preload_bad"];
    [ac addAction:[UIAlertAction actionWithTitle:preOff ? @"审批后台预加载：已关闭（点此打开）" : @"审批后台预加载：已打开（点此关闭）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *z) {
        [WWDefs() setBool:!preOff forKey:@"WWTB_preload_bad"]; [WWDefs() setBool:NO forKey:@"WWTB_preload_trying"]; [WWDefs() setBool:NO forKey:@"WWTB_unghost_trying"]; [WWDefs() synchronize];
    }]];
    double curPD = [WWDefs() objectForKey:@"WWTB_preDelay"] ? [WWDefs() doubleForKey:@"WWTB_preDelay"] : 1.0;
    [ac addAction:[UIAlertAction actionWithTitle:([WWDefs() boolForKey:@"WWTB_rtwarm_bad"] ? [NSString stringWithFormat:@"预加载时机：启动后 %g 秒（点此修改）", curPD] : @"预加载时机：跟随引擎预热（约 1.5 秒）") style:UIAlertActionStyleDefault handler:^(UIAlertAction *z) {
        UIAlertController *dc = [UIAlertController alertControllerWithTitle:@"启动后几秒开始预加载审批" message:@"太早可能加载出空白页，太晚第一次点开要等。下次启动生效。" preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSNumber *sec in @[@0, @0.5, @1, @1.5, @2, @3, @4, @6]) {
            double v = sec.doubleValue;
            [dc addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@%@", v == 0 ? @"0 秒（主界面一出现就开始）" : [NSString stringWithFormat:@"%g 秒", v], fabs(v - curPD) < 0.01 ? @" ✓" : @""] style:UIAlertActionStyleDefault handler:^(UIAlertAction *y) { [WWDefs() setDouble:v forKey:@"WWTB_preDelay"]; [WWDefs() synchronize]; }]];
        }
        [dc addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        dc.popoverPresentationController.sourceView = self.tabBar; dc.popoverPresentationController.sourceRect = self.tabBar.bounds;
        [self presentViewController:dc animated:YES completion:nil];
    }]];
    BOOL rtOff = [WWDefs() boolForKey:@"WWTB_rtwarm_bad"];
    [ac addAction:[UIAlertAction actionWithTitle:rtOff ? @"小程序引擎预热：已关闭（点此打开）" : @"小程序引擎预热：已打开（点此关闭）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *z) { [WWDefs() setBool:!rtOff forKey:@"WWTB_rtwarm_bad"]; [WWDefs() setBool:NO forKey:@"WWTB_rtwarm_trying"]; [WWDefs() synchronize]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"复制运行记录（发给 Hark）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *z) {
        NSUserDefaults *d = WWDefs(); NSMutableString *o = [NSMutableString stringWithString:@"WWTabBar 0.1.129 运行记录\n"];
        for (NSString *k in @[@"WWTB_direct_bad", @"WWTB_direct_fails", @"WWTB_rtwarm_bad", @"WWTB_preload_bad", @"WWTB_hostFlutter_bad", @"WWTB_ownbar_bad", @"WWTB_fast_bad", @"WWTB_preDelay"]) [o appendFormat:@"%@=%@ ", [k substringFromIndex:5], [d objectForKey:k] ?: @"-"];
        [o appendFormat:@"\nWWKWeAppUtil=%d WeAppWrapper=%d launch+%.1fs\n", NSClassFromString(@"WWKWeAppUtil") != nil, NSClassFromString(@"WeAppWrapper") != nil, CFAbsoluteTimeGetCurrent() - gLaunch];
        [o appendString:[gCrumbs componentsJoinedByString:@"\n"] ?: @""];
        [UIPasteboard generalPasteboard].string = o;
        UIAlertController *done = [UIAlertController alertControllerWithTitle:@"已复制" message:@"粘贴发给 Hark 即可。" preferredStyle:UIAlertControllerStyleAlert];
        [done addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:done animated:YES completion:nil];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"路径设置（打不开时再用）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *z) {
        UIAlertController *pc = [UIAlertController alertControllerWithTitle:@"路径设置" message:@"三个快捷标签都有内置路径，不用录。只有打不开或打开错页面时才需要录制。" preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSString *s in kAllShortcuts) {
            BOOL has = [WWDefs() arrayForKey:[@"WWTB_path_" stringByAppendingString:s]].count > 0;
            [pc addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"录制「%@」打开路径%@", s, has ? @"（已录）" : @""] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                UIAlertController *tip = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"录制%@", s] message:@"底栏会临时恢复原样。像平时一样一步步点到目标页面，然后点右下角红色「完成录制」。" preferredStyle:UIAlertControllerStyleAlert];
                [tip addAction:[UIAlertAction actionWithTitle:@"开始" style:UIAlertActionStyleDefault handler:^(UIAlertAction *y) { WWRecordStart(s, self); }]];
                [tip addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
                [self presentViewController:tip animated:YES completion:nil];
            }]];
            if (has) [pc addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"清除「%@」路径", s] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [WWDefs() removeObjectForKey:[@"WWTB_path_" stringByAppendingString:s]]; [WWDefs() removeObjectForKey:[@"WWTB_dest_" stringByAppendingString:s]]; [WWDefs() removeObjectForKey:[@"WWTB_destbad_" stringByAppendingString:s]]; }]];
        }
        [pc addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        pc.popoverPresentationController.sourceView = self.tabBar;
        [self presentViewController:pc animated:YES completion:nil];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"恢复原版底栏" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [WWDefs() setObject:@[] forKey:KEY_HIDDEN]; [WWDefs() setObject:@[] forKey:KEY_SC]; WWApply(self);
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = self.tabBar;
    [self presentViewController:ac animated:YES completion:nil];
}
%end


static NSString *gRecDest;
static NSMutableArray *gRecSteps;
static UIWindow *gRecWin;
static NSString *WWStepText(UIView *v, CGPoint winPt) {
    for (UIView *p = v; p; p = p.superview) {
        if ([p isKindOfClass:[UIWindow class]]) break;
        NSString *own = WWTextOf(p);
        if (own.length && own.length <= 14 && ![p isKindOfClass:[UITableViewCell class]] && ![p isKindOfClass:[UICollectionViewCell class]]) return own;
        BOOL actionable = [p isKindOfClass:[UIControl class]] || [p isKindOfClass:[UITableViewCell class]] || [p isKindOfClass:[UICollectionViewCell class]] || p.gestureRecognizers.count;
        if (actionable) {
            NSMutableArray *ls = [NSMutableArray array], *ts = [NSMutableArray array];
            WWCollectD(p, ls, ts, 0);
            NSString *best = nil; CGFloat bd = CGFLOAT_MAX;
            for (NSUInteger k = 0; k < ts.count; k++) {
                NSString *t = ts[k]; if (!t.length || t.length > 14) continue;
                UIView *lv = ls[k]; CGRect r = [lv convertRect:lv.bounds toView:nil];
                if (CGRectContainsPoint(CGRectInset(r, -6, -6), winPt)) return t;
                CGFloat dy = fabs(CGRectGetMidY(r) - winPt.y), dx = fabs(CGRectGetMidX(r) - winPt.x);
                CGFloat d = dy * 3 + dx;   // same row matters most
                if (d < bd) { bd = d; best = t; }
            }
            if (best && bd < 160) return best;
        }
    }
    return nil;
}
static void WWRecordFinish(void);
static void WWRecordStart(NSString *name, UITabBarController *tbc) {
    gRecTarget = name; gRecSteps = [NSMutableArray array]; gRecDest = nil;
    if (gOrig.count) [gRecSteps addObject:[@"tab:" stringByAppendingString:WWTitle(gOrig.firstObject)]];
    gInternal = YES; [tbc setViewControllers:gOrig animated:NO]; tbc.selectedIndex = 0; gInternal = NO;
    UIWindowScene *sc = tbc.view.window.windowScene;
    gRecWin = [[UIWindow alloc] initWithWindowScene:sc];
    CGRect b = [UIScreen mainScreen].bounds;
    gRecWin.frame = CGRectMake(b.size.width - 150, b.size.height - 190, 140, 44);
    gRecWin.windowLevel = UIWindowLevelAlert + 1;
    UIButton *bt = [UIButton buttonWithType:UIButtonTypeSystem];
    bt.frame = gRecWin.bounds; bt.backgroundColor = [UIColor systemRedColor]; bt.layer.cornerRadius = 22; bt.clipsToBounds = YES;
    [bt setTitle:[NSString stringWithFormat:@"● 完成录制%@", name] forState:UIControlStateNormal];
    [bt setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    bt.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    [bt addAction:[UIAction actionWithHandler:^(UIAction *a) { WWRecordFinish(); }] forControlEvents:UIControlEventTouchUpInside];
    UIViewController *rv = [UIViewController new]; rv.view.backgroundColor = [UIColor clearColor];
    gRecWin.rootViewController = rv; [rv.view addSubview:bt];
    gRecWin.hidden = NO;
}
static void WWRecordFinish(void) {
    NSString *name = gRecTarget; NSArray *steps = [gRecSteps copy];
    gRecTarget = nil; gRecWin.hidden = YES; gRecWin = nil;
    [WWDefs() removeObjectForKey:[@"WWTB_destbad_" stringByAppendingString:name]];
    if (steps.count > 1) [WWDefs() setObject:steps forKey:[@"WWTB_path_" stringByAppendingString:name]];
    if (gRecDest.length) [WWDefs() setObject:gRecDest forKey:[@"WWTB_dest_" stringByAppendingString:name]]; else [WWDefs() removeObjectForKey:[@"WWTB_dest_" stringByAppendingString:name]];
    WWLog(@"rec dest %@", gRecDest);
    UITabBarController *tbc = gTBC;
    UIViewController *rootv = tbc.view.window.rootViewController;
    if (rootv.presentedViewController) [rootv dismissViewControllerAnimated:NO completion:nil];
    for (UIViewController *vc in gOrig) if ([vc isKindOfClass:[UINavigationController class]]) [(UINavigationController *)vc popToRootViewControllerAnimated:NO];
    WWApply(tbc);
    NSString *msg = steps.count > 1 ? [NSString stringWithFormat:@"已记住：%@\n目标页：%@\n以后点底栏「%@」会按这个路径直接打开。", [[steps valueForKey:@"description"] componentsJoinedByString:@" → "], gRecDest ?: @"-", name] : @"没录到任何点击。";
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"录制完成" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [tbc.view.window.rootViewController presentViewController:ac animated:YES completion:nil];
}
%hook UIApplication
- (void)sendEvent:(UIEvent *)e {
    if (gSafe) { %orig; return; }
    if (gRecTarget && e.type == UIEventTypeTouches) {
        for (UITouch *t in e.allTouches) {
            if (t.phase != UITouchPhaseEnded || t.tapCount < 1 || t.window == gRecWin) continue;
            UIView *v = t.view; NSString *step = nil;
            UITabBar *bar = nil; for (UIView *p = v; p; p = p.superview) if ([p isKindOfClass:[UITabBar class]]) { bar = (UITabBar *)p; break; }
            if (bar) {
                CGPoint pt = [t locationInView:bar];
                NSMutableArray *btns = [NSMutableArray array];
                for (UIView *sv in bar.subviews) if ([sv isKindOfClass:[UIControl class]]) [btns addObject:sv];
                [btns sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) { return [@(a.frame.origin.x) compare:@(b.frame.origin.x)]; }];
                for (NSUInteger k = 0; k < btns.count; k++) if (CGRectContainsPoint([btns[k] frame], pt) && k < bar.items.count) step = [@"tab:" stringByAppendingString:bar.items[k].title ?: WWTitle(gOrig[k])];
                if ([step isEqualToString:@"tab:"] && btns.count == gOrig.count) for (NSUInteger k = 0; k < btns.count; k++) if (CGRectContainsPoint([btns[k] frame], pt)) step = [@"tab:" stringByAppendingString:WWTitle(gOrig[k])];
            } else {
                CGPoint wp = [t locationInView:nil];
                NSString *tx = WWStepText(v, wp);
                BOOL under = NO;
                if (tx.length) {
                    NSMutableArray *ls = [NSMutableArray array], *ts = [NSMutableArray array];
                    UIView *scope = v; for (int k = 0; k < 4 && scope.superview && ![scope.superview isKindOfClass:[UIWindow class]]; k++) scope = scope.superview;
                    WWCollectD(scope, ls, ts, 0);
                    for (NSUInteger k = 0; k < ts.count; k++) if ([ts[k] isEqualToString:tx]) { UIView *lv = ls[k]; if (CGRectContainsPoint(CGRectInset([lv convertRect:lv.bounds toView:nil], -8, -8), wp)) under = YES; }
                }
                if (tx.length && under) step = [@"text:" stringByAppendingString:tx];
                else {
                    UIView *act = v;
                    for (UIView *q = v; q && ![q isKindOfClass:[UIWindow class]]; q = q.superview) if ([q isKindOfClass:[UIControl class]] || [q isKindOfClass:[UITableViewCell class]] || [q isKindOfClass:[UICollectionViewCell class]] || q.gestureRecognizers.count) { act = q; break; }
                    step = [NSString stringWithFormat:@"pt:%@@%.0f,%.0f", NSStringFromClass([act class]), wp.x, wp.y];
                }
            }
            if (step && ![step isEqualToString:gRecSteps.lastObject]) { [gRecSteps addObject:step]; WWLog(@"rec %@ anc %@", step, WWAncestry(v)); WWDone(); }
        }
    }
    %orig;
}
%end

%hook UIViewController
- (void)dismissViewControllerAnimated:(BOOL)a completion:(void (^)(void))c {
    if (gSafe) { %orig; return; }
    UIViewController *pres = self.presentingViewController ?: self;
    if ([pres isKindOfClass:[UINavigationController class]]) pres = ((UINavigationController *)pres).viewControllers.firstObject;
    if ([self.presentingViewController isKindOfClass:[WWShortcutVC class]] || [pres isKindOfClass:[WWShortcutVC class]] || [self.presentedViewController.presentingViewController isKindOfClass:[WWShortcutVC class]]) {
        NSUInteger idx = gTBC.selectedIndex;
        WWLog(@"our page dismiss, keep tab %lu", (unsigned long)idx);
        %orig(a, ^{
            if (c) c();
            for (double t = 0.05; t < 0.8; t += 0.25) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (gTBC.selectedIndex != idx) { gInternal = YES; gTBC.selectedIndex = idx; gInternal = NO; } });
        });
        return;
    }
    if (!self.presentedViewController) {
        for (UIViewController *p = self; p; p = p.parentViewController) {
            if ([p isKindOfClass:[WWShortcutVC class]]) {
                WWShortcutVC *o = (WWShortcutVC *)p;
                if (o.embedded) {
                    // a page living in the tab never closes itself; "back/close" just returns it to its first screen
                    WWLog(@"embedded dismiss -> keep");
                    if ([o.embedded isKindOfClass:[UINavigationController class]] && ((UINavigationController *)o.embedded).viewControllers.count > 1) [(UINavigationController *)o.embedded popToRootViewControllerAnimated:YES];
                    if (c) c();
                    return;
                }
                break;
            }
        }
    }
    %orig;
}
- (void)presentViewController:(UIViewController *)vc animated:(BOOL)a completion:(void (^)(void))c {
    if (gSafe) { %orig; return; }
    if (gRecTarget && ![vc isKindOfClass:[UIAlertController class]]) { UIViewController *tv = [vc isKindOfClass:[UINavigationController class]] ? ((UINavigationController *)vc).topViewController : vc; gRecDest = [@"P:" stringByAppendingString:NSStringFromClass([tv class])]; WWLog(@"rec present %@", gRecDest); }
    WWShortcutVC *p = gPending;
    if (p && (self == p || self == p.navigationController) && [vc isKindOfClass:[UINavigationController class]] && !gRecTarget
        && ([NSStringFromClass([vc class]) hasPrefix:@"WA"] || [NSStringFromClass([((UINavigationController *)vc).topViewController class]) hasPrefix:@"WA"])) {
        // 审批 opened from inside our tab presents itself full-screen over the tab bar: host it in the tab instead
        WWLog(@"own present -> host %@", NSStringFromClass([vc class]));
        p.hostTried = NO;
        [p capturePresentedNav:(UINavigationController *)vc animated:a completion:c]; return;
    }
    if (p && self != p && !(p.steps && p.captured) && ![vc isKindOfClass:[UIAlertController class]]) {
        UINavigationController *wrap = [vc isKindOfClass:[UINavigationController class]] ? (UINavigationController *)vc : nil;
        if (wrap) { [p capturePresentedNav:wrap animated:a completion:c]; return; }
        [p capturePresentedNav:(UINavigationController *)vc animated:a completion:c]; return;
    }
    if (!p && !gRecTarget && gTBC) {
        WWShortcutVC *sv = nil;
        if ([gTBC.selectedViewController isKindOfClass:[UINavigationController class]]) sv = (WWShortcutVC *)((UINavigationController *)gTBC.selectedViewController).viewControllers.firstObject;
        if (gLateSV && CFAbsoluteTimeGetCurrent() < gLateUntil) sv = gLateSV;
        if (sv && [sv isKindOfClass:NSClassFromString(@"WWShortcutVC")] && sv.navigationController && gTBC.selectedViewController != sv.navigationController) {
            UIViewController *tv0 = [vc isKindOfClass:[UINavigationController class]] ? ((UINavigationController *)vc).topViewController : vc;
            if ([NSStringFromClass([vc class]) hasPrefix:@"WA"] || [NSStringFromClass([tv0 class]) hasPrefix:@"WA"]) { WWLog(@"late present: back to tab"); gTBC.selectedViewController = sv.navigationController; }
        }
        UIViewController *tv = [vc isKindOfClass:[UINavigationController class]] ? ((UINavigationController *)vc).topViewController : vc;
        if ([sv isKindOfClass:NSClassFromString(@"WWShortcutVC")] && !sv.embedded && !sv.presentedViewController && [vc isKindOfClass:[UINavigationController class]]
            && ([NSStringFromClass([vc class]) hasPrefix:@"WA"] || [NSStringFromClass([tv class]) hasPrefix:@"WA"])) {
            WWLog(@"late present -> host %@", NSStringFromClass([vc class]));
            sv.hostTried = NO;
            [sv capturePresentedNav:(UINavigationController *)vc animated:a completion:c]; return;
        }
    }
    %orig;
}
%end
%hook UITabBarController
- (void)setSelectedViewController:(UIViewController *)vc { if (!gSafe && vc) { WWUnghost(vc); if (vc != gSCNavs[@"微盘"]) [WWDefs() setBool:NO forKey:@"WWTB_hostFlutter_trying"]; } %orig; }   // a crash after leaving 微盘 is not Flutter hosting's fault
- (void)setSelectedIndex:(NSUInteger)i { if (!gSafe && i < self.viewControllers.count) { WWUnghost(self.viewControllers[i]); if (self.viewControllers[i] != gSCNavs[@"微盘"]) [WWDefs() setBool:NO forKey:@"WWTB_hostFlutter_trying"]; } %orig; }
%end
%hook UITabBar
- (void)setHidden:(BOOL)h {
    if (!gSafe && h && self == gTBC.tabBar) {
        UIViewController *sel = gTBC.selectedViewController;
        if ([sel isKindOfClass:[UINavigationController class]] && ((UINavigationController *)sel).viewControllers.count == 1 && [((UINavigationController *)sel).viewControllers.firstObject isKindOfClass:NSClassFromString(@"WWShortcutVC")]) { WWLog(@"keep tabbar"); h = NO; }
    }
    %orig(h);
}
- (void)setSelectedItem:(UITabBarItem *)item {
    if (gSafe) { %orig; return; }
    if (item.tag == 0x5757 && gSCNavs[item.title]) WWUnghost(gSCNavs[item.title]);
    if (item.tag == 0x5757 && self.selectedItem != item) gTabSwitched = YES;
    else if (item.tag == 0x5757 && self.selectedItem == item) {
        UINavigationController *n = gSCNavs[item.title];
        WWShortcutVC *sv = (WWShortcutVC *)n.viewControllers.firstObject;
        if ([sv isKindOfClass:[WWShortcutVC class]] && n.viewControllers.count == 1 && !gTBC.view.window.rootViewController.presentedViewController) dispatch_async(dispatch_get_main_queue(), ^{ [sv reopen]; });
    }
    %orig;
}
%end
%hook UINavigationController
- (void)pushViewController:(UIViewController *)vc animated:(BOOL)a {
    if (gSafe) { %orig; return; }
    if (gRecTarget) { gRecDest = NSStringFromClass([vc class]); WWLog(@"rec push %@", gRecDest); NSString *vs = [@"vc:" stringByAppendingString:gRecDest]; if (![gRecSteps.lastObject isEqualToString:vs]) [gRecSteps addObject:vs]; }
    WWShortcutVC *p = gPending;
    if (p && !(p.steps && p.captured) && (self == p.navigationController || self == p.capTabNav) && vc != p && vc != p.capRoot) { [p capture:vc]; return; }
    // safety net: the final page arrived late (slow 审批 load) as a normal push, which hides the tab bar.
    // put it inside the tab instead, like 收藏/微盘
    WWShortcutVC *lsv = gLateSV;
    if (!gRecTarget && lsv && CFAbsoluteTimeGetCurrent() < gLateUntil && !lsv.embedded && [NSStringFromClass([vc class]) hasPrefix:@"WA"] && self != lsv.navigationController) {
        WWLog(@"late push elsewhere -> host %@ in %@", NSStringFromClass([vc class]), NSStringFromClass([self class]));
        lsv.replaying = NO; if (gPending == lsv) gPending = nil;
        if (gTBC.selectedViewController != lsv.navigationController) gTBC.selectedViewController = lsv.navigationController;
        [lsv hostPage:vc]; WWDone();
        [lsv selectSub:@"已提交" in:vc tries:0];
        return;
    }
    WWShortcutVC *sv = (WWShortcutVC *)self.viewControllers.firstObject;
    if (!gRecTarget && [sv isKindOfClass:NSClassFromString(@"WWShortcutVC")] && vc != sv && !sv.embedded && self.viewControllers.count == 1
        && (!sv.replaying || !sv.steps || sv.curStep >= (NSInteger)sv.steps.count - 1) && WWCanHost(vc)) {
        WWLog(@"late push -> host %@", NSStringFromClass([vc class]));
        sv.replaying = NO; if (gPending == sv) gPending = nil;
        [sv hostPage:vc];
        WWDone();
        if ([sv.target isEqualToString:@"审批"]) [sv selectSub:@"已提交" in:vc tries:0];
        return;
    }
    %orig;
}
%end


%ctor {
    gLaunch = CFAbsoluteTimeGetCurrent();
    %init;
    for (NSString *k in @[@"WWTB_waOpen", @"WWTB_waStack", @"WWTB_waHook_bad", @"WWTB_waHook_trying"]) [WWDefs() removeObjectForKey:k];   // diagnostics removed in 0.1.129
    if ([WWDefs() boolForKey:@"WWTB_fast_trying"]) { [WWDefs() setBool:NO forKey:@"WWTB_fast_trying"]; [WWDefs() setBool:YES forKey:@"WWTB_fast_bad"]; [WWDefs() setBool:NO forKey:@"WWTB_rtwarm_trying"]; [WWDefs() setBool:NO forKey:@"WWTB_direct_trying"]; [WWDefs() setBool:NO forKey:@"WWTB_preload_trying"]; }   // died during the faster start: back to 1.5 + 0.8, engine stays on (审批 can't open without it)
    if ([WWDefs() boolForKey:@"WWTB_direct_trying"]) { [WWDefs() setBool:NO forKey:@"WWTB_direct_trying"]; [WWDefs() setBool:YES forKey:@"WWTB_direct_bad"]; }
    if ([WWDefs() boolForKey:@"WWTB_rtwarm_trying"]) { [WWDefs() setBool:NO forKey:@"WWTB_rtwarm_trying"]; [WWDefs() setBool:YES forKey:@"WWTB_rtwarm_bad"]; }
    gPrevHandler = NSGetUncaughtExceptionHandler(); NSSetUncaughtExceptionHandler(WWUncaught);
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    BOOL preCrash = [d boolForKey:@"WWTB_preload_trying"];   // set while preloading, cleared on normal exit/background: still set = it died during preload
    if (preCrash) { [d setBool:NO forKey:@"WWTB_preload_trying"]; [d setBool:YES forKey:@"WWTB_preload_bad"]; [d synchronize]; }
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil usingBlock:^(NSNotification *x) { [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"WWTB_preload_trying"]; [[NSUserDefaults standardUserDefaults] setBool:NO forKey:@"WWTB_rtwarm_trying"]; }];
    if ([d boolForKey:@"WWTB_unghost_trying"]) { [d setBool:NO forKey:@"WWTB_unghost_trying"]; [d setBool:YES forKey:@"WWTB_preload_bad"]; preCrash = YES; }
    if ([d boolForKey:@"WWTB_ownbar_trying"]) { [d setBool:NO forKey:@"WWTB_ownbar_trying"]; [d setBool:YES forKey:@"WWTB_ownbar_bad"]; }
    if ([d boolForKey:@"WWTB_hostFlutter_trying"]) { [d setBool:NO forKey:@"WWTB_hostFlutter_trying"]; if ([d boolForKey:@"WWTB_busy"]) [d setBool:YES forKey:@"WWTB_hostFlutter_bad"]; }
    NSInteger early = [d integerForKey:@"WWTB_early"];
    if (early >= 2) { gSafe = YES; [d setInteger:0 forKey:@"WWTB_early"]; [d synchronize]; NSLog(@"WWTabBar safe mode"); kAllShortcuts = @[@"审批", @"收藏", @"微盘"]; return; }
    [d setInteger:early + 1 forKey:@"WWTB_early"]; [d synchronize];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [d setInteger:0 forKey:@"WWTB_early"]; });
    if ([d boolForKey:@"WWTB_busy"] || preCrash) {
        NSString *log = [[d arrayForKey:@"WWTB_crumbs"] componentsJoinedByString:@"\n"];
        [d setBool:NO forKey:@"WWTB_busy"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"WWTabBar 0.1.129 上次闪退前:\n%@", log];
            UIViewController *top = gTBC; while (top.presentedViewController) top = top.presentedViewController;
            if (!top) return;
            UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"底栏插件" message:preCrash ? @"上次闪退发生在审批后台预加载时，预加载已自动关闭，可长按底栏重新打开。记录已复制，粘贴发给 Hark 即可。" : @"上次闪退的记录已复制，粘贴发给 Hark 即可。" preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
            [top presentViewController:ac animated:YES completion:nil];
        });
    } kAllShortcuts = @[@"审批", @"收藏", @"微盘"]; }
