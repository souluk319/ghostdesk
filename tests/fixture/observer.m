// Samples what the user would notice until stdin closes: windows of one app on
// the main display, the foreground app and the pointer.
#import <Cocoa/Cocoa.h>
#import <poll.h>
int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc == 4) {
      // --shot TITLE FILE: capture the window with this title.
      for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(
               kCGWindowListOptionAll, kCGNullWindowID)))
        if ([w[@"kCGWindowName"] isEqual:@(argv[2])] &&
            [w[@"kCGWindowLayer"] intValue] == 0) {
          execl("/usr/sbin/screencapture", "screencapture", "-x", "-o", "-l",
                [w[@"kCGWindowNumber"] stringValue].UTF8String, argv[3], NULL);
        }
      return 1;
    }
    CGRect screen = CGDisplayBounds(CGMainDisplayID());
    NSMutableDictionary *seen = [NSMutableDictionary dictionary];
    NSMutableSet *front = [NSMutableSet set];
    int samples = 0, moved = 0;
    CGPoint last = CGEventGetLocation((CGEventRef)CFAutorelease(CGEventCreate(NULL)));
    struct pollfd in = {0, POLLIN, 0};
    while (!poll(&in, 1, 4)) {
      @autoreleasepool {
        [NSRunLoop.currentRunLoop runUntilDate:NSDate.date];
        samples++;
        for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(
                 kCGWindowListOptionOnScreenOnly, kCGNullWindowID))) {
          CGRect r;
          CGRectMakeWithDictionaryRepresentation(
              (__bridge CFDictionaryRef)w[@"kCGWindowBounds"], &r);
          if ([w[@"kCGWindowOwnerName"] isEqual:@(argv[1])] &&
              [w[@"kCGWindowLayer"] intValue] < 20 && r.size.height > 40 &&
              CGRectIntersectsRect(r, screen)) {
            NSString *k = w[@"kCGWindowName"] ?: @"?";
            seen[k] = @([seen[k] intValue] + 1);
          }
        }
        [front addObject:NSWorkspace.sharedWorkspace.frontmostApplication
                             .localizedName ?: @"none"];
        CGPoint p = CGEventGetLocation((CGEventRef)CFAutorelease(CGEventCreate(NULL)));
        moved += !CGPointEqualToPoint(p, last);
        last = p;
      }
    }
    NSData *d = [NSJSONSerialization dataWithJSONObject:@{
      @"samples" : @(samples),
      @"seenOnMain" : seen,
      @"foreground" : front.allObjects,
      @"pointerMoves" : @(moved)
    } options:0 error:nil];
    fwrite(d.bytes, 1, d.length, stdout);
  }
}
