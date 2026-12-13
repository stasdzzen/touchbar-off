#import <Cocoa/Cocoa.h>

static void render(NSString *path, int pixels, BOOL menu) {
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:pixels pixelsHigh:menu ? pixels * 18 / 20 : pixels bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap]];
    NSAffineTransform *scale = [NSAffineTransform transform];
    [scale scaleBy:pixels / (menu ? 20.0 : 1024.0)];
    [scale concat];
    NSString *source = menu ? @"assets/menu-icon.svg" : @"assets/app-icon.svg";
    NSImage *art = [[NSImage alloc] initWithContentsOfFile:source];
    if (!art) exit(1);
    NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
    [art drawInRect:menu ? NSMakeRect(0,0,20,18) : NSMakeRect(0,0,1024,1024)];
    [NSGraphicsContext restoreGraphicsState];
    NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (![png writeToFile:path atomically:YES]) { fprintf(stderr,"Не удалось записать PNG\n"); exit(1); }
}

int main(int argc, const char *argv[]) { @autoreleasepool {
    if (argc != 2) return 2;
    NSString *output = [NSString stringWithUTF8String:argv[1]];
    NSString *set = [output stringByAppendingPathComponent:@"AppIcon.iconset"];
    NSError *error = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtPath:set withIntermediateDirectories:YES attributes:nil error:&error]) { NSLog(@"%@",error); return 1; }
    for (NSNumber *value in @[@16,@32,@128,@256,@512]) {
        int n = value.intValue;
        render([set stringByAppendingPathComponent:[NSString stringWithFormat:@"icon_%dx%d.png",n,n]],n,NO);
        render([set stringByAppendingPathComponent:[NSString stringWithFormat:@"icon_%dx%d@2x.png",n,n]],n*2,NO);
    }
    render([output stringByAppendingPathComponent:@"MenuIcon.png"],20,YES);
    render([output stringByAppendingPathComponent:@"MenuIcon@2x.png"],40,YES);
    render([output stringByAppendingPathComponent:@"AppIcon.png"],1024,NO);
} return 0; }
