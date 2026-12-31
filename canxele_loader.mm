// canxele_loader.mm — Magic Tiles 3 IL2CPP Native Engine Bot v2 (0-Calibration, Any Speed!)
// Uses exported UnityFramework il2cpp_* C API (zero JIT, zero hardcoded offsets):
//  1. Engine AutoPlay: GamePlayCore.set_IsAutoplay(true) — built-in Amanotes engine AI
//  2. Stealth IL2CPP Auto-Perfect: keeps _isAutoPlay=false, reads GamePlayCore.activeTiles +
//     GetCurrentPerfectLineY() at 60-120Hz and calls TileBase.Hit(perfectPos, false) + LongTile finish
//  3. Dev Tools: GMTool.ShowGM() / ApprovalProcessManager.Enable() + CanxeloHost (menu.html via 3105)

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <WebKit/WebKit.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <stdint.h>
#import <stdlib.h>
#import <string.h>

// ============================================================================
// IL2CPP C API dynamic bindings (all 18 verified exported in UnityFramework)
// ============================================================================
typedef void Il2CppDomain;
typedef void Il2CppAssembly;
typedef void Il2CppImage;
typedef void Il2CppClass;
typedef void Il2CppType;
typedef void Il2CppObject;
typedef void Il2CppArray;
typedef void FieldInfo;
typedef void MethodInfo;
typedef void Il2CppException;

typedef struct {
    float x;
    float y;
    float z;
} Vec3;

static Il2CppDomain*  (*fn_domain_get)(void) = NULL;
static const Il2CppAssembly** (*fn_domain_get_assemblies)(const Il2CppDomain*, size_t*) = NULL;
static const Il2CppImage* (*fn_assembly_get_image)(const Il2CppAssembly*) = NULL;
static const char*    (*fn_image_get_name)(const Il2CppImage*) = NULL;
static Il2CppClass*   (*fn_class_from_name)(const Il2CppImage*, const char*, const char*) = NULL;
static const Il2CppType* (*fn_class_get_type)(Il2CppClass*) = NULL;
static Il2CppObject*  (*fn_type_get_object)(const Il2CppType*) = NULL;
static FieldInfo*     (*fn_class_get_field_from_name)(Il2CppClass*, const char*) = NULL;
static void           (*fn_field_get_value)(Il2CppObject*, FieldInfo*, void*) = NULL;
static void           (*fn_field_set_value)(Il2CppObject*, FieldInfo*, void*) = NULL;
static const MethodInfo* (*fn_class_get_method_from_name)(Il2CppClass*, const char*, int) = NULL;
static Il2CppObject*  (*fn_runtime_invoke)(const MethodInfo*, void*, void**, Il2CppException**) = NULL;
static void*          (*fn_thread_attach)(Il2CppDomain*) = NULL;
static void*          (*fn_object_unbox)(Il2CppObject*) = NULL;
static Il2CppClass*   (*fn_object_get_class)(Il2CppObject*) = NULL;
static const char*    (*fn_class_get_name)(Il2CppClass*) = NULL;
static uint32_t       (*fn_array_length)(Il2CppArray*) = NULL;
static size_t         (*fn_array_header_size)(void) = NULL;

static BOOL gIl2cppReady = NO;
static Il2CppDomain *gDomain = NULL;

// Cached Unity / MagicTiles3 IL2CPP metadata pointers
static Il2CppClass *cls_UnityObject   = NULL;
static FieldInfo   *fld_CachedPtr     = NULL;
static const MethodInfo *m_FindObj    = NULL;

static Il2CppClass *cls_Transform     = NULL;
static const MethodInfo *m_GetPos     = NULL;

static Il2CppClass *cls_GamePlayCore  = NULL;
static Il2CppObject *typeObj_GPC      = NULL;
static FieldInfo   *fld_GPC_isAuto    = NULL;
static FieldInfo   *fld_GPC_isPlaying = NULL;
static FieldInfo   *fld_GPC_isEnded   = NULL;
static FieldInfo   *fld_GPC_active    = NULL;
static const MethodInfo *m_GPC_setAuto   = NULL;
static const MethodInfo *m_GPC_getAuto   = NULL;
static const MethodInfo *m_GPC_perfY     = NULL;

static Il2CppClass *cls_TileBase      = NULL;
static FieldInfo   *fld_Tile_isHit    = NULL;
static FieldInfo   *fld_Tile_sync     = NULL;
static FieldInfo   *fld_Tile_trans    = NULL;
static FieldInfo   *fld_Tile_startX   = NULL;
static const MethodInfo *m_Tile_Hit      = NULL;
static const MethodInfo *m_Tile_GetYTop  = NULL;
static const MethodInfo *m_Tile_OnHitEnd = NULL;

static Il2CppClass *cls_TileLongCustom = NULL;
static const MethodInfo *m_TLC_Complete = NULL;

static Il2CppClass *cls_TileInputMgr  = NULL;
static Il2CppObject *typeObj_TIM      = NULL;
static const MethodInfo *m_TIM_SimTap = NULL;

static Il2CppClass *cls_SceneCtrl     = NULL;
static Il2CppObject *typeObj_SC       = NULL;
static const MethodInfo *m_SC_AutoStart = NULL;

static Il2CppClass *cls_GMTool        = NULL;
static Il2CppObject *typeObj_GM       = NULL;
static const MethodInfo *m_GM_Show    = NULL;
static const MethodInfo *m_GM_Vip     = NULL;

static Il2CppClass *cls_ApprovalMgr   = NULL;
static Il2CppObject *typeObj_Appr     = NULL;
static const MethodInfo *m_Appr_Enable = NULL;
static const MethodInfo *m_Appr_ShowCtrl = NULL;

// Runtime bot state
// Mode: 0 = OFF, 1 = Engine AutoPlay (built-in GamePlayCore._isAutoPlay), 2 = Stealth IL2CPP Auto-Perfect
static int      gBotMode        = 1;     // Default ON (Engine AutoPlay) so user can test immediately!
static BOOL     gAutoStartTile  = NO;
static float    gYMargin        = 0.12f; // Slight lead margin in world units for Stealth mode
static uint64_t gStealthHits    = 0;
static uint64_t gLongCompletes  = 0;
static Il2CppObject *gCachedGPC = NULL;
static double   gLastFindTime   = 0.0;
static double   gLastAutoStart  = 0.0;
static BOOL     gEngineApplied  = NO;

// ============================================================================
// Helper: Resolve IL2CPP symbols & classes dynamically
// ============================================================================
static void* sym(const char *name) {
    void *p = dlsym(RTLD_DEFAULT, name);
    return p;
}

static const Il2CppImage* find_image(const char *targetName) {
    if (!gDomain || !fn_domain_get_assemblies) return NULL;
    size_t count = 0;
    const Il2CppAssembly **asms = fn_domain_get_assemblies(gDomain, &count);
    for (size_t i = 0; i < count; i++) {
        const Il2CppImage *img = fn_assembly_get_image(asms[i]);
        if (!img) continue;
        const char *nm = fn_image_get_name(img);
        if (nm && strcmp(nm, targetName) == 0) return img;
    }
    return NULL;
}

static BOOL unity_obj_alive(Il2CppObject *obj) {
    if (!obj || !fld_CachedPtr || !fn_field_get_value) return NO;
    void *ptr = NULL;
    fn_field_get_value(obj, fld_CachedPtr, &ptr);
    return (ptr != NULL);
}

static Il2CppObject* find_object_of_type(Il2CppObject *sysTypeObj) {
    if (!m_FindObj || !sysTypeObj) return NULL;
    void *args[1] = { sysTypeObj };
    Il2CppException *exc = NULL;
    Il2CppObject *res = fn_runtime_invoke(m_FindObj, NULL, args, &exc);
    if (exc || !res) return NULL;
    return unity_obj_alive(res) ? res : NULL;
}

static BOOL init_il2cpp(NSMutableString *diagOut) {
    if (gIl2cppReady) return YES;

    fn_domain_get               = (Il2CppDomain*(*)(void))sym("il2cpp_domain_get");
    fn_domain_get_assemblies    = (const Il2CppAssembly**(*)(const Il2CppDomain*, size_t*))sym("il2cpp_domain_get_assemblies");
    fn_assembly_get_image       = (const Il2CppImage*(*)(const Il2CppAssembly*))sym("il2cpp_assembly_get_image");
    fn_image_get_name           = (const char*(*)(const Il2CppImage*))sym("il2cpp_image_get_name");
    fn_class_from_name          = (Il2CppClass*(*)(const Il2CppImage*, const char*, const char*))sym("il2cpp_class_from_name");
    fn_class_get_type           = (const Il2CppType*(*)(Il2CppClass*))sym("il2cpp_class_get_type");
    fn_type_get_object          = (Il2CppObject*(*)(const Il2CppType*))sym("il2cpp_type_get_object");
    fn_class_get_field_from_name = (FieldInfo*(*)(Il2CppClass*, const char*))sym("il2cpp_class_get_field_from_name");
    fn_field_get_value          = (void(*)(Il2CppObject*, FieldInfo*, void*))sym("il2cpp_field_get_value");
    fn_field_set_value          = (void(*)(Il2CppObject*, FieldInfo*, void*))sym("il2cpp_field_set_value");
    fn_class_get_method_from_name = (const MethodInfo*(*)(Il2CppClass*, const char*, int))sym("il2cpp_class_get_method_from_name");
    fn_runtime_invoke           = (Il2CppObject*(*)(const MethodInfo*, void*, void**, Il2CppException**))sym("il2cpp_runtime_invoke");
    fn_thread_attach            = (void*(*)(Il2CppDomain*))sym("il2cpp_thread_attach");
    fn_object_unbox             = (void*(*)(Il2CppObject*))sym("il2cpp_object_unbox");
    fn_object_get_class         = (Il2CppClass*(*)(Il2CppObject*))sym("il2cpp_object_get_class");
    fn_class_get_name           = (const char*(*)(Il2CppClass*))sym("il2cpp_class_get_name");
    fn_array_length             = (uint32_t(*)(Il2CppArray*))sym("il2cpp_array_length");
    fn_array_header_size        = (size_t(*)(void))sym("il2cpp_array_object_header_size");

    if (!fn_domain_get || !fn_class_from_name || !fn_runtime_invoke) {
        [diagOut appendString:@"il2cpp symbols not loaded yet"];
        return NO;
    }

    gDomain = fn_domain_get();
    if (!gDomain) {
        [diagOut appendString:@"il2cpp domain null"];
        return NO;
    }
    fn_thread_attach(gDomain);

    const Il2CppImage *imgCore = find_image("UnityEngine.CoreModule.dll");
    const Il2CppImage *imgGame = find_image("Assembly-CSharp.dll");
    if (!imgCore || !imgGame) {
        [diagOut appendFormat:@"images missing core=%p game=%p", imgCore, imgGame];
        return NO;
    }

    cls_UnityObject = fn_class_from_name(imgCore, "UnityEngine", "Object");
    if (cls_UnityObject) {
        fld_CachedPtr = fn_class_get_field_from_name(cls_UnityObject, "m_CachedPtr");
        m_FindObj     = fn_class_get_method_from_name(cls_UnityObject, "FindObjectOfType", 1);
    }
    cls_Transform = fn_class_from_name(imgCore, "UnityEngine", "Transform");
    if (cls_Transform) {
        m_GetPos = fn_class_get_method_from_name(cls_Transform, "get_position", 0);
    }

    cls_GamePlayCore = fn_class_from_name(imgGame, "", "GamePlayCore");
    if (cls_GamePlayCore) {
        typeObj_GPC       = fn_type_get_object(fn_class_get_type(cls_GamePlayCore));
        fld_GPC_isAuto    = fn_class_get_field_from_name(cls_GamePlayCore, "_isAutoPlay");
        fld_GPC_isPlaying = fn_class_get_field_from_name(cls_GamePlayCore, "isPlaying");
        fld_GPC_isEnded   = fn_class_get_field_from_name(cls_GamePlayCore, "isEnded");
        fld_GPC_active    = fn_class_get_field_from_name(cls_GamePlayCore, "activeTiles");
        m_GPC_setAuto     = fn_class_get_method_from_name(cls_GamePlayCore, "set_IsAutoplay", 1);
        m_GPC_getAuto     = fn_class_get_method_from_name(cls_GamePlayCore, "get_IsAutoplay", 0);
        m_GPC_perfY       = fn_class_get_method_from_name(cls_GamePlayCore, "GetCurrentPerfectLineY", 0);
    }

    cls_TileBase = fn_class_from_name(imgGame, "", "TileBase");
    if (cls_TileBase) {
        fld_Tile_isHit  = fn_class_get_field_from_name(cls_TileBase, "isHit");
        fld_Tile_sync   = fn_class_get_field_from_name(cls_TileBase, "reachedSync");
        fld_Tile_trans  = fn_class_get_field_from_name(cls_TileBase, "trans");
        fld_Tile_startX = fn_class_get_field_from_name(cls_TileBase, "startX");
        m_Tile_Hit      = fn_class_get_method_from_name(cls_TileBase, "Hit", 2);
        m_Tile_GetYTop  = fn_class_get_method_from_name(cls_TileBase, "GetYTop", 0);
        m_Tile_OnHitEnd = fn_class_get_method_from_name(cls_TileBase, "OnHitCompleted", 0);
    }

    cls_TileLongCustom = fn_class_from_name(imgGame, "", "TileLongCustom");
    if (cls_TileLongCustom) {
        m_TLC_Complete = fn_class_get_method_from_name(cls_TileLongCustom, "CompleteTile", 0);
    }

    cls_TileInputMgr = fn_class_from_name(imgGame, "Amanotes", "TileInputManager");
    if (cls_TileInputMgr) {
        typeObj_TIM  = fn_type_get_object(fn_class_get_type(cls_TileInputMgr));
        m_TIM_SimTap = fn_class_get_method_from_name(cls_TileInputMgr, "SimulateAutoPlayTap", 1);
    }

    cls_SceneCtrl = fn_class_from_name(imgGame, "", "GamePlaySceneController");
    if (cls_SceneCtrl) {
        typeObj_SC     = fn_type_get_object(fn_class_get_type(cls_SceneCtrl));
        m_SC_AutoStart = fn_class_get_method_from_name(cls_SceneCtrl, "AutoTapTileStart", 0);
    }

    cls_GMTool = fn_class_from_name(imgGame, "", "GMTool");
    if (cls_GMTool) {
        typeObj_GM = fn_type_get_object(fn_class_get_type(cls_GMTool));
        m_GM_Show  = fn_class_get_method_from_name(cls_GMTool, "ShowGM", 0);
        m_GM_Vip   = fn_class_get_method_from_name(cls_GMTool, "GM_ToggleSetVip", 0);
    }

    cls_ApprovalMgr = fn_class_from_name(imgGame, "", "ApprovalProcessManager");
    if (cls_ApprovalMgr) {
        typeObj_Appr     = fn_type_get_object(fn_class_get_type(cls_ApprovalMgr));
        m_Appr_Enable    = fn_class_get_method_from_name(cls_ApprovalMgr, "Enable", 0);
        m_Appr_ShowCtrl  = fn_class_get_method_from_name(cls_ApprovalMgr, "ShowGameplayControl", 0);
    }

    gIl2cppReady = (cls_GamePlayCore != NULL && m_FindObj != NULL);
    [diagOut appendFormat:@"READY=%d GPC=%p setAuto=%p active=%p TileHit=%p GM=%p Appr=%p",
        gIl2cppReady ? 1 : 0, cls_GamePlayCore, m_GPC_setAuto, fld_GPC_active, m_Tile_Hit, cls_GMTool, cls_ApprovalMgr];
    return gIl2cppReady;
}

// ============================================================================
// Default menu.html (v2 — auto-overwrites v1 via marker tag, editable via 3105)
// ============================================================================
static NSString *default_menu_html(void) {
    return @""
    "<!-- canxelo-mt-v2 -->\n"
    "<!doctype html><html><head><meta charset='utf-8'>"
    "<meta name='viewport' content='width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no'>"
    "<style>"
    "*{box-sizing:border-box;font-family:-apple-system,BlinkMacSystemFont,sans-serif;}"
    "body{margin:0;padding:10px;background:rgba(10,14,24,0.94);color:#e8eefc;font-size:12px;}"
    "h3{margin:0 0 8px 0;font-size:14px;color:#38bdf8;display:flex;justify-content:space-between;align-items:center;}"
    ".row{display:flex;gap:6px;margin-bottom:6px;}"
    "button{flex:1;background:#1e293b;color:#f8fafc;border:1px solid #334155;border-radius:8px;padding:8px 5px;font-size:11px;font-weight:700;}"
    "button.on{background:#10b981;color:#03150e;border-color:#34d399;}"
    "button.blue{background:#0284c7;color:#fff;border-color:#38bdf8;}"
    "button.off{background:#7f1d1d;color:#fecaca;border-color:#ef4444;}"
    ".card{background:#0f172a;border:1px solid #1e293b;border-radius:8px;padding:7px;margin-bottom:6px;font-size:11px;}"
    ".stat{display:flex;justify-content:space-between;color:#94a3b8;}"
    ".stat b{color:#5eead4;}"
    "#log{background:#050810;border:1px solid #1e293b;border-radius:8px;padding:5px;height:130px;overflow:auto;white-space:pre-wrap;font-family:ui-monospace,monospace;font-size:10px;color:#cbd5e1;}"
    "</style></head><body>"
    "<h3><span>Canxelo MT3 IL2CPP v2</span><button onclick=\"send('hide')\" style='flex:0;padding:3px 10px'>X</button></h3>"
    "<div class='row'>"
    "<button id='m0' onclick='setMode(0)'>OFF</button>"
    "<button id='m1' class='on' onclick='setMode(1)'>1. Engine AI</button>"
    "<button id='m2' onclick='setMode(2)'>2. Stealth 100%</button>"
    "</div>"
    "<div class='row'>"
    "<button id='bStart' onclick='toggleStart()'>AutoStart: OFF</button>"
    "<button class='blue' onclick=\"send('openGM')\">GMTool / VIP</button>"
    "<button class='blue' onclick=\"send('openAppr')\">Dev AutoUI</button>"
    "</div>"
    "<div class='card'>"
    "<div class='stat'><span>Engine IL2CPP: <b id='stIl2'>...</b></span><span>In-Match: <b id='stMatch'>NO</b></span></div>"
    "<div class='stat'><span>_isAutoPlay: <b id='stAuto'>-</b></span><span>Stealth Hits: <b id='stHits'>0</b></span></div>"
    "</div>"
    "<div class='row'>"
    "<button onclick=\"send('dumpInfo')\">Dump Status</button>"
    "<button onclick=\"send('reload')\">Reload HTML</button>"
    "</div>"
    "<div id='log'>[v2 IL2CPP] Khong can can chinh! Chon 1. Engine AI hoac 2. Stealth 100% roi vao bai nhac bat ky.</div>"
    "<script>"
    "var curMode=1, autoStart=false;"
    "function send(cmd,d){try{window.webkit.messageHandlers.canxeloBridge.postMessage(Object.assign({cmd:cmd},d||{}));}catch(e){}}"
    "function setMode(m){curMode=m;for(var i=0;i<3;i++){var b=document.getElementById('m'+i);b.className=(i===m)?(m===0?'off':'on'):'';}send('setMode',{mode:m});}"
    "function toggleStart(){autoStart=!autoStart;var b=document.getElementById('bStart');b.innerText='AutoStart: '+(autoStart?'ON':'OFF');b.className=autoStart?'on':'';send('setAutoStart',{enabled:autoStart});}"
    "window.setCanxeloLog=function(s){var el=document.getElementById('log');el.textContent=s;el.scrollTop=el.scrollHeight;};"
    "window.updateMTStats=function(j){try{var o=JSON.parse(j);stIl2.innerText=o.il2?'OK':'WAIT';stMatch.innerText=o.match?'YES':'NO';stAuto.innerText=o.auto;stHits.innerText=o.hits;}catch(e){}};"
    "</script></body></html>";
}

// ============================================================================
// CanxeloHost (IL2CPP Bot Engine + Floating Menu)
// ============================================================================
@interface CanxeloHost : NSObject <WKScriptMessageHandler>
+ (instancetype)sharedHost;
- (void)start;
- (void)appendLog:(NSString *)line;
@end

@interface CanxeloHost ()
@property (nonatomic, strong) UIButton *toggleBtn;
@property (nonatomic, strong) UIView   *panelView;
@property (nonatomic, strong) WKWebView *webView;
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic, strong) NSTimer *hudTimer;
@property (nonatomic, strong) NSMutableArray<NSString *> *logLines;
@property (nonatomic, assign) BOOL uiInstalled;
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
    NSString *existing = [NSString stringWithContentsOfURL:u encoding:NSUTF8StringEncoding error:nil];
    if (!existing || ![existing containsString:@"canxelo-mt-v2"]) {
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
        if (self.logLines.count > 250) {
            [self.logLines removeObjectsInRange:NSMakeRange(0, self.logLines.count - 250)];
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

// ============================================================================
// Per-frame IL2CPP Engine Bot Tick (60-120Hz on Unity/iOS Main Thread)
// ============================================================================
- (void)applyEngineAutoPlay:(Il2CppObject *)gpc enabled:(BOOL)en {
    if (!gpc || !unity_obj_alive(gpc)) return;
    uint8_t val = en ? 1 : 0;
    if (m_GPC_setAuto) {
        void *args[1] = { &val };
        Il2CppException *exc = NULL;
        fn_runtime_invoke(m_GPC_setAuto, gpc, args, &exc);
    }
    if (fld_GPC_isAuto) {
        fn_field_set_value(gpc, fld_GPC_isAuto, &val);
    }
}

- (void)runStealthTick:(Il2CppObject *)gpc {
    if (!gpc || !fld_GPC_active || !m_Tile_Hit || !m_GetPos) return;

    // Ensure _isAutoPlay stays false in Stealth mode!
    uint8_t curAuto = 0;
    if (fld_GPC_isAuto) {
        fn_field_get_value(gpc, fld_GPC_isAuto, &curAuto);
        if (curAuto) [self applyEngineAutoPlay:gpc enabled:NO];
    }

    uint8_t isPlaying = 0, isEnded = 0;
    if (fld_GPC_isPlaying) fn_field_get_value(gpc, fld_GPC_isPlaying, &isPlaying);
    if (fld_GPC_isEnded)   fn_field_get_value(gpc, fld_GPC_isEnded, &isEnded);
    if (!isPlaying || isEnded) return;

    // Get exact engine Perfect Line Y
    float perfectY = -2.0f;
    if (m_GPC_perfY) {
        Il2CppException *exc = NULL;
        Il2CppObject *ret = fn_runtime_invoke(m_GPC_perfY, gpc, NULL, &exc);
        if (!exc && ret) {
            perfectY = *(float *)fn_object_unbox(ret);
        }
    }

    // Read GamePlayCore.activeTiles (System.Collections.Generic.List<TileBase>)
    Il2CppObject *listObj = NULL;
    fn_field_get_value(gpc, fld_GPC_active, &listObj);
    if (!listObj) return;

    Il2CppClass *listCls = fn_object_get_class(listObj);
    if (!listCls) return;
    FieldInfo *fItems = fn_class_get_field_from_name(listCls, "_items");
    FieldInfo *fSize  = fn_class_get_field_from_name(listCls, "_size");
    if (!fItems || !fSize) return;

    int32_t count = 0;
    Il2CppArray *arrObj = NULL;
    fn_field_get_value(listObj, fSize, &count);
    fn_field_get_value(listObj, fItems, &arrObj);
    if (!arrObj || count <= 0) return;

    uint32_t cap = fn_array_length(arrObj);
    if ((uint32_t)count > cap) count = (int32_t)cap;
    if (count > 64) count = 64;

    size_t hdrSz = fn_array_header_size ? fn_array_header_size() : 32;
    Il2CppObject **elems = (Il2CppObject **)((uint8_t *)arrObj + hdrSz);

    for (int32_t i = 0; i < count; i++) {
        Il2CppObject *tile = elems[i];
        if (!tile || !unity_obj_alive(tile)) continue;

        uint8_t isHit = 0;
        if (fld_Tile_isHit) fn_field_get_value(tile, fld_Tile_isHit, &isHit);

        uint8_t reachedSync = 0;
        if (fld_Tile_sync) fn_field_get_value(tile, fld_Tile_sync, &reachedSync);

        Il2CppObject *trans = NULL;
        if (fld_Tile_trans) fn_field_get_value(tile, fld_Tile_trans, &trans);
        if (!trans || !unity_obj_alive(trans)) continue;

        Il2CppException *exc = NULL;
        Il2CppObject *posRet = fn_runtime_invoke(m_GetPos, trans, NULL, &exc);
        if (exc || !posRet) continue;
        Vec3 pos = *(Vec3 *)fn_object_unbox(posRet);

        if (!isHit) {
            if (reachedSync || pos.y <= (perfectY + gYMargin)) {
                Vec3 hitPos = { pos.x, perfectY, pos.z };
                uint8_t isAutoHit = 0; // FALSE = human hit!
                void *args[2] = { &hitPos, &isAutoHit };
                Il2CppException *hexc = NULL;
                fn_runtime_invoke(m_Tile_Hit, tile, args, &hexc);
                if (!hexc) {
                    gStealthHits++;
                }
            }
        } else {
            // If it's a hit LongTile, complete it cleanly once its top reaches perfectY
            Il2CppClass *tcls = fn_object_get_class(tile);
            const char *tname = tcls ? fn_class_get_name(tcls) : NULL;
            if (tname && strstr(tname, "TileLong") != NULL && m_Tile_GetYTop) {
                Il2CppException *yexc = NULL;
                Il2CppObject *yret = fn_runtime_invoke(m_Tile_GetYTop, tile, NULL, &yexc);
                if (!yexc && yret) {
                    float yTop = *(float *)fn_object_unbox(yret);
                    if (yTop <= perfectY + 0.05f) {
                        const MethodInfo *mComp = fn_class_get_method_from_name(tcls, "CompleteTile", 0);
                        if (mComp) {
                            Il2CppException *cexc = NULL;
                            fn_runtime_invoke(mComp, tile, NULL, &cexc);
                            if (!cexc) gLongCompletes++;
                        } else if (m_Tile_OnHitEnd) {
                            Il2CppException *cexc = NULL;
                            fn_runtime_invoke(m_Tile_OnHitEnd, tile, NULL, &cexc);
                        }
                    }
                }
            }
        }
    }
}

- (void)onDisplayLinkTick:(CADisplayLink *)link {
    double now = [NSProcessInfo processInfo].systemUptime;

    if (!gIl2cppReady) {
        if (now - gLastFindTime < 1.0) return;
        gLastFindTime = now;
        NSMutableString *diag = [NSMutableString string];
        if (init_il2cpp(diag)) {
            [self appendLog:[NSString stringWithFormat:@"[IL2CPP] %@", diag]];
        }
        return;
    }

    // Refresh GamePlayCore pointer every 0.4s or when stale
    if (!unity_obj_alive(gCachedGPC)) {
        gCachedGPC = NULL;
        gEngineApplied = NO;
        if (now - gLastFindTime >= 0.4) {
            gLastFindTime = now;
            gCachedGPC = find_object_of_type(typeObj_GPC);
            if (gCachedGPC) {
                [self appendLog:[NSString stringWithFormat:@"[MATCH] Found GamePlayCore @ %p (mode=%d)", gCachedGPC, gBotMode]];
            }
        }
    }

    if (!gCachedGPC) return;

    // Optional AutoTap Start Tile
    if (gAutoStartTile && m_SC_AutoStart && (now - gLastAutoStart) > 1.5) {
        uint8_t isPlaying = 0;
        if (fld_GPC_isPlaying) fn_field_get_value(gCachedGPC, fld_GPC_isPlaying, &isPlaying);
        if (!isPlaying) {
            Il2CppObject *sc = find_object_of_type(typeObj_SC);
            if (sc) {
                gLastAutoStart = now;
                Il2CppException *exc = NULL;
                fn_runtime_invoke(m_SC_AutoStart, sc, NULL, &exc);
                [self appendLog:@"[BOT] AutoTapTileStart triggered"];
            }
        }
    }

    if (gBotMode == 1) {
        // Mode 1: Native Amanotes Engine AutoPlay!
        uint8_t curAuto = 0;
        if (fld_GPC_isAuto) fn_field_get_value(gCachedGPC, fld_GPC_isAuto, &curAuto);
        if (!curAuto || !gEngineApplied) {
            [self applyEngineAutoPlay:gCachedGPC enabled:YES];
            gEngineApplied = YES;
        }
    } else if (gBotMode == 2) {
        // Mode 2: Stealth IL2CPP Auto-Perfect (_isAutoPlay = false)
        [self runStealthTick:gCachedGPC];
    } else {
        if (gEngineApplied) {
            [self applyEngineAutoPlay:gCachedGPC enabled:NO];
            gEngineApplied = NO;
        }
    }
}

// ============================================================================
// UI setup
// ============================================================================
- (void)start {
    [self ensureDefaultMenu];
    [self appendLog:@"[INIT] Canxelo MT3 IL2CPP Engine Bot v2 loaded"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self tryInstallUI];
    });
}

- (void)tryInstallUI {
    if (self.uiInstalled) return;
    UIWindow *win = [self activeKeyWindow];
    if (!win) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self tryInstallUI];
        });
        return;
    }
    self.uiInstalled = YES;

    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.frame = CGRectMake(14, 72, 44, 44);
    btn.layer.cornerRadius = 22;
    btn.backgroundColor = [UIColor colorWithRed:0.06 green:0.72 blue:0.51 alpha:0.92];
    [btn setTitle:@"CX" forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    [btn setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
    btn.layer.zPosition = 99999;
    [btn addTarget:self action:@selector(togglePanel) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [btn addGestureRecognizer:pan];
    [win addSubview:btn];
    self.toggleBtn = btn;

    CGFloat pw = MIN(330.0, win.bounds.size.width - 24.0);
    CGFloat ph = MIN(360.0, win.bounds.size.height - 90.0);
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

    // Start 60-120Hz CADisplayLink synced with Unity main thread
    self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(onDisplayLinkTick:)];
    [self.displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];

    self.hudTimer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer * _Nonnull timer) {
        if (!self.panelView.hidden && self.webView) {
            BOOL alive = unity_obj_alive(gCachedGPC);
            uint8_t isAuto = 0;
            if (alive && fld_GPC_isAuto) fn_field_get_value(gCachedGPC, fld_GPC_isAuto, &isAuto);
            NSString *json = [NSString stringWithFormat:@"{\"il2\":%d,\"match\":%d,\"auto\":\"%s\",\"hits\":%llu}",
                              gIl2cppReady?1:0, alive?1:0, alive ? (isAuto ? "TRUE" : "FALSE") : "-", gStealthHits];
            NSData *arr = [NSJSONSerialization dataWithJSONObject:@[json] options:0 error:nil];
            if (arr) {
                NSString *arg = [[NSString alloc] initWithData:arr encoding:NSUTF8StringEncoding];
                NSString *js = [NSString stringWithFormat:@"window.updateMTStats && window.updateMTStats((%@)[0]);", arg];
                [self.webView evaluateJavaScript:js completionHandler:nil];
            }
        }
    }];

    [self appendLog:@"[UI] CX IL2CPP menu ready (default: Mode 1 Engine AI)"];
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
        [win bringSubviewToFront:self.panelView];
        [win bringSubviewToFront:self.toggleBtn];
    }
}

- (void)reloadMenu {
    [self ensureDefaultMenu];
    [self.webView loadFileURL:[self menuFileURL] allowingReadAccessToURL:[self canxeloDirURL]];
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
    } else if ([cmd isEqualToString:@"setMode"]) {
        gBotMode = [body[@"mode"] intValue];
        gEngineApplied = NO;
        if (unity_obj_alive(gCachedGPC)) {
            [self applyEngineAutoPlay:gCachedGPC enabled:(gBotMode == 1)];
        }
        self.toggleBtn.backgroundColor = (gBotMode == 0)
            ? [UIColor colorWithRed:0.45 green:0.50 blue:0.60 alpha:0.88]
            : (gBotMode == 1
                ? [UIColor colorWithRed:0.06 green:0.72 blue:0.51 alpha:0.95]
                : [UIColor colorWithRed:0.95 green:0.25 blue:0.40 alpha:0.95]);
        [self appendLog:[NSString stringWithFormat:@"[MODE] Switched to %d (%s)",
                         gBotMode, gBotMode==0 ? "OFF" : (gBotMode==1 ? "Engine AI" : "Stealth IL2CPP")]];
    } else if ([cmd isEqualToString:@"setAutoStart"]) {
        gAutoStartTile = [body[@"enabled"] boolValue];
        [self appendLog:[NSString stringWithFormat:@"[BOT] AutoStart = %@", gAutoStartTile ? @"ON" : @"OFF"]];
    } else if ([cmd isEqualToString:@"openGM"]) {
        if (!gIl2cppReady) { [self appendLog:@"[GM] IL2CPP not ready"]; return; }
        Il2CppObject *gm = find_object_of_type(typeObj_GM);
        if (gm && m_GM_Show) {
            Il2CppException *exc = NULL;
            fn_runtime_invoke(m_GM_Show, gm, NULL, &exc);
            [self appendLog:[NSString stringWithFormat:@"[GM] ShowGM invoked (exc=%p)", exc]];
        } else {
            [self appendLog:[NSString stringWithFormat:@"[GM] GMTool instance=%p method=%p", gm, m_GM_Show]];
        }
    } else if ([cmd isEqualToString:@"openAppr"]) {
        if (!gIl2cppReady) { [self appendLog:@"[APPR] IL2CPP not ready"]; return; }
        Il2CppObject *ap = find_object_of_type(typeObj_Appr);
        if (ap) {
            Il2CppException *exc = NULL;
            if (m_Appr_Enable)   fn_runtime_invoke(m_Appr_Enable, ap, NULL, &exc);
            if (m_Appr_ShowCtrl) fn_runtime_invoke(m_Appr_ShowCtrl, ap, NULL, &exc);
            [self appendLog:[NSString stringWithFormat:@"[APPR] ApprovalProcessManager enabled @ %p", ap]];
        } else {
            [[NSUserDefaults standardUserDefaults] setInteger:1 forKey:@"gm_tool_approval_process"];
            [[NSUserDefaults standardUserDefaults] synchronize];
            [self appendLog:@"[APPR] Set gm_tool_approval_process=1 in UserDefaults (reopen app)"];
        }
    } else if ([cmd isEqualToString:@"dumpInfo"]) {
        NSMutableString *diag = [NSMutableString string];
        init_il2cpp(diag);
        BOOL alive = unity_obj_alive(gCachedGPC);
        uint8_t isAuto = 0, isPlay = 0;
        if (alive) {
            if (fld_GPC_isAuto)    fn_field_get_value(gCachedGPC, fld_GPC_isAuto, &isAuto);
            if (fld_GPC_isPlaying) fn_field_get_value(gCachedGPC, fld_GPC_isPlaying, &isPlay);
        }
        [self appendLog:[NSString stringWithFormat:@"[DUMP] %@ | GPC=%p alive=%d play=%d auto=%d hits=%llu long=%llu",
                         diag, gCachedGPC, alive, isPlay, isAuto, gStealthHits, gLongCompletes]];
    }
}

@end

__attribute__((constructor))
static void canxelo_magictiles_v2_entry(void) {
    @autoreleasepool {
        [[CanxeloHost sharedHost] start];
    }
}
