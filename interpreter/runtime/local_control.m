// Opt-in controls for a development-signed app under test. Commands are files
// in this app's own Documents directory, transferred by paired USB services.
// No listener, system input injection, external code or arbitrary selectors.
typedef struct TCFile TCFile;
extern char *getenv(const char *);
extern int snprintf(char *, unsigned long, const char *, ...);
extern int sscanf(const char *, const char *, ...);
extern int strcmp(const char *, const char *);
extern TCFile *tcFileOpen(const char *, const char *) __asm__("_fopen");
extern int fclose(TCFile *);
extern unsigned long tcFileRead(void *, unsigned long, unsigned long, TCFile *) __asm__("_fread");
extern int tcFilePrint(TCFile *, const char *, ...) __asm__("_fprintf");
extern int rename(const char *, const char *);
typedef void (*TCImplementation)(void);
typedef struct objc_method *TCMethod;
extern TCMethod class_getInstanceMethod(Class, SEL);
extern TCMethod class_getClassMethod(Class, SEL);
extern TCImplementation method_setImplementation(TCMethod, TCImplementation);

@interface NSObject (TCControlClass)
+ (Class)class;
@end
@interface NSProcessInfo : NSObject
+ (instancetype)processInfo;
- (double)systemUptime;
@end
@interface UIApplication : NSObject
+ (instancetype)sharedApplication;
- (void)setIdleTimerDisabled:(BOOL)disabled;
@end
@interface NSApplication (TCControlQueue)
+ (instancetype)sharedApplication;
- (NSWindow *)keyWindow;
- (void)postEvent:(NSEvent *)event atStart:(BOOL)atStart;
@end
@interface NSEvent (TCControlFields)
@property(weak) NSWindow *window;
@property NSInteger buttonNumber, clickCount;
@property unsigned short keyCode;
@property(copy) id characters, charactersIgnoringModifiers;
@end
static NSEvent *(*tcOriginalPoll)(id, SEL, unsigned long long, NSDate *, id, BOOL);
static CGPoint (*tcOriginalMouse)(id, SEL);
static CGPoint tcTestPoint;
static BOOL tcTestPointer;
static BOOL tcLeftHeld, tcRightHeld, tcKeptAwake;
static unsigned long long tcLastCommand, tcControlPolls;
static double tcLastControlRead;
static char tcControlPath[4096], tcReplyPath[4096], tcReplyTemp[4096];
#if TCI_TOUCH_CONTROLS
extern int TCTouchControlsTestAction(int action, double x, double y);
#endif

static CGPoint tcReadMouse(id object, SEL selector) {
    return tcTestPointer ? tcTestPoint : tcOriginalMouse(object, selector);
}
// A human trackpad action transfers pointer ownership back to the AppKit shim.
// Available without the test environment flag; it never installs a test hook.
CGPoint TCIReleaseAutomationPointer(void) {
    CGPoint point = [NSEvent mouseLocation];
    tcTestPointer = 0;
    return point;
}
static void tcControlReply(unsigned long long sequence, const char *status) {
    TCFile *file = tcFileOpen(tcReplyTemp, "w");
    if (!file) return;
    tcFilePrint(file, "%llu %s %llu\n", sequence, status, tcControlPolls);
    fclose(file);
    rename(tcReplyTemp, tcReplyPath);
}
static void tcReadControl(NSApplication *app) {
    ++tcControlPolls;
    double now = [[NSProcessInfo processInfo] systemUptime];
    if (now - tcLastControlRead < 0.05) return;
    tcLastControlRead = now;
    TCFile *file = tcFileOpen(tcControlPath, "r");
    if (!file) return;
    char line[160] = {0}, command[16] = {0};
    unsigned long count = tcFileRead(line, 1, sizeof(line) - 1, file);
    fclose(file);
    if (!count || count == sizeof(line) - 1 || line[0] < '0' || line[0] > '9') return;
    unsigned long long sequence = 0;
    double x = 0, y = 0;
    int consumed = 0;
    if (sscanf(line, "%llu %15s %lf %lf %n", &sequence, command, &x, &y, &consumed) != 4 ||
        !consumed || line[consumed] || sequence <= tcLastCommand) return;
    tcLastCommand = sequence;
    if (!__builtin_isfinite(x) || !__builtin_isfinite(y) || x < 0 || x > 1 || y < 0 || y > 1) {
        tcControlReply(sequence, "invalid_coordinates"); return;
    }
    if (!strcmp(command, "status")) { tcControlReply(sequence, "alive"); return; }
#if TCI_TOUCH_CONTROLS
    const char *uiActions[] = {"controls_show", "controls_hide", "controls_edit", "controls_done", "controls_menu", "controls_pick", "controls_move", "controls_revert", "controls_save", "control_key", "control_mouse", "control_move", "control_scroll", "control_char", "controls_wasd", "controls_bind", "controls_press", "controls_cloud", "cloud_qr", "cloud_cancel", "cloud_compare", "cloud_local", "perf_begin", "perf_end", "perf_motion", "cloud_download", "cloud_status", "full_pad", "panels_close", "pad_route", "audio_probe", "hud_toggle", "grid_snap", "edit_group", "edit_drag", "edit_size", "memory_status", "content_probe", "content_cancel", "middle_mouse", "mouse_status", "content_fetch", "layout_settings", "convert_probe", "window_geometry", "modal_status", "edit_pinch", "edit_copy", "render_status"};
    for (int i = 0; i < (int)(sizeof(uiActions) / sizeof(uiActions[0])); ++i) {
        if (!strcmp(command, uiActions[i])) {
            tcControlReply(sequence, TCTouchControlsTestAction(i + 1, x, y) ? "queued" : "control_rejected");
            return;
        }
    }
#endif
    NSUInteger type = 0;
    if (!strcmp(command, "move")) type = tcLeftHeld ? 6 : tcRightHeld ? 7 : 5;
    else if (!strcmp(command, "down")) type = 1;
    else if (!strcmp(command, "up")) type = 2;
    else if (!strcmp(command, "right_down")) type = 3;
    else if (!strcmp(command, "right_up")) type = 4;
    else { tcControlReply(sequence, "invalid_command"); return; }
    NSWindow *window = [app keyWindow];
    if (!window) { tcControlReply(sequence, "no_window"); return; }
    CGRect area = [window contentLayoutRect];
    if (area.size.width <= 0 || area.size.height <= 0) {
        tcControlReply(sequence, "empty_window"); return;
    }
    if (!tcKeptAwake) {
        UIApplication *application = [UIApplication sharedApplication];
        if (application) { [application setIdleTimerDisabled:1]; tcKeptAwake = 1; }
    }
    if (type == 1) tcLeftHeld = 1;
    if (type == 2) tcLeftHeld = 0;
    if (type == 3) tcRightHeld = 1;
    if (type == 4) tcRightHeld = 0;
    // Normalized screenshot coordinates use top-left; AppKit uses bottom-left.
    tcTestPoint = (CGPoint){x * area.size.width, (1 - y) * area.size.height};
    tcTestPointer = 1;
    NSEvent *event = [NSEvent new];
    event.type = type;
    event.window = window;
    event.locationInWindow = tcTestPoint;
    event.buttonNumber = (type == 3 || type == 4 || type == 7) ? 1 : 0;
    event.clickCount = 1;
    event.timestamp = now;
    [app postEvent:event atStart:0];
    tcControlReply(sequence, "queued");
}
static NSEvent *tcControlPoll(id object, SEL selector, unsigned long long mask,
                            NSDate *date, id mode, BOOL dequeue) {
    tcReadControl(object);
    NSEvent *event = tcOriginalPoll(object, selector, mask, date, mode, dequeue);
    // Real touch/trackpad input may follow an automated click. Keep the getter
    // aligned with the event being delivered instead of pinning it to that click.
    if (tcTestPointer && event.type >= 1 && event.type <= 7) tcTestPoint = event.locationInWindow;
    return event;
}
void TCReadLocalControlWhileStarting(void) {
    if(tcOriginalPoll && tcControlPath[0])tcReadControl([NSApplication sharedApplication]);
}
@interface TCLocalControl : NSObject
@end
@implementation TCLocalControl
+ (void)load {
    const char *enabled = getenv("TCI_LOCAL_CONTROL");
    const char *home = getenv("HOME");
    if (!enabled || strcmp(enabled, "1") || !home) return;
    if (snprintf(tcControlPath, sizeof(tcControlPath), "%s/Documents/TCI-control.in", home) >= (int)sizeof(tcControlPath) ||
        snprintf(tcReplyPath, sizeof(tcReplyPath), "%s/Documents/TCI-control.out", home) >= (int)sizeof(tcReplyPath) ||
        snprintf(tcReplyTemp, sizeof(tcReplyTemp), "%s/Documents/TCI-control.tmp", home) >= (int)sizeof(tcReplyTemp)) return;
    TCMethod poll = class_getInstanceMethod([NSApplication class],
        @selector(nextEventMatchingMask:untilDate:inMode:dequeue:));
    TCMethod mouse = class_getClassMethod([NSEvent class], @selector(mouseLocation));
    if (!poll || !mouse) return;
    // A restart must not replay the last mouse command from the previous run.
    TCFile *previous = tcFileOpen(tcControlPath, "r");
    if (previous) {
        char line[160] = {0};
        tcFileRead(line, 1, sizeof(line) - 1, previous);
        fclose(previous);
        if (line[0] >= '0' && line[0] <= '9') sscanf(line, "%llu", &tcLastCommand);
    }
    tcOriginalMouse = (void *)method_setImplementation(mouse, (TCImplementation)tcReadMouse);
    tcOriginalPoll = (void *)method_setImplementation(poll, (TCImplementation)tcControlPoll);
    tcControlReply(0, "ready");
}
@end
