#import "mac.h"
#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <Carbon/Carbon.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <libproc.h>
#include <signal.h>
#include <stdlib.h>
#include <termios.h>
#include <time.h>
#include <util.h>

static NSMutableArray<NSData *> *g_events;
static NSDictionary *g_snapshot;
static NSMutableDictionary<NSNumber *, void (^)(NSDictionary *)> *g_waiting;
static uint64_t g_next_id = 1;
static bool g_secure_wanted = false;
static bool g_secure_held = false;
static NSMenu *g_dock_menu;

static NSString *text_of(const uint8_t *p, size_t n) {
    NSString *s = [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding];
    return s ? s : @"";
}

static id json_of(const uint8_t *p, size_t n) {
    if (n == 0) return nil;
    return [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:p length:n] options:0 error:nil];
}

void bungur_mac_wake(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!NSApp) return;
        NSEvent *e = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0
                                       timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0];
        if (e) [NSApp postEvent:e atStart:NO];
    });
}

static void push_event(NSDictionary *event) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
    if (!d) return;
    if (!g_events) g_events = [NSMutableArray array];
    [g_events addObject:d];
    bungur_mac_wake();
}

int64_t bungur_mac_next(uint8_t *buf, size_t cap) {
    NSData *d = g_events.firstObject;
    if (!d) return 0;
    if (d.length <= cap) {
        memcpy(buf, d.bytes, d.length);
        [g_events removeObjectAtIndex:0];
    }
    return (int64_t)d.length;
}

// MARK: windows

// Whether win is one that Blood draws, as opposed to a system panel.
static bool is_ours(NSWindow *win) {
    return win && [NSStringFromClass([win.delegate class]) isEqualToString:@"UiWinDelegate"];
}

static NSWindow *key_window(void) {
    NSWindow *w = NSApp.keyWindow;
    return is_ours(w) ? w : nil;
}

static NSWindow *window_named(uint64_t id) {
    NSString *name = [NSString stringWithFormat:@"bungur-%llu", id];
    for (NSWindow *w in NSApp.windows) if ([w.identifier isEqualToString:name]) return w;
    return nil;
}

// Files dropped on a window. The window library knows no drags, so its views are given these methods.

static NSArray<NSURL *> *dragged_files(id<NSDraggingInfo> drag) {
    return [drag.draggingPasteboard readObjectsForClasses:@[ NSURL.class ] options:@{NSPasteboardURLReadingFileURLsOnlyKey : @YES}];
}

static NSDragOperation drag_entered(NSView *view, SEL sel, id<NSDraggingInfo> drag) {
    (void)view; (void)sel;
    return (drag.draggingSourceOperationMask & NSDragOperationCopy) && dragged_files(drag).count ? NSDragOperationCopy : NSDragOperationNone;
}

static BOOL drag_dropped(NSView *view, SEL sel, id<NSDraggingInfo> drag) {
    (void)sel;
    NSMutableArray *paths = [NSMutableArray array];
    for (NSURL *u in dragged_files(drag)) if (u.path) [paths addObject:u.path];
    NSString *name = view.window.identifier;
    if (paths.count == 0 || ![name hasPrefix:@"bungur-"]) return NO;
    const NSPoint at = [view convertPoint:drag.draggingLocation fromView:nil];
    push_event(@{@"e" : @"drop", @"win" : @([name substringFromIndex:7].longLongValue), @"paths" : paths,
                 @"x" : @(at.x), @"y" : @(view.isFlipped ? at.y : view.bounds.size.height - at.y)});
    return YES;
}

static void take_drops(NSView *view) {
    static Class taking;
    if (!view) return;
    Class kind = object_getClass(view);
    if (!taking) {
        // A class of its own, because the library's may be NSView itself, which every view in the app shares.
        taking = objc_allocateClassPair(kind, "BungurDropView", 0);
        if (!taking) return;
        class_addMethod(taking, @selector(draggingEntered:), (IMP)drag_entered, "Q@:@");
        class_addMethod(taking, @selector(draggingUpdated:), (IMP)drag_entered, "Q@:@");
        class_addMethod(taking, @selector(performDragOperation:), (IMP)drag_dropped, "B@:@");
        objc_registerClassPair(taking);
    }
    if (kind != class_getSuperclass(taking)) return;
    object_setClass(view, taking);
    [view registerForDraggedTypes:@[ NSPasteboardTypeFileURL ]];
}

void bungur_mac_tag(uint64_t id) {
    for (NSWindow *w in NSApp.windows.reverseObjectEnumerator) {
        if (!is_ours(w) || [w.identifier hasPrefix:@"bungur-"]) continue;
        w.identifier = [NSString stringWithFormat:@"bungur-%llu", id];
        take_drops(w.contentView);
        return;
    }
}

int32_t bungur_mac_frame(uint64_t id, double *box, size_t n, int32_t set) {
    NSWindow *w = window_named(id);
    NSScreen *first = NSScreen.screens.firstObject;
    if (!w || !first || n < 4) return 0;
    const double top = NSMaxY(first.frame);
    if (!set) {
        const NSRect f = w.frame;
        box[0] = f.origin.x;
        box[1] = top - NSMaxY(f);
        box[2] = f.size.width;
        box[3] = f.size.height;
        return 1;
    }
    NSRect f = w.frame;
    if (box[2] > 0 && box[3] > 0) f.size = NSMakeSize(box[2], box[3]);
    f.origin = NSMakePoint(box[0], top - box[1] - f.size.height);
    // A place on a screen that is no longer there would hide the window.
    for (NSScreen *s in NSScreen.screens) {
        if (!NSIntersectsRect(s.visibleFrame, f)) continue;
        [w setFrame:f display:YES];
        return 1;
    }
    return 0;
}

void bungur_mac_front(uint64_t id) { [window_named(id) makeKeyAndOrderFront:nil]; }

void bungur_mac_sound(const uint8_t *path, size_t len, double volume) {
    static NSSound *playing;
    playing = [[NSSound alloc] initWithContentsOfFile:text_of(path, len) byReference:YES];
    playing.volume = (float)volume;
    [playing play];
}

// AppKit has no public way to blur behind a window by an amount; these two calls are what terminals use.
void bungur_mac_blur(int32_t on) {
    static int (*connection)(void);
    static int (*set_blur)(int, long, int);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        connection = dlsym(RTLD_DEFAULT, "CGSDefaultConnectionForThread");
        set_blur = dlsym(RTLD_DEFAULT, "CGSSetWindowBackgroundBlurRadius");
    });
    if (!connection || !set_blur) return;
    for (NSWindow *w in NSApp.windows) if (is_ours(w)) set_blur(connection(), w.windowNumber, on ? 80 : 0);
}

void bungur_mac_remain(uint64_t id) {
    NSWindow *w = window_named(id);
    w.collectionBehavior = (w.collectionBehavior & ~NSWindowCollectionBehaviorCanJoinAllSpaces) | NSWindowCollectionBehaviorMoveToActiveSpace;
}

void bungur_mac_hide_pointer(void) { [NSCursor setHiddenUntilMouseMoves:YES]; }

// The quick terminal's place and the application to go back to after it.

int32_t bungur_mac_area(int32_t which, double *box, size_t n) {
    NSScreen *first = NSScreen.screens.firstObject, *screen = which == 2 ? first : NSScreen.mainScreen;
    if (which == 1) {
        for (NSScreen *s in NSScreen.screens) if (NSMouseInRect(NSEvent.mouseLocation, s.frame, NO)) screen = s;
    }
    if (!first || !screen || n < 4) return 0;
    const NSRect f = screen.visibleFrame;
    box[0] = f.origin.x;
    box[1] = NSMaxY(first.frame) - NSMaxY(f);
    box[2] = f.size.width;
    box[3] = f.size.height;
    return 1;
}

static NSRunningApplication *g_previous;

void bungur_mac_note_front(void) {
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    g_previous = [front isEqual:NSRunningApplication.currentApplication] ? nil : front;
}

void bungur_mac_slide(uint64_t id, int32_t edge, double seconds, int32_t show) {
    static uint64_t g_slide;
    const uint64_t mine = ++g_slide;
    NSWindow *w = window_named(id);
    if (!w) return;
    if (!show && g_previous && !g_previous.terminated) {
        [NSApp yieldActivationToApplication:g_previous];
        [g_previous activateWithOptions:0];
    }
    if (!show) g_previous = nil;
    w.alphaValue = 1;
    if (seconds <= 0) return;
    const NSRect home = w.frame;
    NSRect away = home;
    if (edge == 0) away.origin.y += home.size.height;
    if (edge == 1) away.origin.y -= home.size.height;
    if (edge == 2) away.origin.x -= home.size.width;
    if (edge == 3) away.origin.x += home.size.width;
    // Above the menu bar for as long as it moves.
    w.level = NSPopUpMenuWindowLevel;
    if (show) {
        [w setFrame:away display:NO];
        w.alphaValue = 0;
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = seconds;
        context.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
        [w.animator setFrame:show ? home : away display:YES];
        w.animator.alphaValue = show ? 1 : 0;
    } completionHandler:^{
        if (mine != g_slide) return;
        [w setFrame:show ? home : away display:show != 0];
        w.alphaValue = show ? 1 : 0;
        w.level = NSFloatingWindowLevel;
    }];
}

// MARK: secure keyboard entry

static void apply_secure(void) {
    bool want = g_secure_wanted && NSApp.isActive;
    if (want == g_secure_held) return;
    OSStatus status = want ? EnableSecureEventInput() : DisableSecureEventInput();
    if (status == noErr) g_secure_held = want;
}

int32_t bungur_mac_secure(int32_t on) {
    g_secure_wanted = on != 0;
    apply_secure();
    return g_secure_held;
}

int32_t bungur_mac_state(void) {
    NSWindow *w = key_window();
    return (NSApp.isActive ? 1 : 0) | (w.level == NSFloatingWindowLevel ? 2 : 0)
        | ((w.styleMask & NSWindowStyleMaskFullScreen) ? 4 : 0) | (g_secure_held ? 8 : 0)
        | (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion || NSProcessInfo.processInfo.lowPowerModeEnabled ? 16 : 0);
}

// MARK: menus

// A menu whose keys belong to Blood, because the user can change them in the settings file. The menu shows
// them; the key itself goes to the terminal window, which looks it up. Keys marked fixed stay with macOS,
// and so does everything while a system panel is in front.
@interface BungurMenu : NSMenu
@end

@implementation BungurMenu
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (!is_ours(NSApp.keyWindow)) return [super performKeyEquivalent:event];
    NSString *typed = event.charactersIgnoringModifiers.lowercaseString;
    NSEventModifierFlags mask = NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl;
    // A sign such as ? already says that Shift was held.
    if (![typed isEqualToString:@"?"]) mask |= NSEventModifierFlagShift;
    for (NSInteger i = 0; i < self.numberOfItems; i++) {
        NSMenuItem *it = [self itemAtIndex:i];
        if (it.tag != 1 || !it.isEnabled || it.keyEquivalent.length == 0) continue;
        if ((event.modifierFlags & mask) == (it.keyEquivalentModifierMask & mask) && [it.keyEquivalent isEqualToString:typed]) {
            [self performActionForItemAtIndex:i];
            return YES;
        }
    }
    return NO;
}
@end

@interface BungurHooks : NSObject <NSApplicationDelegate>
@property(nonatomic, strong) id<NSApplicationDelegate> host;
- (void)bungurMenu:(NSMenuItem *)item;
- (void)bungurPick:(NSMenuItem *)item;
- (void)bungurLink:(NSButton *)button;
@end

static BungurHooks *g_hooks;

static NSMenu *build_menu(NSString *title, NSArray *items) {
    NSMenu *menu = [[BungurMenu alloc] initWithTitle:title];
    menu.autoenablesItems = NO;
    for (NSDictionary *d in items) {
        if (![d isKindOfClass:[NSDictionary class]]) continue;
        NSString *t = d[@"t"];
        if (!t) {
            [menu addItem:[NSMenuItem separatorItem]];
            continue;
        }
        NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:t action:nil keyEquivalent:d[@"k"] ?: @""];
        NSInteger m = [d[@"m"] integerValue];
        it.keyEquivalentModifierMask = ((m & 1) ? NSEventModifierFlagCommand : 0) | ((m & 2) ? NSEventModifierFlagShift : 0)
            | ((m & 4) ? NSEventModifierFlagOption : 0) | ((m & 8) ? NSEventModifierFlagControl : 0);
        it.enabled = ![d[@"off"] boolValue];
        it.state = [d[@"on"] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
        it.tag = [d[@"fixed"] boolValue] ? 1 : 0;
        if (d[@"sys"]) {
            it.action = NSSelectorFromString(d[@"sys"]);
        } else if (d[@"a"]) {
            it.action = @selector(bungurMenu:);
            it.target = g_hooks;
            it.representedObject = d[@"a"];
        }
        if (d[@"i"]) it.submenu = build_menu(t, d[@"i"]);
        [menu addItem:it];
        if ([d[@"role"] isEqual:@"services"]) {
            it.submenu = [[NSMenu alloc] initWithTitle:t];
            NSApp.servicesMenu = it.submenu;
        }
    }
    return menu;
}

static NSImage *dot_of(uint32_t rgb) {
    return [NSImage imageWithSize:NSMakeSize(12, 12) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [[NSColor colorWithSRGBRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(r, 1, 1)] fill];
        return YES;
    }];
}

// The items know their place, which is all that comes back.
static void prepare_popup(NSMenu *menu, NSArray *spec, NSString *path) {
    NSInteger n = 0;
    for (NSUInteger i = 0; i < spec.count; i++) {
        NSDictionary *d = spec[i];
        if (!d[@"t"]) continue;
        NSMenuItem *it = [menu itemAtIndex:(NSInteger)i];
        NSString *here = [path stringByAppendingFormat:@"%ld", (long)n++];
        if (d[@"c"]) it.image = dot_of([d[@"c"] unsignedIntValue]);
        if (d[@"f"]) {
            it.image = [NSWorkspace.sharedWorkspace iconForFile:d[@"f"]];
            it.image.size = NSMakeSize(16, 16);
        }
        if (d[@"i"]) {
            prepare_popup(it.submenu, d[@"i"], [here stringByAppendingString:@"."]);
            continue;
        }
        it.target = g_hooks;
        it.action = @selector(bungurPick:);
        it.representedObject = here;
    }
}

void bungur_mac_popup(uint64_t id, double x, double y, const uint8_t *json, size_t len) {
    NSArray *spec = json_of(json, len);
    NSView *view = window_named(id).contentView;
    if (![spec isKindOfClass:[NSArray class]] || !view || !g_hooks) return;
    NSMenu *menu = build_menu(@"", spec);
    prepare_popup(menu, spec, @"");
    // Showing it waits for the choice, so the click that asked for it is finished first.
    dispatch_async(dispatch_get_main_queue(), ^{
        [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(x, view.isFlipped ? y : view.bounds.size.height - y) inView:view];
    });
}

void bungur_mac_menu(const uint8_t *json, size_t len) {
    @autoreleasepool {
        NSDictionary *spec = json_of(json, len);
        if (![spec isKindOfClass:[NSDictionary class]] || !g_hooks) return;
        NSMenu *bar = [[NSMenu alloc] init];
        for (NSDictionary *d in spec[@"bar"]) {
            NSMenuItem *top = [[NSMenuItem alloc] init];
            top.submenu = build_menu(d[@"t"], d[@"i"]);
            [bar addItem:top];
            if ([d[@"role"] isEqual:@"window"]) NSApp.windowsMenu = top.submenu;
            if ([d[@"role"] isEqual:@"help"]) NSApp.helpMenu = top.submenu;
        }
        NSApp.mainMenu = bar;
        g_dock_menu = build_menu(@"", spec[@"dock"]);
    }
}

// MARK: app hooks

@implementation BungurHooks
- (BOOL)respondsToSelector:(SEL)sel {
    return [super respondsToSelector:sel] || [self.host respondsToSelector:sel];
}
- (id)forwardingTargetForSelector:(SEL)sel {
    return [self.host respondsToSelector:sel] ? self.host : nil;
}
- (void)bungurMenu:(NSMenuItem *)item {
    push_event(@{@"e" : @"menu", @"a" : item.representedObject});
}
- (void)bungurPick:(NSMenuItem *)item {
    push_event(@{@"e" : @"pick", @"n" : item.representedObject});
}
- (void)bungurLink:(NSButton *)button {
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:button.toolTip]];
}
- (NSMenu *)applicationDockMenu:(NSApplication *)sender {
    (void)sender;
    return g_dock_menu;
}
- (void)application:(NSApplication *)sender openURLs:(NSArray<NSURL *> *)urls {
    (void)sender;
    NSMutableArray *paths = [NSMutableArray array];
    for (NSURL *u in urls) if (u.isFileURL && u.path) [paths addObject:u.path];
    if (paths.count) push_event(@{@"e" : @"open", @"paths" : paths});
}
- (BOOL)applicationSupportsSecureRestorableState:(NSApplication *)app {
    (void)app;
    return YES;
}
- (void)becameActive:(NSNotification *)note {
    (void)note;
    apply_secure();
    push_event(@{@"e" : @"active"});
}
- (void)resignedActive:(NSNotification *)note {
    (void)note;
    apply_secure();
    push_event(@{@"e" : @"inactive"});
}
// Services: Finder hands over files, other apps may hand over paths as text.
- (void)serve:(NSPasteboard *)board tabs:(BOOL)tabs error:(NSString **)error {
    NSMutableArray *paths = [NSMutableArray array];
    id list = [board propertyListForType:@"NSFilenamesPboardType"];
    if ([list isKindOfClass:[NSArray class]]) {
        for (id p in list) if ([p isKindOfClass:[NSString class]]) [paths addObject:p];
    }
    if (paths.count == 0) {
        for (NSString *raw in [[board stringForType:NSPasteboardTypeString] componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            NSString *line = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if ([line hasPrefix:@"file://"]) line = [NSURL URLWithString:line].path ?: @"";
            if ([line hasPrefix:@"/"]) [paths addObject:line];
        }
    }
    if (paths.count) {
        push_event(@{@"e" : @"here", @"tabs" : @(tabs), @"paths" : paths});
    } else if (error) {
        *error = @"Could not load any text from the clipboard.";
    }
}
- (void)openTab:(NSPasteboard *)board userData:(NSString *)data error:(NSString **)error {
    (void)data;
    [self serve:board tabs:YES error:error];
}
- (void)openWindow:(NSPasteboard *)board userData:(NSString *)data error:(NSString **)error {
    (void)data;
    [self serve:board tabs:NO error:error];
}
@end

// The Shortcuts actions are in Swift, in a library of their own; a build without it has none.
static void attach_shortcuts(void) {
    NSString *path = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"BungurShortcuts.dylib"];
    void *lib = path ? dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL) : NULL;
    void (*attach)(void (*)(const char *, void (^)(const char *)), const char *(*)(void)) = lib ? dlsym(lib, "bungur_shortcuts_attach") : NULL;
    if (attach) attach(bungur_mac_request, bungur_mac_read);
}

void bungur_mac_start(void) {
    if (g_hooks || !NSApp) return;
    @autoreleasepool {
        g_hooks = [[BungurHooks alloc] init];
        g_hooks.host = NSApp.delegate;
        NSApp.delegate = g_hooks;
        NSApp.servicesProvider = g_hooks;
        // Holding a key repeats it instead of offering accents.
        [NSUserDefaults.standardUserDefaults registerDefaults:@{@"ApplePressAndHoldEnabled" : @NO}];
        static dispatch_source_t reload;
        signal(SIGUSR2, SIG_IGN);
        reload = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR2, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(reload, ^{ push_event(@{@"e" : @"reload"}); });
        dispatch_resume(reload);
        NSNotificationCenter *c = NSNotificationCenter.defaultCenter;
        [c addObserver:g_hooks selector:@selector(becameActive:) name:NSApplicationDidBecomeActiveNotification object:nil];
        [c addObserver:g_hooks selector:@selector(resignedActive:) name:NSApplicationDidResignActiveNotification object:nil];
        attach_shortcuts();
    }
}

// MARK: one-off requests

static void take_default_terminal(void) {
    NSURL *app = NSBundle.mainBundle.bundleURL;
    for (NSString *type in @[ @"com.apple.terminal.shell-script", @"public.unix-executable" ]) {
        UTType *t = [UTType typeWithIdentifier:type];
        if (t) [NSWorkspace.sharedWorkspace setDefaultApplicationAtURL:app toOpenContentType:t completionHandler:nil];
    }
}

static NSTextField *label_of(NSString *text, NSFont *font, NSColor *ink) {
    NSTextField *f = [NSTextField labelWithString:text];
    f.font = font;
    f.textColor = ink;
    return f;
}

static NSButton *link_of(NSString *title, NSString *url, BOOL plain) {
    NSButton *b = [NSButton buttonWithTitle:title target:g_hooks action:@selector(bungurLink:)];
    b.toolTip = url;
    if (plain) {
        b.bordered = NO;
        b.font = [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular];
    }
    return b;
}

@interface BungurAbout : NSWindow
@end
@implementation BungurAbout
- (void)cancelOperation:(id)sender { (void)sender; [self close]; }
@end

static void show_about(NSString *fallback) {
    static BungurAbout *win;
    if (!win) {
        NSString *site = @"https://github.com/adetxt/bungur";
        NSDictionary *info = NSBundle.mainBundle.infoDictionary;
        NSString *version = info[@"CFBundleShortVersionString"] ?: fallback;
        NSMutableArray *rows = [NSMutableArray array];
        void (^row)(NSString *, NSString *, NSString *) = ^(NSString *name, NSString *value, NSString *url) {
            NSView *what = url ? link_of(value, url, YES) : label_of(value, [NSFont monospacedSystemFontOfSize:11 weight:NSFontWeightRegular], NSColor.secondaryLabelColor);
            [rows addObject:@[ label_of(name, [NSFont systemFontOfSize:12], NSColor.labelColor), what ]];
        };
        row(@"Version", version, [site stringByAppendingFormat:@"/releases/tag/v%@", version]);
        row(@"Build", info[@"CFBundleVersion"] ?: version, nil);
        NSString *commit = info[@"BungurCommit"];
        if (commit.length) row(@"Commit", commit, [site stringByAppendingFormat:@"/commits/%@", commit]);
        NSGridView *facts = [NSGridView gridViewWithViews:rows];
        facts.rowSpacing = 4;
        [facts columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
        NSImageView *icon = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
        icon.imageScaling = NSImageScaleProportionallyUpOrDown;
        [icon.widthAnchor constraintEqualToConstant:128].active = YES;
        [icon.heightAnchor constraintEqualToConstant:128].active = YES;
        NSStackView *buttons = [NSStackView stackViewWithViews:@[ link_of(@"Docs", [site stringByAppendingString:@"#readme"], NO), link_of(@"GitHub", site, NO) ]];
        NSStackView *all = [NSStackView stackViewWithViews:@[ icon, label_of(@"Bungur", [NSFont boldSystemFontOfSize:22], NSColor.labelColor), facts, buttons ]];
        all.orientation = NSUserInterfaceLayoutOrientationVertical;
        all.spacing = 24;
        [all setCustomSpacing:8 afterView:icon];
        all.edgeInsets = NSEdgeInsetsMake(40, 32, 32, 32);
        win = [[BungurAbout alloc] initWithContentRect:NSMakeRect(0, 0, 320, 392)
                                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskFullSizeContentView
                                              backing:NSBackingStoreBuffered defer:NO];
        win.releasedWhenClosed = NO;
        win.titlebarAppearsTransparent = YES;
        win.titleVisibility = NSWindowTitleHidden;
        win.title = @"About Bungur";
        win.contentView = all;
        [win setContentSize:NSMakeSize(320, 392)];
        [win center];
    }
    win.appearance = key_window().appearance;
    [NSApp activateIgnoringOtherApps:YES];
    [win makeKeyAndOrderFront:nil];
}

int32_t bungur_mac_do(const uint8_t *op, size_t len) {
    @autoreleasepool {
        NSString *what = text_of(op, len);
        NSWindow *w = key_window();
        if ([what hasPrefix:@"about:"]) {
            show_about([what substringFromIndex:6]);
        } else if ([what isEqualToString:@"float"]) {
            w.level = w.level == NSFloatingWindowLevel ? NSNormalWindowLevel : NSFloatingWindowLevel;
        } else if ([what isEqualToString:@"cross"]) {
            // The window library's own cursor areas would bring back its cursor at every move.
            [w disableCursorRects];
            [NSCursor.crosshairCursor set];
        } else if ([what isEqualToString:@"uncross"]) {
            [w enableCursorRects];
            [w resetCursorRects];
        } else if ([what isEqualToString:@"zoom"]) {
            [w performZoom:nil];
        } else if ([what isEqualToString:@"fullscreen"]) {
            [w toggleFullScreen:nil];
        } else if ([what isEqualToString:@"show-hide"]) {
            if (NSApp.isActive && !NSApp.isHidden) {
                [NSApp hide:nil];
            } else {
                [NSApp unhide:nil];
                [NSApp activateIgnoringOtherApps:YES];
            }
        } else if ([what isEqualToString:@"activate"]) {
            [NSApp activateIgnoringOtherApps:YES];
        } else if ([what isEqualToString:@"default-terminal"]) {
            take_default_terminal();
        } else if ([what isEqualToString:@"bounce"]) {
            [NSApp requestUserAttention:NSInformationalRequest];
        } else if ([what isEqualToString:@"beep"]) {
            NSBeep();
        } else if ([what isEqualToString:@"next-window"] || [what isEqualToString:@"previous-window"]) {
            NSMutableArray<NSWindow *> *all = [NSMutableArray array];
            for (NSWindow *o in NSApp.orderedWindows) if (is_ours(o) && o.isVisible) [all addObject:o];
            if (all.count < 2) return 0;
            [([what isEqualToString:@"next-window"] ? all[1] : all.lastObject) makeKeyAndOrderFront:nil];
        } else {
            return 0;
        }
        return 1;
    }
}

void bungur_mac_style(int32_t appearance, int32_t p3, int32_t bare, double step_w, double step_h) {
    @autoreleasepool {
        NSAppearance *look = appearance == 1 ? [NSAppearance appearanceNamed:NSAppearanceNameAqua]
            : appearance == 2 ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua] : nil;
        for (NSWindow *w in NSApp.windows) {
            if (!is_ours(w)) continue;
            w.appearance = look;
            w.colorSpace = p3 ? NSColorSpace.displayP3ColorSpace : NSColorSpace.sRGBColorSpace;
            for (NSNumber *b in @[ @(NSWindowCloseButton), @(NSWindowMiniaturizeButton), @(NSWindowZoomButton) ])
                [w standardWindowButton:b.unsignedIntegerValue].hidden = bare == 1;
            // A native title bar lies above the content and shows the title; any other is only a clear strip over it.
            if ((bare == 2) == ((w.styleMask & NSWindowStyleMaskFullSizeContentView) != 0) && !(w.styleMask & NSWindowStyleMaskFullScreen)) {
                w.titlebarAppearsTransparent = bare != 2;
                w.titleVisibility = bare == 2 ? NSWindowTitleVisible : NSWindowTitleHidden;
                w.styleMask = bare == 2 ? w.styleMask & ~NSWindowStyleMaskFullSizeContentView : w.styleMask | NSWindowStyleMaskFullSizeContentView;
            }
            w.contentResizeIncrements = step_w > 0 && step_h > 0 ? NSMakeSize(step_w, step_h) : NSMakeSize(1, 1);
        }
    }
}

int32_t bungur_mac_copy(const uint8_t *plain, size_t plain_len, const uint8_t *html, size_t html_len) {
    @autoreleasepool {
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        [board clearContents];
        BOOL ok = [board setString:text_of(html, html_len) forType:NSPasteboardTypeHTML];
        if (plain_len) ok = [board setString:text_of(plain, plain_len) forType:NSPasteboardTypeString] && ok;
        return ok;
    }
}

int64_t bungur_mac_fonts(uint8_t *out, size_t cap) {
    NSFontManager *fonts = NSFontManager.sharedFontManager;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *family in fonts.availableFontFamilies) {
        if ([family hasPrefix:@"."]) continue;
        NSFont *font = [fonts fontWithFamily:family traits:0 weight:5 size:12];
        if (font && ([fonts traitsOfFont:font] & NSFixedPitchFontMask)) [names addObject:family];
    }
    NSData *text = [[names componentsJoinedByString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    if (text.length <= cap) memcpy(out, text.bytes, text.length);
    return (int64_t)text.length;
}

int64_t bungur_mac_zone(int64_t seconds) {
    time_t t = (time_t)seconds;
    struct tm local;
    return localtime_r(&t, &local) ? local.tm_gmtoff : 0;
}

int64_t bungur_mac_tty(int32_t fd, uint8_t *out, size_t cap) {
    char name[128];
    if (fd < 0 || ptsname_r(fd, name, sizeof name) != 0) return 0;
    size_t n = strlen(name);
    if (n > cap) return 0;
    memcpy(out, name, n);
    return (int64_t)n;
}

int64_t bungur_mac_font_chars(const uint8_t *name, size_t name_len, int32_t *out, size_t cap) {
    @autoreleasepool {
        NSString *wanted = [[NSString alloc] initWithBytes:name length:name_len encoding:NSUTF8StringEncoding];
        if (wanted.length == 0) return 0;
        // A family first, then a single font by its PostScript name.
        NSFont *font = [NSFontManager.sharedFontManager fontWithFamily:wanted traits:0 weight:5 size:12] ?: [NSFont fontWithName:wanted size:12];
        NSData *bits = font.coveredCharacterSet.bitmapRepresentation;
        const uint8_t *b = bits.bytes;
        size_t n = 0;
        int32_t start = -1, last = -1;
        // Plane 0 comes first without a number; every other plane follows a byte with its own.
        for (size_t at = 0; at + 8192 <= bits.length;) {
            int32_t plane = 0;
            if (at > 0) plane = b[at++];
            if (at + 8192 > bits.length) break;
            for (int32_t i = 0; i < 65536; i++) {
                if (!(b[at + (size_t)(i >> 3)] & (1 << (i & 7)))) continue;
                int32_t c = plane * 65536 + i;
                if (start >= 0 && c == last + 1) { last = c; continue; }
                if (start >= 0 && n + 2 <= cap) { out[n++] = start; out[n++] = last; }
                start = last = c;
            }
            at += 8192;
        }
        if (start >= 0 && n + 2 <= cap) { out[n++] = start; out[n++] = last; }
        return (int64_t)n;
    }
}

static int32_t first_character(NSString *s) {
    if (s.length == 0) return 0;
    unichar c = [s characterAtIndex:0];
    if (CFStringIsSurrogateHighCharacter(c) && s.length > 1) return (int32_t)CFStringGetLongCharacterForSurrogatePair(c, [s characterAtIndex:1]);
    return c;
}

int32_t bungur_mac_key(int32_t *out, size_t n) {
    NSEvent *e = NSApp.currentEvent;
    if (n < 5 || (e.type != NSEventTypeKeyDown && e.type != NSEventTypeKeyUp)) return 0;
    out[0] = e.keyCode;
    out[1] = first_character([e charactersByApplyingModifiers:0]);
    out[2] = first_character([e charactersByApplyingModifiers:NSEventModifierFlagShift]);
    out[3] = first_character(e.characters);
    out[4] = ((e.modifierFlags & NSEventModifierFlagShift) ? 1 : 0) | ((e.modifierFlags & NSEventModifierFlagOption) ? 2 : 0);
    return 1;
}

int32_t bungur_mac_right_option(void) { return (NSEvent.modifierFlags & 0x40) != 0; }

int64_t bungur_mac_folder(int32_t pid, uint8_t *out, size_t cap) {
    struct proc_vnodepathinfo info;
    if (proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, sizeof info) != sizeof info) return 0;
    size_t n = strnlen(info.pvi_cdir.vip_path, sizeof info.pvi_cdir.vip_path);
    if (n > cap) return 0;
    memcpy(out, info.pvi_cdir.vip_path, n);
    return (int64_t)n;
}

int32_t bungur_mac_hides_input(int32_t fd) {
    struct termios t;
    if (fd < 0 || tcgetattr(fd, &t) != 0) return 0;
    // Password prompts keep line editing and turn only the echo off.
    return (t.c_lflag & ICANON) && !(t.c_lflag & ECHO);
}

// MARK: applications and pictures

int64_t bungur_mac_apps(const uint8_t *path, size_t len, uint8_t *out, size_t cap) {
    @autoreleasepool {
        NSURL *url = [NSURL fileURLWithPath:text_of(path, len) isDirectory:YES];
        NSWorkspace *ws = NSWorkspace.sharedWorkspace;
        NSURL *first = [ws URLForApplicationToOpenURL:url];
        NSMutableArray *list = [NSMutableArray array];
        for (NSURL *app in [ws URLsForApplicationsToOpenURL:url]) {
            NSString *name = [NSFileManager.defaultManager displayNameAtPath:app.path];
            if ([name hasSuffix:@".app"]) name = name.stringByDeletingPathExtension;
            [list addObject:@{
                @"name" : name,
                @"path" : app.path,
                @"id" : [NSBundle bundleWithURL:app].bundleIdentifier ?: @"",
                @"first" : @([app isEqual:first])
            }];
        }
        NSData *d = [NSJSONSerialization dataWithJSONObject:list options:0 error:nil];
        if (d.length <= cap) memcpy(out, d.bytes, d.length);
        return (int64_t)d.length;
    }
}

static int32_t draw_picture(NSImage *image, uint8_t *rgba, size_t cap, int32_t px) {
    if (!image || px < 1 || px > 1024 || cap < (size_t)px * (size_t)px * 4) return 0;
    memset(rgba, 0, (size_t)px * (size_t)px * 4);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef cg = CGBitmapContextCreate(rgba, (size_t)px, (size_t)px, 8, (size_t)px * 4, space,
                                            (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!cg) return 0;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:cg flipped:NO];
    NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
    [image drawInRect:NSMakeRect(0, 0, px, px) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1];
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(cg);
    // Core Graphics leaves the colours multiplied by the alpha; the window library wants them plain.
    for (size_t i = 0; i < (size_t)px * (size_t)px * 4; i += 4) {
        unsigned a = rgba[i + 3];
        if (a == 0 || a == 255) continue;
        for (size_t k = 0; k < 3; k++) {
            unsigned v = (rgba[i + k] * 255u + a / 2) / a;
            rgba[i + k] = (uint8_t)(v > 255 ? 255 : v);
        }
    }
    return 1;
}

int32_t bungur_mac_decode(const uint8_t *data, size_t len, uint8_t *rgba, size_t cap, int32_t px) {
    @autoreleasepool {
        return draw_picture([[NSImage alloc] initWithData:[NSData dataWithBytes:data length:len]], rgba, cap, px);
    }
}

// MARK: scripting

void bungur_mac_snapshot(const uint8_t *json, size_t len) {
    @autoreleasepool {
        id s = json_of(json, len);
        g_snapshot = [s isKindOfClass:[NSDictionary class]] ? s : nil;
    }
}

// Hands a request to Blood. The answer comes on a later turn.
static void ask(NSDictionary *body, void (^done)(NSDictionary *)) {
    if (!g_waiting) g_waiting = [NSMutableDictionary dictionary];
    NSNumber *key = @(g_next_id++);
    g_waiting[key] = done;
    push_event(@{@"e" : @"script", @"id" : key, @"body" : body});
}

void bungur_mac_reply(uint64_t request, const uint8_t *json, size_t len) {
    @autoreleasepool {
        void (^done)(NSDictionary *) = g_waiting[@(request)];
        [g_waiting removeObjectForKey:@(request)];
        NSDictionary *answer = json_of(json, len);
        if (done) done([answer isKindOfClass:[NSDictionary class]] ? answer : @{});
    }
}

void bungur_mac_request(const char *json, void (^done)(const char *json)) {
    NSDictionary *body = json_of((const uint8_t *)json, strlen(json));
    void (^copy)(const char *) = [done copy];
    if (![body isKindOfClass:[NSDictionary class]]) {
        copy("{}");
        return;
    }
    ask(body, ^(NSDictionary *answer) {
        NSData *d = [NSJSONSerialization dataWithJSONObject:answer options:0 error:nil];
        NSString *s = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
        copy(s.UTF8String);
    });
}

const char *bungur_mac_read(void) {
    NSData *d = g_snapshot ? [NSJSONSerialization dataWithJSONObject:g_snapshot options:0 error:nil] : nil;
    NSString *s = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"{}";
    return s.UTF8String;
}

static bool scripts_on(void) { return [g_snapshot[@"scripts"] boolValue]; }

static NSArray<NSDictionary *> *all_of(NSString *kind) {
    NSArray *list = g_snapshot[kind];
    return scripts_on() && [list isKindOfClass:[NSArray class]] ? list : @[];
}

static NSDictionary *find_in(NSArray *list, NSString *ident) {
    for (NSDictionary *d in list) if ([d[@"id"] isEqual:ident]) return d;
    return nil;
}

static id refuse(NSScriptCommand *c, int number, NSString *why) {
    c.scriptErrorNumber = number;
    c.scriptErrorString = why;
    return nil;
}

static bool allowed(NSScriptCommand *c) {
    if (scripts_on()) return true;
    refuse(c, errAEEventNotPermitted, @"AppleScript is disabled by the macos-applescript configuration.");
    return false;
}

// Sends body to Blood and holds the script until it answers; give turns the answer into the result.
static id run_request(NSScriptCommand *c, NSDictionary *body, id (^give)(NSDictionary *answer)) {
    [c suspendExecution];
    ask(body, ^(NSDictionary *answer) {
        id result = nil;
        if ([answer[@"ok"] boolValue]) {
            result = give ? give(answer) : nil;
        } else {
            refuse(c, errAEEventFailed, answer[@"error"] ?: @"Bungur could not do that.");
        }
        [c resumeExecutionWithResult:result];
    });
    return nil;
}

static NSString *code_name(id value, NSDictionary<NSString *, NSString *> *names) {
    if (![value isKindOfClass:[NSNumber class]]) return nil;
    UInt32 v = [value unsignedIntValue];
    char c[5] = {(char)(v >> 24), (char)(v >> 16), (char)(v >> 8), (char)v, 0};
    return names[@(c)];
}

// Reads a `surface configuration` record; nil after a refusal.
static NSDictionary *configuration(NSScriptCommand *c) {
    id raw = c.evaluatedArguments[@"configuration"];
    if (!raw) return @{};
    if (![raw isKindOfClass:[NSDictionary class]]) return refuse(c, errAECoercionFail, @"configuration must be a surface configuration record.");
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    id size = raw[@"fontSize"];
    if (size) {
        if (![size isKindOfClass:[NSNumber class]]) return refuse(c, errAECoercionFail, @"font size must be a number.");
        double v = [size doubleValue];
        if (!isfinite(v) || v < 0) return refuse(c, errAECoercionFail, @"font size must be a positive number.");
        if (v > 0) out[@"fontSize"] = size;
    }
    for (NSArray *pair in @[ @[ @"workingDirectory", @"initial working directory" ], @[ @"command", @"command" ], @[ @"initialInput", @"initial input" ] ]) {
        id v = raw[pair[0]];
        if (!v) continue;
        if (![v isKindOfClass:[NSString class]]) return refuse(c, errAECoercionFail, [pair[1] stringByAppendingString:@" must be text."]);
        if ([v length]) out[pair[0]] = v;
    }
    if ([raw[@"waitAfterCommand"] isKindOfClass:[NSNumber class]]) out[@"waitAfterCommand"] = @([raw[@"waitAfterCommand"] boolValue]);
    NSMutableArray *env = [NSMutableArray array];
    for (id item in [raw[@"environmentVariables"] isKindOfClass:[NSArray class]] ? raw[@"environmentVariables"] : @[]) {
        NSRange eq = [item isKindOfClass:[NSString class]] ? [item rangeOfString:@"="] : NSMakeRange(NSNotFound, 0);
        if (eq.location == NSNotFound || eq.location == 0)
            return refuse(c, errAECoercionFail, [NSString stringWithFormat:@"environment variable \"%@\" must be in KEY=VALUE format.", item]);
        [env addObject:item];
    }
    out[@"environment"] = env;
    return out;
}

@interface BungurScriptItem : NSObject
@property(nonatomic, copy) NSString *ident;
+ (instancetype)with:(NSString *)ident;
+ (NSArray *)from:(NSArray<NSDictionary *> *)list;
@end
@interface BungurScriptWindow : BungurScriptItem
@end
@interface BungurScriptTab : BungurScriptItem
@end
@interface BungurScriptTerminal : BungurScriptItem
@end

@implementation BungurScriptItem
+ (instancetype)with:(NSString *)ident {
    if (![ident isKindOfClass:[NSString class]]) return nil;
    BungurScriptItem *it = [[self alloc] init];
    it.ident = ident;
    return it;
}
+ (NSArray *)from:(NSArray<NSDictionary *> *)list {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *d in list) {
        id it = [self with:d[@"id"]];
        if (it) [out addObject:it];
    }
    return out;
}
- (NSString *)id { return scripts_on() ? self.ident : @""; }
- (NSDictionary *)info { return nil; }
- (NSString *)title { return self.info[@"title"] ?: @""; }
- (NSString *)titleOverride { return self.info[@"override"] ?: @""; }
@end

static NSUniqueIDSpecifier *specifier(Class container, NSScriptObjectSpecifier *inside, NSString *key, NSString *ident) {
    NSScriptClassDescription *d = (NSScriptClassDescription *)[NSScriptClassDescription classDescriptionForClass:container];
    if (!scripts_on() || !d) return nil;
    return [[NSUniqueIDSpecifier alloc] initWithContainerClassDescription:d containerSpecifier:inside key:key uniqueID:ident];
}

static id by_id(NSArray<BungurScriptItem *> *list, NSString *ident) {
    for (BungurScriptItem *it in list) if ([it.ident isEqual:ident]) return it;
    return nil;
}

@implementation BungurScriptTerminal
- (NSDictionary *)info { return find_in(all_of(@"terminals"), self.ident); }
- (NSString *)workingDirectory { return self.info[@"cwd"] ?: @""; }
- (NSInteger)pid { return [self.info[@"pid"] integerValue]; }
- (NSString *)tty { return self.info[@"tty"] ?: @""; }
- (void)setTitleOverride:(NSString *)title {
    if (scripts_on()) ask(@{@"cmd" : @"set_title_override", @"terminal" : self.ident, @"title" : title ?: @""}, ^(NSDictionary *a) { (void)a; });
}
- (NSScriptObjectSpecifier *)objectSpecifier { return specifier([NSApplication class], nil, @"terminals", self.ident); }
- (id)handleSplit:(NSScriptCommand *)c {
    if (!allowed(c)) return nil;
    NSString *way = code_name(c.evaluatedArguments[@"direction"], @{@"BSrt" : @"right", @"BSlf" : @"left", @"BSdn" : @"down", @"BSup" : @"up"});
    if (!way) return refuse(c, errAEParamMissed, @"Missing or unknown split direction.");
    NSDictionary *config = configuration(c);
    if (!config) return nil;
    return run_request(c, @{@"cmd" : @"split", @"terminal" : self.ident, @"direction" : way, @"config" : config},
                       ^id(NSDictionary *a) { return [BungurScriptTerminal with:a[@"terminal"]]; });
}
- (id)handleFocus:(NSScriptCommand *)c { return allowed(c) ? run_request(c, @{@"cmd" : @"focus", @"terminal" : self.ident}, nil) : nil; }
- (id)handleClose:(NSScriptCommand *)c { return allowed(c) ? run_request(c, @{@"cmd" : @"close", @"terminal" : self.ident}, nil) : nil; }
@end

@implementation BungurScriptTab
- (NSDictionary *)info { return find_in(all_of(@"tabs"), self.ident); }
- (NSInteger)index { return [self.info[@"index"] integerValue]; }
- (BOOL)selected { return [self.info[@"selected"] boolValue]; }
- (BungurScriptTerminal *)focusedTerminal { return [BungurScriptTerminal with:self.info[@"focused"]]; }
- (NSArray *)terminals {
    NSPredicate *mine = [NSPredicate predicateWithFormat:@"tab == %@", self.ident];
    return [BungurScriptTerminal from:[all_of(@"terminals") filteredArrayUsingPredicate:mine]];
}
- (id)valueInTerminalsWithUniqueID:(NSString *)ident { return by_id(self.terminals, ident); }
- (void)setTitleOverride:(NSString *)title {
    if (scripts_on()) ask(@{@"cmd" : @"set_title_override", @"tab" : self.ident, @"title" : title ?: @""}, ^(NSDictionary *a) { (void)a; });
}
- (NSScriptObjectSpecifier *)objectSpecifier {
    NSString *win = self.info[@"window"];
    if (!win) return nil;
    return specifier([BungurScriptWindow class], [BungurScriptWindow with:win].objectSpecifier, @"tabs", self.ident);
}
- (id)handleSelect:(NSScriptCommand *)c { return allowed(c) ? run_request(c, @{@"cmd" : @"select_tab", @"tab" : self.ident}, nil) : nil; }
- (id)handleClose:(NSScriptCommand *)c { return allowed(c) ? run_request(c, @{@"cmd" : @"close_tab", @"tab" : self.ident}, nil) : nil; }
@end

@implementation BungurScriptWindow
- (NSDictionary *)info { return find_in(all_of(@"windows"), self.ident); }
- (NSArray *)tabs {
    NSPredicate *mine = [NSPredicate predicateWithFormat:@"window == %@", self.ident];
    return [BungurScriptTab from:[all_of(@"tabs") filteredArrayUsingPredicate:mine]];
}
- (id)valueInTabsWithUniqueID:(NSString *)ident { return by_id(self.tabs, ident); }
- (NSArray *)terminals {
    NSPredicate *mine = [NSPredicate predicateWithFormat:@"window == %@", self.ident];
    return [BungurScriptTerminal from:[all_of(@"terminals") filteredArrayUsingPredicate:mine]];
}
- (id)valueInTerminalsWithUniqueID:(NSString *)ident { return by_id(self.terminals, ident); }
- (BungurScriptTab *)selectedTab { return [BungurScriptTab with:self.info[@"selected"]]; }
- (NSScriptObjectSpecifier *)objectSpecifier { return specifier([NSApplication class], nil, @"scriptWindows", self.ident); }
- (id)handleActivate:(NSScriptCommand *)c { return allowed(c) ? run_request(c, @{@"cmd" : @"activate_window", @"window" : self.ident}, nil) : nil; }
- (id)handleClose:(NSScriptCommand *)c { return allowed(c) ? run_request(c, @{@"cmd" : @"close_window", @"window" : self.ident}, nil) : nil; }
@end

@interface NSApplication (BungurScripting)
@end
@implementation NSApplication (BungurScripting)
- (NSArray *)scriptWindows { return [BungurScriptWindow from:all_of(@"windows")]; }
- (id)valueInScriptWindowsWithUniqueID:(NSString *)ident { return by_id(self.scriptWindows, ident); }
- (BungurScriptWindow *)frontWindow { return self.scriptWindows.firstObject; }
- (NSArray *)terminals { return [BungurScriptTerminal from:all_of(@"terminals")]; }
- (id)valueInTerminalsWithUniqueID:(NSString *)ident { return by_id(self.terminals, ident); }
- (id)bungurPerformAction:(NSScriptCommand *)c {
    if (!allowed(c)) return nil;
    BungurScriptTerminal *t = c.evaluatedArguments[@"on"];
    if (![c.directParameter isKindOfClass:[NSString class]]) return refuse(c, errAEParamMissed, @"Missing action string.");
    if (![t isKindOfClass:[BungurScriptTerminal class]]) return refuse(c, errAEParamMissed, @"Missing terminal target.");
    return run_request(c, @{@"cmd" : @"perform_action", @"terminal" : t.ident, @"action" : c.directParameter},
                       ^id(NSDictionary *a) { return @([a[@"result"] boolValue]); });
}
- (id)bungurNewConfiguration:(NSScriptCommand *)c {
    NSDictionary *config = allowed(c) ? configuration(c) : nil;
    if (!config) return nil;
    return @{
        @"fontSize" : config[@"fontSize"] ?: @0, @"workingDirectory" : config[@"workingDirectory"] ?: @"",
        @"command" : config[@"command"] ?: @"", @"initialInput" : config[@"initialInput"] ?: @"",
        @"waitAfterCommand" : config[@"waitAfterCommand"] ?: @NO, @"environmentVariables" : config[@"environment"] ?: @[]
    };
}
- (id)bungurNewWindow:(NSScriptCommand *)c {
    NSDictionary *config = allowed(c) ? configuration(c) : nil;
    if (!config) return nil;
    return run_request(c, @{@"cmd" : @"new_window", @"config" : config}, ^id(NSDictionary *a) { return [BungurScriptWindow with:a[@"window"]]; });
}
- (id)bungurNewTab:(NSScriptCommand *)c {
    NSDictionary *config = allowed(c) ? configuration(c) : nil;
    if (!config) return nil;
    NSMutableDictionary *body = [@{@"cmd" : @"new_tab", @"config" : config} mutableCopy];
    BungurScriptWindow *w = c.evaluatedArguments[@"window"];
    if ([w isKindOfClass:[BungurScriptWindow class]]) body[@"window"] = w.ident;
    return run_request(c, body, ^id(NSDictionary *a) { return [BungurScriptTab with:a[@"tab"]]; });
}
@end

// Commands that name their terminal in a `to` parameter.
@interface BungurInputCommand : NSScriptCommand
@end
@implementation BungurInputCommand
- (NSDictionary *)body { return nil; }
- (NSString *)press { return [code_name(self.evaluatedArguments[@"action"], @{@"BIrl" : @"release"}) ?: @"press" copy]; }
- (NSString *)mods { return self.evaluatedArguments[@"modifiers"] ?: @""; }
- (id)performDefaultImplementation {
    if (!allowed(self)) return nil;
    BungurScriptTerminal *t = self.evaluatedArguments[@"terminal"];
    if (![t isKindOfClass:[BungurScriptTerminal class]]) return refuse(self, errAEParamMissed, @"Missing terminal target.");
    NSMutableDictionary *body = [self.body mutableCopy];
    if (!body) return refuse(self, errAEParamMissed, @"A parameter is missing or unknown.");
    body[@"terminal"] = t.ident;
    return run_request(self, body, nil);
}
@end

@interface BungurInputTextCommand : BungurInputCommand
@end
@implementation BungurInputTextCommand
- (NSDictionary *)body { return [self.directParameter isKindOfClass:[NSString class]] ? @{@"cmd" : @"input_text", @"text" : self.directParameter} : nil; }
@end

@interface BungurSendKeyCommand : BungurInputCommand
@end
@implementation BungurSendKeyCommand
- (NSDictionary *)body {
    if (![self.directParameter isKindOfClass:[NSString class]]) return nil;
    return @{@"cmd" : @"send_key", @"key" : self.directParameter, @"action" : self.press, @"modifiers" : self.mods};
}
@end

@interface BungurMouseButtonCommand : BungurInputCommand
@end
@implementation BungurMouseButtonCommand
- (NSDictionary *)body {
    NSString *b = code_name(self.directParameter, @{@"BMlf" : @"left", @"BMrt" : @"right", @"BMmd" : @"middle"});
    return b ? @{@"cmd" : @"send_mouse_button", @"button" : b, @"action" : self.press, @"modifiers" : self.mods} : nil;
}
@end

@interface BungurMousePositionCommand : BungurInputCommand
@end
@implementation BungurMousePositionCommand
- (NSDictionary *)body {
    id x = self.evaluatedArguments[@"x"], y = self.evaluatedArguments[@"y"];
    return x && y ? @{@"cmd" : @"send_mouse_position", @"x" : x, @"y" : y, @"modifiers" : self.mods} : nil;
}
@end

@interface BungurMouseScrollCommand : BungurInputCommand
@end
@implementation BungurMouseScrollCommand
- (NSDictionary *)body {
    id x = self.evaluatedArguments[@"x"], y = self.evaluatedArguments[@"y"];
    if (!x || !y) return nil;
    NSString *m = code_name(self.evaluatedArguments[@"momentum"], @{
        @"BWno" : @"none", @"BWbg" : @"began", @"BWch" : @"changed", @"BWen" : @"ended", @"BWcn" : @"cancelled",
        @"BWmb" : @"may_begin", @"BWst" : @"stationary"
    });
    return @{@"cmd" : @"send_mouse_scroll", @"x" : x, @"y" : y, @"precision" : @([self.evaluatedArguments[@"precision"] boolValue]), @"momentum" : m ?: @"none"};
}
@end
