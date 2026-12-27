#import <Cocoa/Cocoa.h>

static NSColor *tone(unsigned hex, CGFloat a) {
    return [NSColor colorWithSRGBRed:((hex>>16)&255)/255. green:((hex>>8)&255)/255. blue:(hex&255)/255. alpha:a];
}
static void fill(NSRect r, unsigned hex, CGFloat a) {
    [tone(hex,a) setFill];
    NSRectFillUsingOperation(r, NSCompositingOperationSourceOver);
}
static void wash(NSRect r, unsigned a, unsigned b, CGFloat angle) {
    NSGradient *g=[[NSGradient alloc] initWithStartingColor:tone(a,1) endingColor:tone(b,1)];
    [g drawInRect:r angle:angle];
}
static void edge(NSRect r, CGFloat d, unsigned upper, unsigned lower) {
    fill(NSMakeRect(NSMinX(r),NSMaxY(r)-d,r.size.width,d),upper,1);
    fill(NSMakeRect(NSMinX(r),NSMinY(r),d,r.size.height),upper,1);
    fill(NSMakeRect(NSMaxX(r)-d,NSMinY(r),d,r.size.height),lower,1);
    fill(NSMakeRect(NSMinX(r),NSMinY(r),r.size.width,d),lower,1);
}
static NSString *galleryFrameName(NSUInteger index) {
    return @[@"charcoal",@"walnut",@"oak",@"brass",@"white"][index%5];
}

static CGFloat galleryValue(id value, CGFloat low, CGFloat high) {
    if (![value respondsToSelector:@selector(doubleValue)]) return 1;
    CGFloat v=[value doubleValue];
    return isfinite(v)?MIN(high, MAX(low,v)):1;
}

static inline unsigned char galleryChannel(float v) {
    return (unsigned char)fminf(255,fmaxf(0,v+0.5f));
}

static NSBitmapImageRep *galleryBitmap(int width,int height) {
    return [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:width pixelsHigh:height
        bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
        bytesPerRow:width*4 bitsPerPixel:32];
}

// Blur a rectangle by multiplying an independent falloff for each axis. Compute
// those ramps just once per row/column rather than blurring several full 5K layers.
typedef struct { float ambient, cast, contact; } GalleryRamp;
static inline float galleryFalloff(float distance,float radius) {
    float x=fmaxf(0,fminf(1,0.5f-distance/radius));
    return x*x*(3.f-2.f*x);
}
static GalleryRamp galleryRamp(CGFloat p, CGFloat lo, CGFloat hi, CGFloat u, BOOL horizontal) {
    float near=(lo-p)/u, far=(p-hi)/u;
    float a=horizontal?10:-22, b=horizontal?4:-7, c=horizontal?1:-2;
    return (GalleryRamp){galleryFalloff(fmaxf(near+a,far-a),82.f),
                         galleryFalloff(fmaxf(near+b,far-b),24.f),
                         galleryFalloff(fmaxf(near+c,far-c),5.f)};
}
static void galleryWall(NSRect bounds, NSRect rail, CGFloat unit, NSString *wall, BOOL flat) {
    unsigned light=0xede9e0, dark=0xb0aa9f;
    if ([wall isEqual:@"white"]) {light=0xffffff; dark=0xd0d1d2;}
    if ([wall isEqual:@"sage"]) {light=0xc5cebd; dark=0x778572;}
    if ([wall isEqual:@"graphite"]) {light=0x525454; dark=0x191a1b;}
    if ([wall isEqual:@"midnight"]) {light=0x30415a; dark=0x09101e;}
    CGFloat w=NSWidth(bounds),h=NSHeight(bounds);
    // Restrict the diffuse wall to a 1,280-pixel work surface. The photo, bevels and
    // materials still draw at native display resolution.
    CGFloat d=MIN(1,1280/MAX(w,h));
    int width=MAX(1,ceil(w*d)),height=MAX(1,ceil(h*d));
    NSBitmapImageRep *rep=galleryBitmap(width,height);
    GalleryRamp *xs=calloc(width,sizeof(GalleryRamp));
    if (!xs || !rep) { free(xs); wash(bounds,light,dark,-65); return; }
    float stepX=w/width, stepY=h/height, inv=1.f/hypot(w*.75,h*1.13);
    for(int x=0;x<width;x++) xs[x]=galleryRamp((x+.5f)*stepX,NSMinX(rail),NSMaxX(rail),unit,YES);
    uint32_t rng=1638;
    unsigned char *pixel=rep.bitmapData;
    for(int y=0;y<height;y++) {
        float py=h-(y+.5f)*stepY;
        GalleryRamp ys=galleryRamp(py,NSMinY(rail),NSMaxY(rail),unit,NO);
        float dy=(py-1.08*h)*inv;
        for(int x=0;x<width;x++) {
            float dx=((x+.5f)*stepX-.32*w)*inv;
            float p=dx*dx+dy*dy, shade=.56f*sqrtf(p)+.44f*p;
            float shadow=(1-.27f*xs[x].ambient*ys.ambient)*(1-.36f*xs[x].cast*ys.cast)*(1-.47f*xs[x].contact*ys.contact);
            if(flat) shadow=.6f+shadow*.4f;
            rng=1664525*rng+1013904223;
            float noise=((rng>>24)-127.f)*.024f;
            for(int i=16;i>=0;i-=8){
                float v=(light>>i)&255;
                *pixel++=galleryChannel((v+(((dark>>i)&255)-v)*shade+noise)*shadow);
            }
            *pixel++=255;
        }
    }
    free(xs);
    NSGraphicsContext.currentContext.imageInterpolation=NSImageInterpolationLow;
    CGContextDrawImage(NSGraphicsContext.currentContext.CGContext,bounds,rep.CGImage);
}

// Each rail gets the same species of wood, but its own long, irregular fibers.
static void galleryWood(CGContextRef c, CGFloat length, CGFloat depth, BOOL oak, unsigned seed) {
    const int width=1440,height=48;
    NSBitmapImageRep *rep=galleryBitmap(width,height);
    unsigned char *pixel=rep.bitmapData;
    if (!pixel) return;
    uint32_t rng=seed;
    for(int y=0;y<height;y++) {
        float band=0;
        for(int x=0;x<width;x++) {
            rng=1664525*rng+1013904223;
            float noise=(rng>>24)/255.f-.5f, t=x*.01f + seed;
            float fiber=y+.9f*sinf(t*.62f+y*.1f)+.6f*sinf(t*1.3f+y*.02f)+.45f*sinf(t*.29f);
            band=band*.96f+noise;
            float value=sinf(fiber*.8f)*4+sinf(fiber*1.9f+t*.2f)*3+cosf(fiber*.38f)*5+noise*13+band*2;
            *pixel++=galleryChannel((oak?205:110)+value);
            *pixel++=galleryChannel((oak?162:68)+value*.86f);
            *pixel++=galleryChannel((oak?110:42)+value*.71f);
            *pixel++=255;
        }
    }
    CGContextDrawImage(c,CGRectMake(0,0,length,depth),rep.CGImage);
}

static void galleryRail(NSRect rail, CGFloat unit, NSString *frame) {
    BOOL oak=[frame isEqual:@"oak"], wood=oak||[frame isEqual:@"walnut"];
    BOOL brass=[frame isEqual:@"brass"], white=[frame isEqual:@"white"];
    CGFloat depth=19*unit;
    if(wood){
        fill(rail,oak?0xb48d64:0x5d3723,1);
        CGContextRef c=NSGraphicsContext.currentContext.CGContext;
        CGContextSaveGState(c);
        CGContextTranslateCTM(c, NSMinX(rail),NSMinY(rail));
        for(int i=0;i<4;i++){
            CGFloat length=(i%2)?NSHeight(rail):NSWidth(rail);
            CGContextSaveGState(c);
            CGPoint miter[]={{0,0},{length,0},{length-depth,depth},{depth,depth}};
            CGContextAddLines(c,miter,4);
            CGContextClip(c);
            galleryWood(c,length,depth,oak,37+i*11);
            CGContextRestoreGState(c);
            CGContextTranslateCTM(c,length,0); CGContextRotateCTM(c,M_PI_2);
        }
        CGContextRestoreGState(c);
    } else if(brass) {
        NSGradient *gold=[[NSGradient alloc] initWithColors:@[tone(0xba904b,1),tone(0xf9e5b7,1),
            tone(0xc8a361,1),tone(0x97713a,1),tone(0xe5c387,1),tone(0x96703c,1)]];
        [gold drawInRect:rail angle:-32];
    } else if(white) wash(rail,0xfffef8,0xe3e1dd,-64);
    else wash(rail,0x3e3934,0x1c1a19,-64);
    unsigned lit=0x645f59, rim=0x141211, bevel=0x514d48, inset=0x151210;
    if(white){lit=0xffffff; rim=0xa8a59f; bevel=0xfffefb; inset=0xaba8a1;}
    if(brass){lit=0xffedcb; rim=0x583f1b; bevel=0xffe6b1; inset=0x795424;}
    if(wood){lit=oak?0xe7c89b:0x986442; rim=oak?0x765033:0x392316; bevel=lit; inset=rim;}
    edge(rail,1.5*unit,lit,rim);
    if(brass)edge(NSInsetRect(rail,4*unit,4*unit),1.4*unit,inset,lit);
    edge(NSInsetRect(rail,16*unit,16*unit),3*unit,inset,bevel);
}

static void galleryRecess(NSRect r, CGFloat u, int steps, CGFloat opacity) {
    for(int i=0;i<steps;i++){
        CGFloat ratio=1.-(CGFloat)i/steps, a=opacity*ratio*ratio;
        fill(NSMakeRect(NSMinX(r),NSMaxY(r)-(i+1)*u,NSWidth(r),u),0x211609,a);
        fill(NSMakeRect(NSMinX(r)+i*u,NSMinY(r),u,NSHeight(r)),0x211609,a*.72);
    }
}
static NSRect galleryDraw(NSImage *photo,NSRect bounds,NSDictionary *options,NSUInteger index) {
    CGFloat w=NSWidth(bounds),h=NSHeight(bounds), u=MIN(h,w)/1080.;
    if (!(u>0)) return NSZeroRect;
    NSString *frame=options[@"frame"],*matColor=options[@"mat"];
    if ([frame isEqual:@"cycle"]) frame=galleryFrameName(index);
    BOOL hasFrame=![frame isEqual:@"none"],hasMat=![matColor isEqual:@"none"];
    CGFloat zoom=galleryValue(options[@"size"],.65,1.1);
    CGFloat matFactor=hasMat?galleryValue(options[@"matWidth"],.5,1.6):0;
    CGFloat border=hasFrame?19:0;
    BOOL valid=photo.size.width>0 && photo.size.height>0;
    CGFloat scale=valid?MIN((w-u*(142+168*matFactor+2*border))/photo.size.width,
                            (h-u*(102+178*matFactor+2*border))/photo.size.height):0;
    // Reserve space for the frame, mat and weighted bottom, then scale together.
    CGFloat outerWidth=photo.size.width*scale+(168*matFactor+2*border)*u;
    CGFloat outerHeight=photo.size.height*scale+(178*matFactor+2*border)*u;
    if(valid)zoom=MIN(zoom,MIN((w-8*u)/outerWidth,(h-8*u)/(outerHeight+22*u)));
    CGFloat z=u*zoom;
    NSSize size=NSMakeSize(photo.size.width*scale*zoom,photo.size.height*scale*zoom);
    NSRect print=NSMakeRect((w-size.width)/2,(h-size.height)/2+(11+8*matFactor)*z,size.width,size.height);
    NSRect mat=NSInsetRect(print,-84*matFactor*z,-81*matFactor*z);
    mat.origin.y-=16*matFactor*z;mat.size.height+=16*matFactor*z;
    NSRect rail=NSInsetRect(mat,-border*z,-border*z);
    [NSGraphicsContext saveGraphicsState];
    NSRectClip(bounds);
    CGContextRef c=NSGraphicsContext.currentContext.CGContext;
    BOOL flipped=NSGraphicsContext.currentContext.isFlipped;
    CGContextTranslateCTM(c, NSMinX(bounds),flipped?NSMaxY(bounds):NSMinY(bounds));
    if(flipped) CGContextScaleCTM(c,1,-1);
    NSRect canvas=NSMakeRect(0,0,w,h);
    if (valid) {
        CGContextSaveGState(c);
        CGContextAddRect(c,canvas);
        CGContextAddRect(c,NSInsetRect(rail,1,1));
        CGContextEOClip(c);
    }
    galleryWall(canvas,valid?rail:NSMakeRect(-w*3,-h*3,0,0),z,options[@"wall"],!hasFrame);
    if(valid) {
        CGContextRestoreGState(c);
        if(hasFrame) {
            CGContextSaveGState(c);
            CGContextAddRect(c,rail);
            CGContextAddRect(c,NSInsetRect(mat,1,1));
            CGContextEOClip(c);
            galleryRail(rail,z,frame);
            CGContextRestoreGState(c);
        }
        if(hasMat){
            CGContextSaveGState(c);
            CGContextAddRect(c,mat);
            CGContextAddRect(c,NSInsetRect(print,1,1));
            CGContextEOClip(c);
            BOOL black=[matColor isEqual:@"black"];
            if(black)wash(mat,0x393836,0x222120,-67);
            else if([matColor isEqual:@"white"])wash(mat,0xffffff,0xf2f3f4,-67);
            else wash(mat,0xfaf7ef,0xeeeae1,-67);
            if(hasFrame)galleryRecess(mat,z,12,.2);
            edge(mat,1.4*z,black?0x121212:0x857f73,black?0x545454:0xcac5bc);
            edge(NSInsetRect(print,-3*z,-3*z),3*z,black?0x0d0c0c:0xb2ad9f,black?0x575656:0xfffdf9);
            CGContextRestoreGState(c);
        }
        NSGraphicsContext.currentContext.imageInterpolation=NSImageInterpolationHigh;
        [photo drawInRect:print fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1. respectFlipped:NO hints:nil];
        if(hasMat||hasFrame)galleryRecess(print,z,hasMat?6:10,.22);
    }
    [NSGraphicsContext restoreGraphicsState];
    if(!valid) return NSZeroRect;
    if(flipped)print.origin.y=h-NSMaxY(print);
    return NSOffsetRect(print,NSMinX(bounds),NSMinY(bounds));
}
