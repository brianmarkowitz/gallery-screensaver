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
    return 0;
}}
