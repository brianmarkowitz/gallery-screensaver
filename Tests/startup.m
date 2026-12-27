#import "Gallery.m"

// Render offscreen and compare the actual pixels with the wall alone.
static NSData *pixels(GallerySaverView *saver, BOOL wallOnly) {
    NSBitmapImageRep *bitmap=galleryBitmap(640,360);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext=[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
    if(wallOnly) galleryDraw(nil,saver.bounds,saver.options,0);
    else [saver drawRect:saver.bounds];
    [NSGraphicsContext restoreGraphicsState];
    return [NSData dataWithBytes:bitmap.bitmapData length:bitmap.bytesPerRow*bitmap.pixelsHigh];
}

static BOOL clean(GallerySaverView *saver) {
    return [pixels(saver,NO) isEqualToData:pixels(saver,YES)];
}

static void settle(GallerySaverView *saver) {
    NSDate *deadline=[NSDate dateWithTimeIntervalSinceNow:5];
    while (saver.loading && deadline.timeIntervalSinceNow>0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
    assert(!saver.loading);
}

static NSEvent *key(NSEventType type, unichar character, unsigned short code, NSEventModifierFlags flags) {
    NSString *text=[NSString stringWithCharacters:&character length:1];
    return [NSEvent keyEventWithType:type location:NSZeroPoint modifierFlags:flags
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:0 context:nil
        characters:text charactersIgnoringModifiers:text isARepeat:NO keyCode:code];
}

// Deliver both halves of an ordinary arrow press directly to the isolated view.
static void arrow(GallerySaverView *saver, unichar character) {
    for (int up=0;up<2;up++) {
        NSEvent *event=key(up ? NSEventTypeKeyUp : NSEventTypeKeyDown,character,
                           character==NSLeftArrowFunctionKey ? 123 : 124,
                           NSEventModifierFlagNumericPad | NSEventModifierFlagFunction);
        if (up) [saver keyUp:event]; else [saver keyDown:event];
    }
}

static void expectPhoto(GallerySaverView *saver, NSString *name) {
    settle(saver);
    assert(saver.running && saver.current);
    NSSize expected=[[NSImage alloc] initWithContentsOfFile:name].size;
    NSSize actual=saver.current.size;
    assert(expected.width>0 && actual.width>0 && actual.width*expected.height==expected.width*actual.height);
}

static void navigation(GallerySaverView *saver) {
    // Print-1 is the landscape fixture from the startup tests. Give each of
    // the other two a distinct aspect ratio so we check the decoded photo.
    NSArray *names=@[@"Print-1.jpg",@"Print-2.jpg",@"Print-3.jpg"];
    for (int i=1;i<=2;i++) {
        NSBitmapImageRep *bitmap=galleryBitmap(32,32*i);
        memset(bitmap.bitmapData,255,bitmap.bytesPerRow*bitmap.pixelsHigh);
        NSData *jpeg=[bitmap representationUsingType:NSBitmapImageFileTypeJPEG properties:@{}];
        assert([jpeg writeToFile:names[i] atomically:YES]);
    }
    NSData *manifest=[NSJSONSerialization dataWithJSONObject:names options:0 error:nil];
    assert([manifest writeToFile:@"slides.json" atomically:YES]);
    NSEvent *right=key(NSEventTypeKeyDown,NSRightArrowFunctionKey,124,0);
    assert(![saver directionForKey:right]); // stopped
    GallerySaverView *preview=[[GallerySaverView alloc] initWithFrame:saver.bounds isPreview:YES];
    [preview startAnimation];
    assert(![preview directionForKey:right]);
    [preview stopAnimation];
    for (NSString *order in @[@"ordered",@"reverse",@"shuffle",@"randomStart"]) {
        NSDictionary *style=@{@"order":order,@"seconds":@60};
        NSData *settings=[NSJSONSerialization dataWithJSONObject:style options:0 error:nil];
        assert([settings writeToFile:@"style.json" atomically:YES]);
        [saver startAnimation];
        settle(saver);
        assert(![saver directionForKey:key(NSEventTypeKeyDown,' ',49,0)]);
        assert(![saver directionForKey:key(NSEventTypeKeyDown,NSUpArrowFunctionKey,126,0)]);
        assert(![saver directionForKey:key(NSEventTypeKeyDown,NSLeftArrowFunctionKey,123,NSEventModifierFlagShift)]);
        NSArray *cycle=[saver.slides valueForKey:@"lastPathComponent"];
        assert(cycle.count==3);
        if ([order isEqual:@"ordered"]) assert([cycle isEqual:names]);
        if ([order isEqual:@"reverse"]) assert([cycle isEqual:names.reverseObjectEnumerator.allObjects]);
        expectPhoto(saver,cycle[0]);
        saver.nextChange=NSProcessInfo.processInfo.systemUptime+2;
        arrow(saver,NSLeftArrowFunctionKey);
        expectPhoto(saver,cycle[2]);
        assert(saver.nextChange-NSProcessInfo.processInfo.systemUptime>55);
        arrow(saver,NSRightArrowFunctionKey);
        expectPhoto(saver,cycle[0]);
        arrow(saver,NSRightArrowFunctionKey);
        arrow(saver,NSRightArrowFunctionKey);
        expectPhoto(saver,cycle[2]);
        arrow(saver,NSLeftArrowFunctionKey);
        expectPhoto(saver,cycle[1]);
        saver.nextChange=0;
        [saver animateOneFrame];
        expectPhoto(saver,cycle[2]);
        [saver stopAnimation];
    }
    assert([@"{\"order\":\"ordered\"}" writeToFile:@"style.json" atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    assert([NSFileManager.defaultManager removeItemAtPath:names[1] error:nil]);
    [saver startAnimation];
    expectPhoto(saver,names[0]);
    arrow(saver,NSRightArrowFunctionKey);
    expectPhoto(saver,names[2]);
    arrow(saver,NSLeftArrowFunctionKey);
    expectPhoto(saver,names[0]);
    [saver stopAnimation];
    puts("Arrow navigation, wrapping, rapid taps, timer reset and missing photos passed.");
}

// Exercise the WallpaperAgent lifecycle without claiming real keyboard shortcuts.
@interface SessionProbe : GallerySaverView
@property(nonatomic) BOOL claimed;
@end
@implementation SessionProbe
- (BOOL)inSaverHost { return YES; }
- (NSRunningApplication *)playbackEngine { return nil; }
- (void)registerArrows { self.claimed=YES; }
- (void)removeShortcuts { _claimed=NO; [super removeShortcuts]; }
@end

static void sessionTiming(void) {
    NSRect rect=NSMakeRect(0,0,640,360);
    NSWindow *window=[[NSWindow alloc] initWithContentRect:rect styleMask:NSWindowStyleMaskBorderless
                                                   backing:NSBackingStoreBuffered defer:NO];
    SessionProbe *view=[[SessionProbe alloc] initWithFrame:rect isPreview:NO];
    window.contentView=view;
    [view startAnimation];
    assert(!view.claimed); // pre-rendered in Settings
    [GallerySaverView sessionStarted:nil];
    assert(view.claimed);
    [GallerySaverView sessionEnded:nil];
    assert(!view.claimed);
    [view stopAnimation];

    [GallerySaverView sessionStarted:nil]; // before init and before attachment
    SessionProbe *next=[[SessionProbe alloc] initWithFrame:rect isPreview:NO];
    [next startAnimation];
    assert(!next.claimed);
    window.contentView=next;
    assert(next.claimed);
    [GallerySaverView sessionEnded:nil];
    assert(!next.claimed);
    [next stopAnimation];
    [next startAnimation];
    assert(!next.claimed);
    [next stopAnimation];
    puts("Early and late session starts, pre-rendering, dismissal and restart passed.");
}

int main(void) { @autoreleasepool {
    [NSApplication sharedApplication];
    assert([galleryDirectory().path isEqualToString:NSFileManager.defaultManager.currentDirectoryPath]);
    NSData *manifest=[NSJSONSerialization dataWithJSONObject:@[@"Print-1.jpg"] options:0 error:nil];
    assert([manifest writeToFile:@"slides.json" atomically:YES]);
    GallerySaverView *saver=[[GallerySaverView alloc] initWithFrame:NSMakeRect(0,0,640,360) isPreview:NO];
    assert(saver && clean(saver));
    [saver startAnimation];
    assert(saver.loading && clean(saver));
    settle(saver);
    assert(!saver.current && clean(saver));
    assert([NSFileManager.defaultManager copyItemAtPath:@"Sample.jpg" toPath:@"Print-1.jpg" error:nil]);
    saver.nextChange=0;
    [saver animateOneFrame];
    settle(saver);
    assert(saver.current && !clean(saver));
    [saver stopAnimation];
    assert(clean(saver));

    [saver startAnimation];
    assert(clean(saver));
    settle(saver);
    assert(saver.current && !clean(saver));
    [saver stopAnimation];
    assert([NSFileManager.defaultManager removeItemAtPath:@"Print-1.jpg" error:nil]);
    [saver startAnimation];
    for(int pass=1;pass<=3;pass++){
        settle(saver);
        assert(!saver.current && clean(saver)==(pass<3));
        if(pass<3){
            double delay=saver.nextChange-NSProcessInfo.processInfo.systemUptime;
            assert(delay>0 && delay<=pass+.1);
            saver.nextChange=0;
            [saver animateOneFrame];
        }
    }
    assert([NSFileManager.defaultManager copyItemAtPath:@"Sample.jpg" toPath:@"Print-1.jpg" error:nil]);
    saver.nextChange=0;
    [saver animateOneFrame];
    assert(saver.loading && !clean(saver));
    settle(saver);
    assert(saver.current && !saver.failedLoads && !clean(saver));
    [saver stopAnimation];
    assert(clean(saver));
    puts("Startup, pending load, transient failure, recovery, restart and persistent failure passed.");
    navigation(saver);
    sessionTiming();
    return 0;
}}
