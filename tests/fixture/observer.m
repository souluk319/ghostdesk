// Samples what the user would notice until stdin closes: windows of one app on
// the main display, the foreground app and the pointer.
#import <Cocoa/Cocoa.h>
#import <dlfcn.h>
#import <poll.h>
// Stands in for the user: sends an event to the view window without moving the
// real pointer. x and y are points on the virtual display.
static void act(NSString *what, double x, double y, double toY) {
  int wid = 0;
  pid_t pid = 0;
  CGRect f = CGRectZero;
  for (NSDictionary *w in CFBridgingRelease(CGWindowListCopyWindowInfo(
           kCGWindowListOptionAll, kCGNullWindowID)))
    if ([w[@"kCGWindowName"] isEqual:@"Ghost Desk"] &&
        [w[@"kCGWindowLayer"] intValue] == 0) {
      wid = [w[@"kCGWindowNumber"] intValue];
      pid = [w[@"kCGWindowOwnerPID"] intValue];
      CGRectMakeWithDictionaryRepresentation(
          (__bridge CFDictionaryRef)w[@"kCGWindowBounds"], &f);
    }
  double k = f.size.width / 1920;
  BOOL right = [what isEqual:@"right"];
  int steps = 12;
  for (int i = 0; i < steps; i++) {
    BOOL last = i == steps - 1;
    int type = i == 0 ? 1 : last ? 2 : 6;
    if (right)
      type = i == 0 ? 3 : last ? 4 : 7;
    CGEventRef e;
    if ([what isEqual:@"key"]) {
      if (i && !last)
        continue;
      e = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)x, i == 0);
      CGEventSetFlags(e, 0);
    } else {
      if (i && !last && toY == y)
        continue;
      // From the bottom, so the title bar does not matter.
      NSPoint p = {x * k, (1200 - y - (toY - y) * MIN(i, steps - 2) / (steps - 2)) * k};
      NSEvent *n = [NSEvent mouseEventWithType:type location:p modifierFlags:0
          timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:wid
          context:nil eventNumber:1 clickCount:1 pressure:!last];
      e = CGEventCreateCopy(n.CGEvent);
      CGPoint local = {p.x, f.size.height - p.y};
      CGEventSetLocation(e, CGPointMake(f.origin.x + local.x, f.origin.y + local.y));
      CGEventSetIntegerValueField(e, 91, wid);
      CGEventSetIntegerValueField(e, 92, wid);
      void (*place)(CGEventRef, CGPoint) =
          dlsym(RTLD_DEFAULT, "CGEventSetWindowLocation");
      place(e, local);
    }
    CGEventPostToPid(pid, e);
    CFRelease(e);
    usleep(25000);
  }
}
int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc == 6) {
      // --act mouse|right|key X Y TOY
      act(@(argv[2]), atof(argv[3]), atof(argv[4]), atof(argv[5]));
      return 0;
    }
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
