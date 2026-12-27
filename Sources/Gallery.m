#import <ImageIO/ImageIO.h>
#import <ScreenSaver/ScreenSaver.h>
#import <QuartzCore/QuartzCore.h>
#import <os/log.h>
#import "Frame.h"
#import <Carbon/Carbon.h>

static NSURL *galleryDirectory(void) {
#ifdef GALLERY_TESTING
    return [NSURL fileURLWithPath:NSFileManager.defaultManager.currentDirectoryPath];
#else
    return [[[NSFileManager defaultManager] URLsForDirectory:NSPicturesDirectory inDomains:NSUserDomainMask].firstObject URLByAppendingPathComponent:@"Gallery Screen Saver"];
#endif
}
static id galleryJSON(NSURL *url) {
    NSData *data=[NSData dataWithContentsOfURL:url];
    return data?[NSJSONSerialization JSONObjectWithData:data options:0 error:nil]:nil;
}
static NSArray *galleryList(NSURL *dir, NSString *order) {
    NSURL *manifest=[dir URLByAppendingPathComponent:@"slides.json"];
    NSArray *names=galleryJSON(manifest);
    if(![names isKindOfClass:NSArray.class]) return @[];
    NSMutableArray *files=[NSMutableArray array];
    for(NSString *name in names) {
        if(![name isKindOfClass:NSString.class] || ![name.lastPathComponent isEqual:name] ||
           ![name hasPrefix:@"Print-"] || ![name hasSuffix:@".jpg"]) continue;
        [files addObject:[dir URLByAppendingPathComponent:name]];
    }
    if([order isEqual:@"reverse"]) return files.reverseObjectEnumerator.allObjects;
    if([order isEqual:@"shuffle"]) {
        for(NSUInteger n=files.count;n>1;n--)
            [files exchangeObjectAtIndex:n-1 withObjectAtIndex:arc4random_uniform((uint32_t)n)];
    }
    return files;
}
@interface GallerySaverView : ScreenSaverView {
    EventHotKeyRef leftKey, rightKey;
    EventHandlerRef shortcutHandler;
    NSRunningApplication *engine;
}
@property(nonatomic,copy) NSArray *slides;
@property(nonatomic,strong) NSImage *current;
@property(nonatomic,copy) NSDictionary *options;
@property(nonatomic) NSUInteger index, generation, serial, failedLoads;
@property(nonatomic) BOOL running, loading;
@property(nonatomic) NSInteger pendingSteps;
@property(nonatomic) NSTimeInterval nextChange;
@property(nonatomic,strong) NSWindow *settingsSheet;
- (void)step:(NSInteger)direction repeating:(BOOL)repeating;
@end
// A single full-screen view owns the shortcuts. The host can reuse its
// process across sessions, so never keep an old view alive here.
static __weak GallerySaverView *galleryCandidate;
static BOOL gallerySessionStarted;
@implementation GallerySaverView
- (instancetype)initWithFrame:(NSRect)rect isPreview:(BOOL)preview {
    if ((self=[super initWithFrame:rect isPreview:preview])) {
        self.animationTimeInterval=.25;
        self.wantsLayer=YES;
    }
    return self;
}
- (BOOL)isOpaque { return YES; }

// The system host can dismiss a saver before its view receives keyDown:.
// Reserve only these two shortcuts for the lifetime of full-screen playback.
static OSStatus galleryArrow(EventHandlerCallRef next, EventRef event, void *context) {
    EventHotKeyID shortcut;
    if(GetEventParameter(event,kEventParamDirectObject,typeEventHotKeyID,NULL,sizeof(shortcut),NULL,&shortcut)!=noErr ||
       shortcut.signature!='GNav') return eventNotHandledErr;
    GallerySaverView *saver=(__bridge GallerySaverView *)context;
    if(!saver.running || !saver.window || saver.isPreview) return eventNotHandledErr;
    [saver step:shortcut.id==1 ? -1 : 1 repeating:NO];
    return noErr;
}
// WallpaperAgent may announce playback before it creates the view, or
// pre-render full-size frames in Settings well before the session starts.
+ (void)load {
    @autoreleasepool {
        if(![NSProcessInfo.processInfo.processName hasPrefix:@"legacyScreenSaver"]) return;
        for(NSString *name in @[@"com.apple.screensaver.didstart",@"com.apple.screensaver.willstop",
                               @"com.apple.screensaver.didstop",@"com.apple.screensaver.previewdidstop",
                               @"com.apple.screenIsLocked"]) {
            SEL action=[name isEqual:@"com.apple.screensaver.didstart"] ? @selector(sessionStarted:) : @selector(sessionEnded:);
            [NSDistributedNotificationCenter.defaultCenter addObserver:self selector:action name:name object:nil
                                                   suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
        }
    }
}
+ (void)sessionStarted:(NSNotification *)note {
    gallerySessionStarted=YES;
    [galleryCandidate enableArrowsIfReady];
}
+ (void)sessionEnded:(NSNotification *)note {
    gallerySessionStarted=NO;
    [galleryCandidate removeShortcuts];
}
- (void)removeShortcuts {
    if(galleryCandidate==self) galleryCandidate=nil;
    if(leftKey) { UnregisterEventHotKey(leftKey); leftKey=NULL; }
    if(rightKey) { UnregisterEventHotKey(rightKey); rightKey=NULL; }
    if(shortcutHandler) { RemoveEventHandler(shortcutHandler); shortcutHandler=NULL; }
    engine=nil;
}
- (void)dealloc { [self removeShortcuts]; }
- (void)viewWillMoveToWindow:(NSWindow *)window {
    if(!window) [self removeShortcuts];
    [super viewWillMoveToWindow:window];
}
- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if(self.window && self.running) [self observeSession];
}
- (void)enableArrowsIfReady {
    if(galleryCandidate!=self || !self.running || self.isPreview || !self.window || shortcutHandler) return;
    if(gallerySessionStarted || (engine && !engine.terminated)) [self registerArrows];
}
- (void)registerArrows {
    EventTypeSpec type={kEventClassKeyboard,kEventHotKeyPressed};
    if(InstallApplicationEventHandler(galleryArrow,1,&type,(__bridge void *)self,&shortcutHandler)!=noErr) return;
    if(RegisterEventHotKey(kVK_LeftArrow,0,(EventHotKeyID){'GNav',1},GetApplicationEventTarget(),0,&leftKey) ||
       RegisterEventHotKey(kVK_RightArrow,0,(EventHotKeyID){'GNav',2},GetApplicationEventTarget(),0,&rightKey)) {
        [self removeShortcuts];
        return;
    }
    os_log(OS_LOG_DEFAULT,"Gallery arrow shortcuts ready");
}
- (BOOL)inSaverHost {
    return [NSProcessInfo.processInfo.processName hasPrefix:@"legacyScreenSaver"];
}
- (NSRunningApplication *)playbackEngine {
    if(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion>=14) return nil;
    return [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.ScreenSaver.Engine"].firstObject;
}
- (void)observeSession {
    if(self.isPreview || !self.window || ![self inSaverHost] || galleryCandidate==self) return;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        for(NSString *name in @[NSWorkspaceSessionDidResignActiveNotification,NSWorkspaceScreensDidSleepNotification])
            [NSWorkspace.sharedWorkspace.notificationCenter addObserver:GallerySaverView.class selector:@selector(sessionEnded:) name:name object:nil];
    });
    [galleryCandidate removeShortcuts];
    galleryCandidate=self;
    // Ventura runs a dedicated playback engine. Newer systems must signal didstart.
    engine=[self playbackEngine];
    [self enableArrowsIfReady];
}

- (void)startAnimation {
    [self removeShortcuts];
    self.generation++;
    self.running=YES;
    self.pendingSteps=0;
    self.failedLoads=0;
    self.nextChange=0;
    self.loading=NO;
    self.slides=nil;
    self.current=nil;
    self.index=0;
    self.serial=0;
    self.options=nil;
    [super startAnimation];
    if(!self.isPreview) [self.window makeFirstResponder:self];
    [self observeSession];
    [self setNeedsDisplay:YES];
    [self animateOneFrame];
}
- (void)stopAnimation {
    self.generation++;
    [self removeShortcuts];
    self.running=NO;
    self.pendingSteps=0;
    self.loading=NO;
    self.failedLoads=0;
    [super stopAnimation];
    self.slides=nil;
    self.current=nil;
}
// Only handle horizontal arrows in the running saver. Let the host handle
// all other input, including pointer movement and the normal lock screen.
- (BOOL)acceptsFirstResponder { return !self.isPreview; }
- (NSInteger)directionForKey:(NSEvent *)event {
    if(!self.running || self.isPreview) return 0;
    if(event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
                              NSEventModifierFlagControl | NSEventModifierFlagShift)) return 0;
    switch(event.keyCode) {
        case kVK_LeftArrow: return -1;
        case kVK_RightArrow: return 1;
        default: return 0;
    }
}
- (void)keyDown:(NSEvent *)event {
    NSInteger direction=[self directionForKey:event];
    if(!direction) { [super keyDown:event]; return; }
    [self step:direction repeating:event.isARepeat];
}
- (void)step:(NSInteger)direction repeating:(BOOL)repeating {
    // Keep quick taps during a decode, without letting auto-repeat build a backlog.
    if(repeating && self.pendingSteps) return;
    self.pendingSteps=MAX(-8,MIN(8,self.pendingSteps+direction));
    [self animateOneFrame];
}
- (void)keyUp:(NSEvent *)event {
    if(![self directionForKey:event]) [super keyUp:event];
}
- (void)animateOneFrame {
    if(engine.terminated) [GallerySaverView sessionEnded:nil];
    if(!self.running || self.loading) return;
    BOOL manual=self.pendingSteps!=0 && self.slides.count>0;
    if(!manual && NSProcessInfo.processInfo.systemUptime < self.nextChange) return;
    BOOL backwards=manual && self.pendingSteps<0;
    if(manual) self.pendingSteps+=backwards ? 1 : -1;
    self.loading=YES;
    NSUInteger version=self.generation, start=self.index;
    NSArray *old=self.slides;
    NSDictionary *prior=self.options;
    BOOL small=self.isPreview;
    __weak GallerySaverView *weakSelf=self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
        NSURL *dir=galleryDirectory();
        id style=manual ? prior : galleryJSON([dir URLByAppendingPathComponent:@"style.json"]);
        NSDictionary *options=[style isKindOfClass:NSDictionary.class]?style:@{};
        NSString *order=options[@"order"]?:@"randomStart";
        NSUInteger pos=start;
        NSArray *items=old;
        if(manual) {
            // index points just past the displayed slide. Stay in this deck
            // across manual wraparound so a shuffled order is reversible.
            pos=backwards ? (start+old.count-2)%old.count : start%old.count;
        } else if(!old.count || start>=old.count || ![prior isEqual:options]) {
            items=galleryList(dir,order);
            if(items.count && [order isEqual:@"randomStart"] && !old.count) {
                NSUInteger offset=arc4random_uniform((uint32_t)items.count);
                items=[[items subarrayWithRange:NSMakeRange(offset,items.count-offset)] arrayByAddingObjectsFromArray:[items subarrayWithRange:NSMakeRange(0,offset)]];
            }
            if(items.count>1 && [order isEqual:@"shuffle"] && [items.firstObject isEqual:old.lastObject]) {
                NSMutableArray *rotated=[items mutableCopy];
                [rotated exchangeObjectAtIndex:0 withObjectAtIndex:1];items=rotated;
            }
            pos=0;
            os_log(OS_LOG_DEFAULT,"Gallery slides=%lu, preview=%d, interval=%.1f",(unsigned long)items.count,small,[options[@"seconds"] doubleValue]?:30.);
        }
        NSImage *photo=nil;
        for(NSUInteger i=0;i<items.count && !photo;i++) { @autoreleasepool {
            NSURL *file=items[pos];
            NSUInteger next=pos+1;
            pos=backwards ? (pos+items.count-1)%items.count : next%items.count;
            CGImageSourceRef src=CGImageSourceCreateWithURL((__bridge CFURLRef)file,NULL);
            if(!src)continue;
            CGImageRef cg=CGImageSourceCreateThumbnailAtIndex(src,0,(__bridge CFDictionaryRef)@{(__bridge NSString*)kCGImageSourceCreateThumbnailFromImageAlways:@YES,(__bridge NSString*)kCGImageSourceCreateThumbnailWithTransform:@YES,(__bridge NSString*)kCGImageSourceThumbnailMaxPixelSize:small?@800:@5120,(__bridge NSString*)kCGImageSourceShouldCacheImmediately:@YES});
            CFRelease(src);
            if(cg){photo=[[NSImage alloc] initWithCGImage:cg size:NSZeroSize];CGImageRelease(cg);pos=next;}
        }}
        dispatch_async(dispatch_get_main_queue(),^{
            GallerySaverView *view=weakSelf;
            if(!view || view.generation!=version) return;
            view.loading=NO;
            view.index=pos;
            view.slides=photo?items:nil;
            view.options=options;
            if(manual) [view.layer removeAnimationForKey:@"galleryFade"];
            if(!manual && view.current && photo && [options[@"fade"] boolValue]){
                CATransition *fade=[CATransition animation];fade.type=kCATransitionFade;fade.duration=.85;
                [view.layer addAnimation:fade forKey:@"galleryFade"];
            }
            view.current=photo;
            NSTimeInterval delay;
            if(photo) {
                view.failedLoads=0;
                view.serial++;
                NSTimeInterval seconds=[options[@"seconds"] doubleValue]?:30;
                delay=small?5:MAX(5,MIN(3600,seconds));
            } else {
                // A sync or a waking disk can briefly leave the cache unreadable.
                view.pendingSteps=0;
                view.failedLoads++;
                delay=view.failedLoads<3 ? view.failedLoads : 5;
            }
            view.nextChange=NSProcessInfo.processInfo.systemUptime+delay;
            [view setNeedsDisplay:YES];
            if(view.pendingSteps) [view animateOneFrame];
        });
    });
}
- (void)drawRect:(NSRect)rect {
    NSRect imageRect=galleryDraw(self.current,self.bounds,self.options,self.serial?self.serial-1:0);
    if(!NSIsEmptyRect(imageRect) && self.serial<=3) {
        os_log(OS_LOG_DEFAULT,"Gallery drew slide %lu preview=%d canvas %.0f x %.0f",(unsigned long)self.serial,self.isPreview, NSWidth(self.bounds), NSHeight(self.bounds));
    }
    // macOS can draw this view before startAnimation or after stopAnimation.
    // Only completed, unsuccessful scans establish that there is nothing to show.
    if(self.running && !self.current && self.failedLoads>=3) {
        NSString *label=@"Choose photos in Gallery Settings";
        NSDictionary *attributes=@{NSFontAttributeName:[NSFont systemFontOfSize:MAX(7,NSHeight(self.bounds)/42)],NSForegroundColorAttributeName:NSColor.secondaryLabelColor};
        NSSize sz=[label sizeWithAttributes:attributes];
        [label drawAtPoint:NSMakePoint(NSMidX(self.bounds)-sz.width/2,NSMidY(self.bounds)-sz.height/2) withAttributes:attributes];
    }
}
- (BOOL)hasConfigureSheet {return YES;}
- (NSWindow *)configureSheet {
    if(self.settingsSheet)return self.settingsSheet;
    NSPanel *panel=[[NSPanel alloc] initWithContentRect:NSMakeRect(0,0,400,154) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    panel.title=@"Gallery";panel.releasedWhenClosed=NO;
    NSTextField *title=[NSTextField labelWithString:@"Gallery Settings"];
    title.font=[NSFont boldSystemFontOfSize:16]; title.frame=NSMakeRect(22,108,356,24);
    NSTextField *body=[NSTextField wrappingLabelWithString:@"Choose frames, adjust timing and mix photos from albums and folders in the Gallery Settings app."];
    body.frame=NSMakeRect(22,57,356,44);
    NSButton *open=[NSButton buttonWithTitle:@"Open Gallery Settings" target:self action:@selector(openEditor:)];
    open.keyEquivalent=@"\r"; open.frame=NSMakeRect(186,12,196,34);
    NSButton *close=[NSButton buttonWithTitle:@"Cancel" target:self action:@selector(closePanel:)];
    close.keyEquivalent=@"\033";close.frame=NSMakeRect(91,12,92,34);
    for(NSView *v in @[title,body,open,close]) [panel.contentView addSubview:v];
    self.settingsSheet=panel;return panel;
}
- (void)closePanel:(id)sender { [NSApp endSheet:self.settingsSheet]; }
- (void)openEditor:(id)sender {
    [self closePanel:sender];
    NSURL *user=[NSBundle bundleForClass:self.class].bundleURL;
    for(int i=0;i<3;i++)user=user.URLByDeletingLastPathComponent;
    NSURL *url=[user URLByAppendingPathComponent:@"Applications/Gallery Settings.app"];
    [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:^(NSRunningApplication *app,NSError *error) {
        if(error)os_log_error(OS_LOG_DEFAULT,"Gallery could not open settings: %ld",(long)error.code);
    }];
}
@end
