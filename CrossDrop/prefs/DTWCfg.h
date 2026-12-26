// CrossDrop 设置的打包：设置页和 SpringBoard 用它把开关/时间/顺序压进两个系统通知状态，沙盒里的 App 读得到
#include <notify.h>
#define DTW_CFG_NOTIFY "com.hark.dragtowechat.cfg"
#define DTW_ORDER_NOTIFY "com.hark.dragtowechat.order"
#define DTW_OFF_NOTIFY "com.hark.dragtowechat.off"
static inline NSArray *DTWCfgDockKeys(void) { // 顺序须与 DTWAllDock 一致
    return @[@"dock_com.tencent.xin", @"dock_com.tencent.ww", @"dock__wwfav", @"dock__wwdisk", @"dock_com.tencent.mqq",
             @"dock_com.apple.DocumentsApp", @"dock_com.tigisoftware.Filza", @"dock_com.apple.mobilenotes", @"dock_com.apple.mobileslideshow", @"dock_com.apple.MobileSMS", @"dock_org.coolstar.SileoStore"];
}
static inline NSArray *DTWCfgSrcBundles(void) {
    return @[@"com.apple.mobileslideshow", @"com.apple.mobilenotes", @"com.apple.mobilesafari", @"com.apple.DocumentsApp",
             @"com.tencent.xin", @"com.tencent.ww", @"com.tencent.mqq", @"com.apple.MobileSMS", @"com.tigisoftware.Filza", @"__wwfav"];
}
static inline int DTWCfgSrcBit(NSUInteger i) { return i < 7 ? (int)(1 + i) : (int)(25 + (i - 7)); // 第 8 个起放在 25 位以后
}
static inline BOOL DTWCfgIsOff(id v) { return v && [v respondsToSelector:@selector(boolValue)] && ![v boolValue]; }
static inline uint64_t DTWCfgTenths(id v, double def) {
    double d = (v && [v respondsToSelector:@selector(doubleValue)]) ? [v doubleValue] : def;
    long t = lround(d * 10); if (t < 1) t = 1; if (t > 255) t = 255; return (uint64_t)t;
}
// get(key) 返回设置里的值（没设过返回 nil）
static inline void DTWCfgPush(id (^get)(NSString *key)) {
    uint64_t off = 0, cfg = 0, order = 0;
    NSArray *dk = DTWCfgDockKeys(), *sb = DTWCfgSrcBundles();
    for (NSUInteger i = 0; i < dk.count; i++) {
        if (DTWCfgIsOff(get(dk[i]))) off |= 1ULL << i;
        id p = get([@"pos_" stringByAppendingString:dk[i]]);
        uint64_t pv = p ? (uint64_t)MAX(0, MIN(15, [p intValue])) : 0;
        order |= pv << (4 * i);
    }
    if (DTWCfgIsOff(get(@"enabled"))) cfg |= 1;
    for (NSUInteger i = 0; i < sb.count; i++) if (DTWCfgIsOff(get([@"src_" stringByAppendingString:sb[i]]))) cfg |= 1ULL << DTWCfgSrcBit(i);
    cfg |= DTWCfgTenths(get(@"hover_open"), 0.7) << 8;
    cfg |= DTWCfgTenths(get(@"hover_dock"), 0.4) << 16;
    if (DTWCfgIsOff(get(@"haptic"))) cfg |= 1ULL << 24;
    cfg |= DTWCfgTenths(get(@"scroll_speed"), 1.0) << 40; // 边缘自动滚动速度倍数×10
    if (DTWCfgIsOff(get(@"scroll"))) cfg |= 1ULL << 48;
    cfg |= 1ULL << 63; // 标记：已写过
    const char *names[3] = {DTW_OFF_NOTIFY, DTW_CFG_NOTIFY, DTW_ORDER_NOTIFY}; uint64_t vals[3] = {off, cfg, order};
    for (int i = 0; i < 3; i++) { int tok = 0; if (notify_register_check(names[i], &tok) == NOTIFY_STATUS_OK) { notify_set_state(tok, vals[i]); notify_cancel(tok); } }
}
static inline uint64_t DTWCfgGet(const char *name) {
    int tok = 0; uint64_t v = 0;
    if (notify_register_check(name, &tok) == NOTIFY_STATUS_OK) { notify_get_state(tok, &v); notify_cancel(tok); }
    return v;
}
