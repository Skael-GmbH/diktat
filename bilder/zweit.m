// zweit <Breite> <Hoehe> <Sekunden> <oben|rechts> [haupt]: haengt so lange einen zweiten Bildschirm an. Private Schnittstelle, nur fuer Test-Macs.
#import <Cocoa/Cocoa.h>
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned)w height:(unsigned)h refreshRate:(double)r;
@end
@interface CGVirtualDisplaySettings : NSObject
@property unsigned hiDPI; @property(retain) NSArray *modes;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property(retain) dispatch_queue_t queue; @property(retain) NSString *name; @property unsigned maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum; @property CGSize sizeInMillimeters;
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)d; - (BOOL)applySettings:(CGVirtualDisplaySettings *)s; @property(readonly) unsigned displayID;
@end
int main(int n, char **a) { @autoreleasepool {
  unsigned w = atoi(a[1]), h = atoi(a[2]); CGDirectDisplayID first = CGMainDisplayID(); CGRect f = CGDisplayBounds(first);
  CGVirtualDisplayDescriptor *d = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
  d.queue = dispatch_get_main_queue(); d.name = @"Zweit"; d.maxPixelsWide = w; d.maxPixelsHigh = h; d.sizeInMillimeters = CGSizeMake(600, 340); d.productID = 1; d.vendorID = 2; d.serialNum = 3;
  CGVirtualDisplay *v = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
  CGVirtualDisplaySettings *s = [NSClassFromString(@"CGVirtualDisplaySettings") new]; s.hiDPI = 0;
  s.modes = @[[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:w height:h refreshRate:60]];
  if (!v || ![v applySettings:s]) { puts("zweit: geht hier nicht"); return 1; }
  sleep(1); CGDisplayConfigRef c; CGBeginDisplayConfiguration(&c); BOOL main2 = n > 5, up = !strcmp(a[4], "oben");
  int x = up ? ((int)f.size.width - (int)w) / 2 : (int)f.size.width, y = up ? -(int)h : 0;
  if (main2) { CGConfigureDisplayOrigin(c, v.displayID, 0, 0); CGConfigureDisplayOrigin(c, first, -x, -y); } else CGConfigureDisplayOrigin(c, v.displayID, x, y);
  CGCompleteDisplayConfiguration(c, kCGConfigureForSession); sleep(1);
  CGRect b = CGDisplayBounds(v.displayID), o = CGDisplayBounds(first);
  printf("zweit: %.0f %.0f %.0f %.0f, erster: %.0f %.0f %.0f %.0f\n", b.origin.x, b.origin.y, b.size.width, b.size.height, o.origin.x, o.origin.y, o.size.width, o.size.height); fflush(stdout);
  [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:atof(a[3])]];
} return 0; }
