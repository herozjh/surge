// ABCShield (nyyh) — 农行 RootHide 越狱屏蔽 tweak
// 用 theos/Logos 编译，正确产出 arm64e dylib + __mod_init_func + 签名
// 功能：
//   1. 9 项 SecureUtilityPlus 检测包装函数 patch 为 mov w0,#0; ret（MSHookMemory）
//   2. IsJailBreak 类方法返回 NO
//   3. UILabel setText/setAttributedText 拦截"越狱设备"弹窗并隐藏
//   4. presentViewController 拦截越狱弹窗

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <substrate.h>
#import <objc/runtime.h>
#import <mach-o/dyld.h>
#import <string.h>

// 精确关键词：弹窗原文"…不支持在越狱设备上使用…"，命中"越狱设备"（连续子串）
static BOOL containsJB(id str) {
    if (!str) return NO;
    static NSArray *kws = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        kws = @[@"越狱设备", @"已越狱", @"被越狱的风险", @"设备越狱", @"越狱"];
    });
    for (NSString *kw in kws) {
        if ([str rangeOfString:kw].location != NSNotFound) return YES;
    }
    return NO;
}

// 找到 label 所属的 UIViewController 或弹窗容器并关闭/隐藏
static void neutralizeJBLabel(UIView *label) {
    // 沿 nextResponder 找 UIViewController
    UIResponder *r = label;
    while (r) {
        if ([r isKindOfClass:[UIViewController class]]) {
            [(UIViewController *)r dismissViewControllerAnimated:NO completion:nil];
            return;
        }
        r = [r nextResponder];
    }
    // 否则隐藏整条 superview 链（到 UIWindow 为止）
    UIView *v = [label superview];
    for (int i = 0; i < 12 && v; i++) {
        v.alpha = 0;
        v.userInteractionEnabled = NO;
        UIView *nv = [v superview];
        if ([nv isKindOfClass:[UIWindow class]]) break;
        v = nv;
    }
}

%hook UILabel
- (void)setText:(NSString *)text {
    if (containsJB(text)) {
        neutralizeJBLabel(self);
        %orig(@"");
        return;
    }
    %orig(text);
}
- (void)setAttributedText:(NSAttributedString *)attributedText {
    if (containsJB(attributedText.string)) {
        neutralizeJBLabel(self);
        %orig(nil);
        return;
    }
    %orig(attributedText);
}
%end

%hook UIViewController
- (void)presentViewController:(UIViewController *)viewControllerToPresent animated:(BOOL)flag completion:(void (^)(void))completion {
    // UIAlertController 才有 title/message；普通 VC 的 title 也可检查
    NSString *title = nil, *message = nil;
    if ([viewControllerToPresent respondsToSelector:@selector(title)])
        title = viewControllerToPresent.title;
    if ([viewControllerToPresent respondsToSelector:@selector(message)])
        message = [viewControllerToPresent performSelector:@selector(message)];
    if (containsJB(title) || containsJB(message)) {
        return; // 不弹出越狱提示
    }
    %orig;
}
%end

// IsJailBreak 类方法返回 NO
static BOOL retNO() { return NO; }

%ctor {
    // 1. IsJailBreak 类方法 Hook
    Class c = objc_getClass("IsJailBreak");
    Class mc = object_getClass(c);
    if (mc) {
        MSHookMessageEx(mc, @selector(checkIsJailBreak), (IMP)&retNO, NULL);
        MSHookMessageEx(mc, @selector(isJailBreak), (IMP)&retNO, NULL);
        MSHookMessageEx(mc, @selector(checkInject), (IMP)&retNO, NULL);
        MSHookMessageEx(mc, @selector(checkDylibs), (IMP)&retNO, NULL);
        MSHookMessageEx(mc, @selector(checkCydia), (IMP)&retNO, NULL);
    }

    // 2. 9 项 SecureUtilityPlus 检测包装函数 patch（按镜像内偏移，运行期按 slide 计算）
    uintptr_t slide = 0;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *nm = _dyld_get_image_name(i);
        if (nm) {
            const char *base = nm;
            for (const char *p = nm; *p; p++) if (*p == '/') base = p + 1;
            if (strcmp(base, "MbapMPaaS") == 0) {
                slide = (uintptr_t)_dyld_get_image_vmaddr_slide(i);
                break;
            }
        }
    }
    if (slide) {
        static const uint32_t offs[] = {
            0x512f724, 0x512f750, 0x512f77c, 0x512f7a8, 0x512f7d4,
            0x512f800, 0x512f82c, 0x512f860, 0x512f88c
        };
        uint32_t patch[2] = { 0x52800000, 0xd65f03c0 }; // mov w0,#0 ; ret
        for (int i = 0; i < 9; i++) {
            volatile uint32_t *addr = (volatile uint32_t *)(slide + offs[i]);
            if (addr[0] == 0xa9be4ff4 && addr[1] == 0xa9017bfd) {
                MSHookMemory((void *)addr, patch, sizeof(patch));
            }
        }
    }
}
