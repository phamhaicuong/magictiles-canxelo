// canxele_loader.mm — Magic Tiles 3 iOS Native Auto-Perfect Bot + CanxeloHost (Non-JB, No-JIT)
// Reads 4 piano lanes directly from CAMetalLayer drawable texture (60-120fps) and injects
// native multi-touch events into UnityView for short tiles, long tiles, and simultaneous chords.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <mach/mach.h>
#import <mach-o/dyld.h>
#import <stdint.h>
#import <stdlib.h>
#import <string.h>

// ============================================================================
// Synthetic UITouch subclass for UnityView multi-touch injection (zero private ivars)
// ============================================================================
@interface CanxeloTouch : UITouch
@property (nonatomic, assign) CGPoint cxLocation;
@property (nonatomic, assign) CGPoint cxPrevLocation;
@property (nonatomic, assign) UITouchPhase cxPhase;
@property (nonatomic, assign) NSUInteger cxTapCount;
@property (nonatomic, assign) NSTimeInterval cxTimestamp;
@property (nonatomic, weak)   UIView *cxView;
@property (nonatomic, weak)   UIWindow *cxWindow;
@end

@implementation CanxeloTouch
- (CGPoint)locationInView:(UIView *)view {
    if (!view || !self.cxWindow) return self.cxLocation;
    return [self.cxWindow convertPoint:self.cxLocation toView:view];
}
- (CGPoint)previousLocationInView:(UIView *)view {
    if (!view || !self.cxWindow) return self.cxPrevLocation;
    return [self.cxWindow convertPoint:self.cxPrevLocation toView:view];
}
- (CGPoint)preciseLocationInView:(UIView *)view {
    return [self locationInView:view];
}
- (CGPoint)precisePreviousLocationInView:(UIView *)view {
    return [self previousLocationInView:view];
}
- (UITouchPhase)phase { return self.cxPhase; }
- (NSUInteger)tapCount { return self.cxTapCount; }
- (NSTimeInterval)timestamp { return self.cxTimestamp; }
- (UIView *)view { return self.cxView; }
- (UIWindow *)window { return self.cxWindow; }
- (UITouchType)type { return UITouchTypeDirect; }
- (CGFloat)majorRadius { return 20.0; }
- (CGFloat)majorRadiusTolerance { return 5.0; }
- (CGFloat)force { return 0.0; }
- (CGFloat)maximumPossibleForce { return 0.0; }
@end

// ============================================================================
// Global bot config & runtime state
// ============================================================================
static BOOL      gBotEnabled       = NO;
static BOOL      gOverlayEnabled   = YES;
static BOOL      gTouchLogEnabled  = NO;
static double    gHitYRatio        = 0.68;   // Vertical scanline position (0.0 top .. 1.0 bottom)
static int       gDarkThresh       = 88;     // Luma < gDarkThresh => tile detected
static int       gReleaseThresh    = 115;    // Luma > gReleaseThresh => tile ended
static int       gHumanDelayMs     = 0;      // Optional humanizer jitter/delay (0 = instant)
static BOOL      gInvertRelease    = NO;     // Optional tune

static int       gLaneLuma[4]      = {255, 255, 255, 255};
static uint8_t   gLaneRGB[4][3]    = {{0}};
static BOOL      gLaneActive[4]    = {NO, NO, NO, NO};
static int       gLaneBrightCnt[4] = {0, 0, 0, 0};
static double    gLaneDownTime[4]  = {0, 0, 0, 0};
static double    gLaneUpTime[4]    = {0, 0, 0, 0};
static uint64_t  gTapCountTotal    = 0;
static uint64_t  gFrameCount       = 0;
static BOOL      gMetalReadable    = NO;
static NSUInteger gMetalPixFmt     = 0;
static NSUInteger gMetalW          = 0;
static NSUInteger gMetalH          = 0;
static NSUInteger gMetalStorage    = 0;

static __weak UIView *gGameTouchView = nil;
static __weak CAMetalLayer *gGameMetalLayer = nil;
static id<CAMetalDrawable> gPrevDrawable = nil;
static CanxeloTouch *gLaneTouches[4] = {nil, nil, nil, nil};

static IMP gOrigNextDrawable = NULL;
static IMP gOrigSendEvent    = NULL;

@interface CanxeloHost : NSObject <WKScriptMessageHandler>
+ (instancetype)sharedHost;
- (void)start;
- (void)appendLog:(NSString *)line;
- (void)onMetalFrameTexture:(id<MTLTexture>)tex;
- (void)observeTouchEvent:(UIEvent *)event;
@end

// ============================================================================
// Swizzled -[CAMetalLayer nextDrawable]
// ============================================================================
static id<CAMetalDrawable> canxelo_nextDrawable(CAMetalLayer *self, SEL _cmd) {
    // Allow CPU readback on Apple Silicon unified memory
    if (self.framebufferOnly) {
        self.framebufferOnly = NO;
    }
    if (gGameMetalLayer == nil && self.bounds.size.width >= 200 && self.bounds.size.height >= 300) {
        gGameMetalLayer = self;
    }

    // Read previous completed frame before acquiring next drawable
    if (self == gGameMetalLayer && gPrevDrawable != nil) {
        id<MTLTexture> tex = gPrevDrawable.texture;
        if (tex) {
            [[CanxeloHost sharedHost] onMetalFrameTexture:tex];
        }
    }

    id<CAMetalDrawable> drawable = nil;
    if (gOrigNextDrawable) {
        drawable = ((id<CAMetalDrawable> (*)(id, SEL))gOrigNextDrawable)(self, _cmd);
    }
    if (self == gGameMetalLayer && drawable) {
        gPrevDrawable = drawable;
    }
    return drawable;
}

// ============================================================================
// Swizzled -[UIApplication sendEvent:] (auto-discovers real UnityView + logs touches)
// ============================================================================
static void canxelo_sendEvent(id self, SEL _cmd, UIEvent *event) {
    if (event && event.type == UIEventTypeTouches) {
        [[CanxeloHost sharedHost] observeTouchEvent:event];
    }
    if (gOrigSendEvent) {
        ((void (*)(id, SEL, UIEvent *))gOrigSendEvent)(self, _cmd, event);
    }
}

// ============================================================================
// Default menu.html (auto-saved to Documents/canxelo/menu.html, editable via 3105)
// ============================================================================
static NSString *default_menu_html(void) {
    return @""
    "<!doctype html><html><head><meta charset='utf-8'>"
    "<meta name='viewport' content='width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no'>"
    "<style>"
    "*{box-sizing:border-box;font-family:-apple-system,BlinkMacSystemFont,sans-serif;}"
    "body{margin:0;padding:10px;background:rgba(12,15,24,0.93);color:#e8eefc;font-size:12px;}"
    "h3{margin:0 0 8px 0;font-size:14px;color:#38bdf8;display:flex;justify-content:space-between;align-items:center;}"
    ".row{display:flex;gap:6px;margin-bottom:6px;}"
    "button{flex:1;background:#1e293b;color:#f8fafc;border:1px solid #334155;border-radius:8px;padding:8px 6px;font-size:12px;font-weight:700;}"
    "button.on{background:#10b981;color:#03150e;border-color:#34d399;}"
    "button.off{background:#7f1d1d;color:#fecaca;border-color:#ef4444;}"
    ".card{background:#0f172a;border:1px solid #1e293b;border-radius:8px;padding:7px;margin-bottom:6px;}"
    ".sl{display:flex;justify-content:space-between;align-items:center;margin:4px 0;font-size:11px;}"
    "input[type=range]{width:56%;}"
    ".lanes{display:grid;grid-template-columns:repeat(4,1fr);gap:4px;margin-top:4px;}"
    ".lane{height:30px;border-radius:6px;display:flex;align-items:center;justify-content:center;font-weight:700;font-size:11px;border:2px solid #334155;color:#fff;text-shadow:0 1px 2px #000;}"
    ".lane.hit{border-color:#f43f5e;box-shadow:0 0 8px #f43f5e;}"
    "#log{background:#050810;border:1px solid #1e293b;border-radius:8px;padding:5px;height:110px;overflow:auto;white-space:pre-wrap;font-family:ui-monospace,monospace;font-size:10px;color:#94a3b8;}"
    "</style></head><body>"
    "<h3><span>Canxelo MagicTiles Bot</span><button onclick=\"send('hide')\" style='flex:0;padding:3px 10px'>X</button></h3>"
    "<div class='row'>"
    "<button id='btnBot' class='off' onclick='toggleBot()'>BOT: OFF</button>"
    "<button id='btnOv' class='on' onclick='toggleOv()'>Vach: ON</button>"
    "</div>"
    "<div class='card'>"
    "<div class='sl'><span>Vi tri vach (Hit Y): <b id='vY'>68%</b></span><input id='sY' type='range' min='35' max='88' value='68' oninput='upd()'></div>"
    "<div class='sl'><span>Nguong not toi (Luma): <b id='vD'>88</b></span><input id='sD' type='range' min='30' max='160' value='88' oninput='upd()'></div>"
    "<div class='sl'><span>Nguong nha (Release): <b id='vR'>115</b></span><input id='sR' type='range' min='50' max='200' value='115' oninput='upd()'></div>"
    "<div class='sl'><span>Delay gia nguoi (ms): <b id='vH'>0</b></span><input id='sH' type='range' min='0' max='40' value='0' oninput='upd()'></div>"
    "<div class='lanes'>"
    "<div class='lane' id='l0' onclick=\"send('testLane',{lane:0})\">L1</div>"
    "<div class='lane' id='l1' onclick=\"send('testLane',{lane:1})\">L2</div>"
    "<div class='lane' id='l2' onclick=\"send('testLane',{lane:2})\">L3</div>"
    "<div class='lane' id='l3' onclick=\"send('testLane',{lane:3})\">L4</div>"
    "</div></div>"
    "<div class='row'>"
    "<button onclick=\"send('dumpInfo')\">Dump Info</button>"
    "<button id='btnRec' onclick='toggleRec()'>TouchLog:OFF</button>"
    "<button onclick=\"send('reload')\">Reload</button>"
    "</div>"
    "<div id='log'>[Ready] Bat BOT: ON roi vao bai hat. Cham L1..L4 de test tap.</div>"
    "<script>"
    "var bot=false,ov=true,rec=false;"
    "function send(cmd,d){try{window.webkit.messageHandlers.canxeloBridge.postMessage(Object.assign({cmd:cmd},d||{}));}catch(e){}}"
    "function toggleBot(){bot=!bot;var b=document.getElementById('btnBot');b.innerText='BOT: '+(bot?'ON':'OFF');b.className=bot?'on':'off';send('setBot',{enabled:bot});}"
    "function toggleOv(){ov=!ov;var b=document.getElementById('btnOv');b.innerText='Vach: '+(ov?'ON':'OFF');b.className=ov?'on':'off';send('setOverlay',{enabled:ov});}"
    "function toggleRec(){rec=!rec;var b=document.getElementById('btnRec');b.innerText='TouchLog:'+(rec?'ON':'OFF');b.className=rec?'on':'';send('setTouchLog',{enabled:rec});}"
    "function upd(){var y=+sY.value,d=+sD.value,r=+sR.value,h=+sH.value;vY.innerText=y+'%';vD.innerText=d;vR.innerText=r;vH.innerText=h;send('config',{hitY:y/100,dark:d,rel:r,delay:h});}"
    "window.setCanxeloLog=function(s){var el=document.getElementById('log');el.textContent=s;el.scrollTop=el.scrollHeight;};"
    "window.updateCanxeloHUD=function(j){try{var o=JSON.parse(j);for(var i=0;i<4;i++){var el=document.getElementById('l'+i);var c=o.rgb[i];el.style.background='rgb('+c[0]+','+c[1]+','+c[2]+')';el.innerText='L'+(i+1)+':'+o.luma[i];el.className='lane'+(o.act[i]?' hit':'');}}catch(e){}};"
    "</script></body></html>";
}

// ============================================================================
// CanxeloHost implementation
// ============================================================================
@interface CanxeloHost ()
@property (nonatomic, strong) UIButton *toggleBtn;
@property (nonatomic, strong) UIView   *panelView;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) UIView   *scanlineView;
@property (nonatomic, strong) NSArray<UIView *> *laneDots;
@property (nonatomic, strong) NSMutableArray<NSString *> *logLines;
@property (nonatomic, strong) NSTimer *hudTimer;
@property (nonatomic, assign) BOOL uiInstalled;
@property (nonatomic, assign) BOOL hooksInstalled;
@end

@implementation CanxeloHost

+ (instancetype)sharedHost {
    static CanxeloHost *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[CanxeloHost alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _logLines = [NSMutableArray array];
    }
    return self;
}

- (NSURL *)canxeloDirURL {
    NSURL *docs = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] firstObject];
    NSURL *dir  = [docs URLByAppendingPathComponent:@"canxelo" isDirectory:YES];
    [[NSFileManager defaultManager] createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (NSURL *)menuFileURL {
    return [[self canxeloDirURL] URLByAppendingPathComponent:@"menu.html"];
}

- (NSURL *)logFileURL {
    return [[self canxeloDirURL] URLByAppendingPathComponent:@"probe.log"];
}

- (void)ensureDefaultMenu {
    NSURL *u = [self menuFileURL];
    if (![[NSFileManager defaultManager] fileExistsAtPath:u.path]) {
        [default_menu_html() writeToURL:u atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

- (void)appendLog:(NSString *)line {
    if (!line) return;
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"HH:mm:ss.SSS";
    NSString *tsLine = [NSString stringWithFormat:@"[%@] %@", [df stringFromDate:[NSDate date]], line];

    dispatch_async(dispatch_get_main_queue(), ^{
        [self.logLines addObject:tsLine];
        if (self.logLines.count > 300) {
            [self.logLines removeObjectsInRange:NSMakeRange(0, self.logLines.count - 300)];
        }
        NSString *full = [self.logLines componentsJoinedByString:@"\n"];
        [full writeToURL:[self logFileURL] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        if (self.webView && !self.panelView.hidden) {
            NSData *json = [NSJSONSerialization dataWithJSONObject:@[full] options:0 error:nil];
            if (json) {
                NSString *jsArg = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
                NSString *js = [NSString stringWithFormat:@"window.setCanxeloLog && window.setCanxeloLog((%@)[0]);", jsArg];
                [self.webView evaluateJavaScript:js completionHandler:nil];
            }
        }
    });
}

- (UIWindow *)activeKeyWindow {
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (scene.activationState == UISceneActivationStateForegroundActive && [scene isKindOfClass:[UIWindowScene class]]) {
                UIWindowScene *ws = (UIWindowScene *)scene;
                for (UIWindow *w in ws.windows) {
                    if (w.isKeyWindow) return w;
                }
                if (ws.windows.firstObject) return ws.windows.firstObject;
            }
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return [UIApplication sharedApplication].keyWindow ?: [UIApplication sharedApplication].windows.firstObject;
#pragma clang diagnostic pop
}

- (UIView *)findUnityTouchViewIn:(UIView *)root {
    if (!root) return nil;
    NSString *cls = NSStringFromClass([root class]);
    if ([cls containsString:@"UnityView"] || [root.layer isKindOfClass:[CAMetalLayer class]]) {
        return root;
    }
    for (UIView *sub in root.subviews) {
        if (sub == self.panelView || sub == self.toggleBtn || sub == self.scanlineView) continue;
        UIView *found = [self findUnityTouchViewIn:sub];
        if (found) return found;
    }
    return nil;
}

- (UIView *)targetGameView {
    if (gGameTouchView) return gGameTouchView;
    UIWindow *win = [self activeKeyWindow];
    UIView *v = [self findUnityTouchViewIn:win];
    if (v) gGameTouchView = v;
    return v ?: win;
}

// ============================================================================
// Multi-touch injection directly into UnityView
// ============================================================================
- (void)sendLaneDown:(int)lane {
    if (lane < 0 || lane > 3 || gLaneActive[lane]) return;
    UIWindow *win = [self activeKeyWindow];
    UIView *target = [self targetGameView];
    if (!win || !target) return;

    CGFloat w = win.bounds.size.width;
    CGFloat h = win.bounds.size.height;
    CGFloat x = w * ((lane + 0.5) / 4.0);
    CGFloat y = h * gHitYRatio;

    CanxeloTouch *t = [[CanxeloTouch alloc] init];
    t.cxLocation     = CGPointMake(x, y);
    t.cxPrevLocation = CGPointMake(x, y);
    t.cxPhase        = UITouchPhaseBegan;
    t.cxTapCount     = 1;
    t.cxTimestamp    = [NSProcessInfo processInfo].systemUptime;
    t.cxView         = target;
    t.cxWindow       = win;

    gLaneTouches[lane] = t;
    gLaneActive[lane]  = YES;
    gLaneBrightCnt[lane] = 0;
    gLaneDownTime[lane]  = t.cxTimestamp;
    gTapCountTotal++;

    [target touchesBegan:[NSSet setWithObject:t] withEvent:nil];
}

- (void)sendLaneUp:(int)lane {
    if (lane < 0 || lane > 3 || !gLaneActive[lane]) return;
    CanxeloTouch *t = gLaneTouches[lane];
    UIView *target = t.cxView ?: [self targetGameView];
    gLaneActive[lane] = NO;
    gLaneTouches[lane] = nil;
    gLaneUpTime[lane] = [NSProcessInfo processInfo].systemUptime;

    if (t && target) {
        t.cxPhase     = UITouchPhaseEnded;
        t.cxTimestamp = gLaneUpTime[lane];
        [target touchesEnded:[NSSet setWithObject:t] withEvent:nil];
    }
}

- (void)releaseAllLanes {
    for (int i = 0; i < 4; i++) {
        if (gLaneActive[i]) [self sendLaneUp:i];
    }
}

// ============================================================================
// Metal Frame Sampler (runs on every rendered frame at 60-120fps)
// ============================================================================
- (void)onMetalFrameTexture:(id<MTLTexture>)tex {
    gFrameCount++;
    NSUInteger tw = tex.width;
    NSUInteger th = tex.height;
    gMetalW = tw;
    gMetalH = th;
    gMetalPixFmt = (NSUInteger)tex.pixelFormat;
    gMetalStorage = (NSUInteger)tex.storageMode;

    // Never call getBytes on Private or framebufferOnly textures
    if (tw < 100 || th < 100 || tex.storageMode == MTLStorageModePrivate || tex.framebufferOnly) {
        gMetalReadable = NO;
        return;
    }
    gMetalReadable = YES;

    // Only sample pixels when bot is enabled OR panel is visible (zero overhead when idle!)
    if (!gBotEnabled && (!self.panelView || self.panelView.hidden)) {
        return;
    }

    NSUInteger yMain = (NSUInteger)(th * gHitYRatio);
    if (yMain < 20) yMain = 20;
    if (yMain >= th - 4) yMain = th - 4;
    NSUInteger yUpper = (yMain > 36) ? (yMain - 36) : 4;

    BOOL isBGRA = (tex.pixelFormat == MTLPixelFormatBGRA8Unorm || tex.pixelFormat == MTLPixelFormatBGRA8Unorm_sRGB);
    int darkLanes = 0;
    int lumaMain[4]  = {255, 255, 255, 255};
    int lumaUpper[4] = {255, 255, 255, 255};

    for (int lane = 0; lane < 4; lane++) {
        NSUInteger x = (NSUInteger)(tw * ((lane + 0.5) / 4.0));
        if (x >= tw - 1) x = tw - 2;

        uint8_t px1[4] = {255, 255, 255, 255};
        uint8_t px2[4] = {255, 255, 255, 255};
        [tex getBytes:px1 bytesPerRow:4 fromRegion:MTLRegionMake2D(x, yMain, 1, 1) mipmapLevel:0];
        [tex getBytes:px2 bytesPerRow:4 fromRegion:MTLRegionMake2D(x, yUpper, 1, 1) mipmapLevel:0];

        uint8_t r1 = isBGRA ? px1[2] : px1[0];
        uint8_t g1 = px1[1];
        uint8_t b1 = isBGRA ? px1[0] : px1[2];

        uint8_t r2 = isBGRA ? px2[2] : px2[0];
        uint8_t g2 = px2[1];
        uint8_t b2 = isBGRA ? px2[0] : px2[2];

        int lum1 = (r1 * 299 + g1 * 587 + b1 * 114) / 1000;
        int lum2 = (r2 * 299 + g2 * 587 + b2 * 114) / 1000;

        gLaneRGB[lane][0] = r1;
        gLaneRGB[lane][1] = g1;
        gLaneRGB[lane][2] = b1;
        gLaneLuma[lane]   = lum1;
        lumaMain[lane]    = lum1;
        lumaUpper[lane]   = lum2;

        if (lum1 < gDarkThresh) darkLanes++;
    }

    if (!gBotEnabled) return;

    // Guard against full-black transition/loading screens (all 4 lanes black at once)
    if (darkLanes == 4 && lumaUpper[0] < gDarkThresh && lumaUpper[1] < gDarkThresh &&
        lumaUpper[2] < gDarkThresh && lumaUpper[3] < gDarkThresh) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self releaseAllLanes];
        });
        return;
    }

    double now = [NSProcessInfo processInfo].systemUptime;
    for (int lane = 0; lane < 4; lane++) {
        if (!gLaneActive[lane]) {
            // Trigger tap if tile enters hit line and cooldown (>= 22ms) elapsed
            if (lumaMain[lane] < gDarkThresh && (now - gLaneUpTime[lane]) > 0.022) {
                int delayMs = gHumanDelayMs;
                if (delayMs > 0) {
                    int jitter = (int)(arc4random_uniform((uint32_t)delayMs + 1));
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(jitter * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                        if (gBotEnabled) [self sendLaneDown:lane];
                    });
                } else {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (gBotEnabled) [self sendLaneDown:lane];
                    });
                }
            }
        } else {
            // Hold while tile body (main or upper probe) is still dark (handles Long Tiles!)
            BOOL stillTile = (lumaMain[lane] < gReleaseThresh) || (lumaUpper[lane] < gDarkThresh);
            if (!stillTile || (now - gLaneDownTime[lane]) > 3.5) {
                gLaneBrightCnt[lane]++;
                if (gLaneBrightCnt[lane] >= 2 || (now - gLaneDownTime[lane]) > 3.5) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [self sendLaneUp:lane];
                    });
                }
            } else {
                gLaneBrightCnt[lane] = 0;
            }
        }
    }
}

// ============================================================================
// Touch observer
// ============================================================================
- (void)observeTouchEvent:(UIEvent *)event {
    UIWindow *win = [self activeKeyWindow];
    for (UITouch *t in [event allTouches]) {
        if ([t isKindOfClass:[CanxeloTouch class]]) continue;
        if (t.view == self.toggleBtn || [t.view isDescendantOfView:self.panelView]) continue;
        if (t.view && gGameTouchView == nil) {
            NSString *cls = NSStringFromClass([t.view class]);
            if ([cls containsString:@"Unity"] || [t.view.layer isKindOfClass:[CAMetalLayer class]]) {
                gGameTouchView = t.view;
            }
        }
        if (gTouchLogEnabled && (t.phase == UITouchPhaseBegan || t.phase == UITouchPhaseEnded)) {
            CGPoint pt = [t locationInView:win];
            [self appendLog:[NSString stringWithFormat:@"[TOUCH] ph=%ld pt=(%.1f,%.1f) y%%=%.2f view=%@",
                             (long)t.phase, pt.x, pt.y, pt.y / MAX(1.0, win.bounds.size.height),
                             NSStringFromClass([t.view class])]];
        }
    }
}

// ============================================================================
// Lifecycle, hooks & UI setup
// ============================================================================
- (void)installHooks {
    if (self.hooksInstalled) return;
    self.hooksInstalled = YES;

    Method mMetal = class_getInstanceMethod([CAMetalLayer class], @selector(nextDrawable));
    if (mMetal) {
        gOrigNextDrawable = method_setImplementation(mMetal, (IMP)canxelo_nextDrawable);
        [self appendLog:@"[HOOK] CAMetalLayer nextDrawable hooked"];
    }
    Method mSend = class_getInstanceMethod([UIApplication class], @selector(sendEvent:));
    if (mSend) {
        gOrigSendEvent = method_setImplementation(mSend, (IMP)canxelo_sendEvent);
        [self appendLog:@"[HOOK] UIApplication sendEvent: hooked"];
    }
}

- (void)start {
    [self ensureDefaultMenu];
    [self appendLog:@"[INIT] Canxelo MagicTiles3 Auto-Perfect Bot v1 ready"];
    [self installHooks];
    [self scheduleUIInstall];
}

- (void)scheduleUIInstall {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self tryInstallUI];
    });
}

- (void)updateScanlineFrame {
    UIWindow *win = [self activeKeyWindow];
    if (!win || !self.scanlineView) return;
    CGFloat w = win.bounds.size.width;
    CGFloat h = win.bounds.size.height;
    CGFloat y = h * gHitYRatio;
    self.scanlineView.frame = CGRectMake(0, y - 1, w, 2);
    self.scanlineView.hidden = !gOverlayEnabled;
    for (int i = 0; i < 4 && i < (int)self.laneDots.count; i++) {
        UIView *dot = self.laneDots[i];
        dot.center = CGPointMake(w * ((i + 0.5) / 4.0), 1);
        dot.backgroundColor = gLaneActive[i]
            ? [UIColor colorWithRed:1.0 green:0.2 blue:0.35 alpha:0.95]
            : [UIColor colorWithRed:0.2 green:0.95 blue:0.65 alpha:0.9];
    }
}

- (void)tryInstallUI {
    if (self.uiInstalled) return;
    UIWindow *win = [self activeKeyWindow];
    if (!win) {
        [self scheduleUIInstall];
        return;
    }
    self.uiInstalled = YES;

    // Visual scanline overlay (non-interactive, passes touches straight through!)
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, win.bounds.size.height * gHitYRatio, win.bounds.size.width, 2)];
    line.backgroundColor = [UIColor colorWithRed:0.2 green:0.95 blue:0.65 alpha:0.55];
    line.userInteractionEnabled = NO;
    line.layer.zPosition = 99990;
    NSMutableArray *dots = [NSMutableArray array];
    for (int i = 0; i < 4; i++) {
        UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
        dot.layer.cornerRadius = 5;
        dot.userInteractionEnabled = NO;
        [line addSubview:dot];
        [dots addObject:dot];
    }
    self.laneDots = dots;
    self.scanlineView = line;
    [win addSubview:line];
    [self updateScanlineFrame];

    // Floating CX toggle button
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = CGRectMake(14, 72, 44, 44);
    btn.layer.cornerRadius = 22;
    btn.backgroundColor = [UIColor colorWithRed:0.06 green:0.72 blue:0.51 alpha:0.9];
    [btn setTitle:@"CX" forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    [btn setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
    btn.layer.zPosition = 99999;
    [btn addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [btn addGestureRecognizer:pan];
    [win addSubview:btn];
    self.toggleBtn = btn;

    // WKWebView control panel
    CGFloat pw = MIN(330.0, win.bounds.size.width - 24.0);
    CGFloat ph = MIN(390.0, win.bounds.size.height - 90.0);
    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake((win.bounds.size.width - pw) * 0.5, 64, pw, ph)];
    panel.backgroundColor = [UIColor clearColor];
    panel.layer.cornerRadius = 12;
    panel.clipsToBounds = YES;
    panel.layer.zPosition = 99998;
    panel.hidden = YES;

    WKWebViewConfiguration *cfg = [[WKWebViewConfiguration alloc] init];
    [cfg.userContentController addScriptMessageHandler:self name:@"canxeloBridge"];
    WKWebView *wv = [[WKWebView alloc] initWithFrame:panel.bounds configuration:cfg];
    wv.opaque = NO;
    wv.backgroundColor = [UIColor clearColor];
    wv.scrollView.bounces = NO;
    wv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [panel addSubview:wv];
    [win addSubview:panel];

    self.panelView = panel;
    self.webView   = wv;
    [self reloadMenu];

    // Live HUD refresh timer (10 Hz)
    self.hudTimer = [NSTimer scheduledTimerWithTimeInterval:0.10 repeats:YES block:^(NSTimer * _Nonnull timer) {
        [self updateScanlineFrame];
        if (!self.panelView.hidden && self.webView) {
            NSString *json = [NSString stringWithFormat:
                @"{\"luma\":[%d,%d,%d,%d],\"act\":[%d,%d,%d,%d],\"rgb\":[[%u,%u,%u],[%u,%u,%u],[%u,%u,%u],[%u,%u,%u]]}",
                gLaneLuma[0], gLaneLuma[1], gLaneLuma[2], gLaneLuma[3],
                gLaneActive[0]?1:0, gLaneActive[1]?1:0, gLaneActive[2]?1:0, gLaneActive[3]?1:0,
                gLaneRGB[0][0], gLaneRGB[0][1], gLaneRGB[0][2],
                gLaneRGB[1][0], gLaneRGB[1][1], gLaneRGB[1][2],
                gLaneRGB[2][0], gLaneRGB[2][1], gLaneRGB[2][2],
                gLaneRGB[3][0], gLaneRGB[3][1], gLaneRGB[3][2]];
            NSData *arr = [NSJSONSerialization dataWithJSONObject:@[json] options:0 error:nil];
            if (arr) {
                NSString *arg = [[NSString alloc] initWithData:arr encoding:NSUTF8StringEncoding];
                NSString *js = [NSString stringWithFormat:@"window.updateCanxeloHUD && window.updateCanxeloHUD((%@)[0]);", arg];
                [self.webView evaluateJavaScript:js completionHandler:nil];
            }
        }
    }];

    [self appendLog:@"[UI] Overlay + CX menu attached"];
}

- (void)handlePan:(UIPanGestureRecognizer *)gr {
    UIView *v = gr.view;
    UIWindow *win = [self activeKeyWindow];
    if (!v || !win) return;
    CGPoint t = [gr translationInView:win];
    v.center = CGPointMake(
        MAX(24, MIN(win.bounds.size.width - 24, v.center.x + t.x)),
        MAX(44, MIN(win.bounds.size.height - 44, v.center.y + t.y))
    );
    [gr setTranslation:CGPointZero inView:win];
}

- (void)togglePanel {
    self.panelView.hidden = !self.panelView.hidden;
    if (!self.panelView.hidden) {
        UIWindow *win = [self activeKeyWindow];
        [win bringSubviewToFront:self.scanlineView];
        [win bringSubviewToFront:self.panelView];
        [win bringSubviewToFront:self.toggleBtn];
    }
}

- (void)reloadMenu {
    [self ensureDefaultMenu];
    [self.webView loadFileURL:[self menuFileURL] allowingReadAccessToURL:[self canxeloDirURL]];
}

- (void)cmdDumpInfo {
    UIWindow *win = [self activeKeyWindow];
    UIView *gv = [self targetGameView];
    [self appendLog:[NSString stringWithFormat:@"[INFO] win=%.0fx%.0f gameView=%@ metal=%s tex=%lux%lu fmt=%lu storage=%lu frames=%llu taps=%llu",
                     win.bounds.size.width, win.bounds.size.height,
                     NSStringFromClass([gv class]),
                     gMetalReadable ? "READABLE" : "BLOCKED",
                     (unsigned long)gMetalW, (unsigned long)gMetalH,
                     (unsigned long)gMetalPixFmt, (unsigned long)gMetalStorage,
                     gFrameCount, gTapCountTotal]];
    [self appendLog:[NSString stringWithFormat:@"[INFO] Luma=[%d,%d,%d,%d] hitY=%.2f dark=%d rel=%d",
                     gLaneLuma[0], gLaneLuma[1], gLaneLuma[2], gLaneLuma[3],
                     gHitYRatio, gDarkThresh, gReleaseThresh]];
}

// ============================================================================
// JS -> Native bridge
// ============================================================================
- (void)userContentController:(WKUserContentController *)userContentController
      didReceiveScriptMessage:(WKScriptMessage *)message {
    if (![message.body isKindOfClass:[NSDictionary class]]) return;
    NSDictionary *body = (NSDictionary *)message.body;
    NSString *cmd = body[@"cmd"];
    if (![cmd isKindOfClass:[NSString class]]) return;

    if ([cmd isEqualToString:@"hide"]) {
        self.panelView.hidden = YES;
    } else if ([cmd isEqualToString:@"reload"]) {
        [self reloadMenu];
    } else if ([cmd isEqualToString:@"setBot"]) {
        gBotEnabled = [body[@"enabled"] boolValue];
        if (!gBotEnabled) [self releaseAllLanes];
        self.toggleBtn.backgroundColor = gBotEnabled
            ? [UIColor colorWithRed:0.96 green:0.25 blue:0.37 alpha:0.95]
            : [UIColor colorWithRed:0.06 green:0.72 blue:0.51 alpha:0.90];
        [self appendLog:[NSString stringWithFormat:@"[BOT] %@ (metal=%s)", gBotEnabled ? @"ON" : @"OFF", gMetalReadable ? "OK" : "WAIT"]];
    } else if ([cmd isEqualToString:@"setOverlay"]) {
        gOverlayEnabled = [body[@"enabled"] boolValue];
        [self updateScanlineFrame];
    } else if ([cmd isEqualToString:@"setTouchLog"]) {
        gTouchLogEnabled = [body[@"enabled"] boolValue];
        [self appendLog:[NSString stringWithFormat:@"[TOUCH] Log = %@", gTouchLogEnabled ? @"ON" : @"OFF"]];
    } else if ([cmd isEqualToString:@"config"]) {
        if (body[@"hitY"])  gHitYRatio     = MAX(0.20, MIN(0.92, [body[@"hitY"] doubleValue]));
        if (body[@"dark"])  gDarkThresh    = [body[@"dark"] intValue];
        if (body[@"rel"])   gReleaseThresh = [body[@"rel"] intValue];
        if (body[@"delay"]) gHumanDelayMs  = [body[@"delay"] intValue];
        [self updateScanlineFrame];
    } else if ([cmd isEqualToString:@"testLane"]) {
        int lane = [body[@"lane"] intValue];
        [self appendLog:[NSString stringWithFormat:@"[TEST] Tap lane %d on %@", lane + 1, NSStringFromClass([[self targetGameView] class])]];
        [self sendLaneDown:lane];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(80 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            [self sendLaneUp:lane];
        });
    } else if ([cmd isEqualToString:@"dumpInfo"]) {
        [self cmdDumpInfo];
    }
}

@end

__attribute__((constructor))
static void canxelo_magictiles_entry(void) {
    @autoreleasepool {
        [[CanxeloHost sharedHost] start];
    }
}
