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
#import <mach-o/loader.h>
#import <mach/vm_prot.h>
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
    //    注意：offs 是针对某一版 MbapMPaaS 的硬编码偏移。换版本后偏移越界，
    //    直接解引用会 EXC_BAD_ACCESS 闪退，所以这里严格限制在该镜像的可执行
    //    段范围内，越界就跳过，绝不读未映射内存。
    uintptr_t slide = 0;
    const struct mach_header_64 *hdr = NULL;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        const char *nm = _dyld_get_image_name(i);
        if (nm) {
            const char *base = nm;
            for (const char *p = nm; *p; p++) if (*p == '/') base = p + 1;
            if (strcmp(base, "MbapMPaaS") == 0) {
                slide = (uintptr_t)_dyld_get_image_vmaddr_slide(i);
                hdr  = (const struct mach_header_64 *)_dyld_get_image_header(i);
                break;
            }
        }
    }
    if (hdr) {
        // 求该镜像所有「可执行段」的运行期地址范围
        uintptr_t execLo = 0, execHi = 0;
        const uint8_t *cmd = (const uint8_t *)hdr + sizeof(struct mach_header_64);
        for (uint32_t c = 0; c < hdr->ncmds; c++) {
            const struct load_command *lc = (const struct load_command *)cmd;
            if (lc->cmd == LC_SEGMENT_64) {
                const struct segment_command_64 *sg = (const struct segment_command_64 *)cmd;
                if (sg->initprot & VM_PROT_EXECUTE) {
                    uintptr_t lo = slide + (uintptr_t)sg->vmaddr;
                    uintptr_t hi = lo + (uintptr_t)sg->vmsize;
                    if (execLo == 0 || lo < execLo) execLo = lo;
                    if (hi > execHi) execHi = hi;
                }
            }
            cmd += lc->cmdsize;
        }

        static const uint32_t offs[] = {
            0x512f724, 0x512f750, 0x512f77c, 0x512f7a8, 0x512f7d4,
            0x512f800, 0x512f82c, 0x512f860, 0x512f88c
        };
        uint32_t patch[2] = { 0x52800000, 0xd65f03c0 }; // mov w0,#0 ; ret
        for (int i = 0; i < 9; i++) {
            uintptr_t a = slide + offs[i];
            // 必须整条 8 字节都落在可执行段内，否则跳过（防越界崩溃）
            if (a < execLo || a + sizeof(patch) > execHi) continue;
            volatile uint32_t *addr = (volatile uint32_t *)a;
            if (addr[0] == 0xa9be4ff4 && addr[1] == 0xa9017bfd) {
                MSHookMemory((void *)addr, patch, sizeof(patch));
            }
        }
    }
}
