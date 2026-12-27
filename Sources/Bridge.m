#import "Bridge.h"
#import "Frame.h"
void drawGallery(NSImage *photo, NSRect rect, NSDictionary *options, NSInteger index) {
    galleryDraw(photo,rect,options,(NSUInteger)index);
}
