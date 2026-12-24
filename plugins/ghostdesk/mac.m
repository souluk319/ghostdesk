#import <ApplicationServices/ApplicationServices.h>
#import <Cocoa/Cocoa.h>
@interface NSObject (VD)
- (id)initWithDescriptor:(id)x;
- (id)initWithWidth:(unsigned)w height:(unsigned)h refreshRate:(double)r;
- (BOOL)applySettings:(id)x;
- (unsigned)displayID;
- (void)setQueue:(dispatch_queue_t)x;
@end
#import <dlfcn.h>
#import <unistd.h>
static void check(BOOL ok, NSString *msg) {
  if (!ok) {
    fprintf(stderr, "%s\n", msg.UTF8String);
    exit(1);
  }
}
static void emit(NSDictionary *d) {
  NSData *data = [NSJSONSerialization dataWithJSONObject:d options:0 error:nil];
  fwrite(data.bytes, 1, data.length, stdout);
  puts("");
  fflush(stdout);
}
static id attr(id item, NSString *k) {
  CFTypeRef v = NULL;
  if (item)
    AXUIElementCopyAttributeValue((__bridge AXUIElementRef)item,
                                  (__bridge CFStringRef)k, &v);
  return CFBridgingRelease(v);
}
static id findRole(id u, NSString *r, int depth) {
  if (!u || depth > 9)
    return nil;
  if ([attr(u, @"AXRole") isEqual:r])
    return u;
  for (id c in attr(u, @"AXChildren")) {
    id match = findRole(c, r, depth + 1);
    if (match)
      return match;
  }
  return nil;
}
static BOOL trusted(void) {
  return AXIsProcessTrusted() && CGPreflightScreenCaptureAccess() &&
         CGPreflightPostEventAccess();
}
static void display(void) {
  check(trusted(), @"Missing Accessibility or Screen Recording. Run doctor.");
  check(NSScreen.screens.count == 1,
        @"Preview requires one display before start.");
  id desc = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
  [desc setQueue:dispatch_get_main_queue()];
  [desc setValuesForKeysWithDictionary:@{
    @"name" : @"GhostDesk",
    @"vendorID" : @1234,
    @"productID" : @9812,
    @"serialNum" : @992134,
    @"maxPixelsWide" : @1280,
    @"maxPixelsHigh" : @800,
    @"sizeInMillimeters" : [NSValue valueWithSize:NSMakeSize(320, 200)]
  }];
  __attribute__((objc_precise_lifetime)) id disp =
      [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:desc];
  id setting = [NSClassFromString(@"CGVirtualDisplaySettings") new];
  [setting setValue:@[ [[NSClassFromString(@"CGVirtualDisplayMode") alloc]
                        initWithWidth:1280
                               height:800
                          refreshRate:60] ]
             forKey:@"modes"];
  check([disp applySettings:setting], @"Cannot create display");
  [[NSRunLoop currentRunLoop]
      runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1]];
  unsigned did = [disp displayID];
  CGRect b = CGDisplayBounds(did);
  check(did && CGDisplayIsActive(did) && !CGDisplayIsInMirrorSet(did) &&
            !CGRectIntersectsRect(b, CGDisplayBounds(CGMainDisplayID())),
        @"Display not separate");
  emit(@{
    @"id" : @(did),
    @"x" : @(b.origin.x),
    @"y" : @(b.origin.y),
    @"width" : @(b.size.width),
    @"height" : @(b.size.height)
  });
  // The pipe closes even when the MCP host dies.
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    while (getchar() != EOF) {
    }
    exit(0);
  });
  [[NSRunLoop currentRunLoop] run];
}
static CGRect area(unsigned displayID) {
  check(displayID && CGDisplayIsActive(displayID) &&
            !CGDisplayIsInMirrorSet(displayID) &&
            displayID != CGMainDisplayID() && NSScreen.screens.count == 2,
        @"Display changed");
  for (NSScreen *s in NSScreen.screens)
    if ([s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] ==
            displayID &&
        [s.localizedName isEqual:@"GhostDesk"])
      return CGDisplayBounds(displayID);
  check(NO, @"Virtual display missing");
  return CGRectZero;
}
static void guard(pid_t pid) {
  NSRunningApplication *app =
      [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
  check(
      app && !app.terminated && !app.active &&
          NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier !=
              pid,
      @"Target missing or foreground");
}
static void launchNative(NSString *path) {
  NSURL *url = [NSURL fileURLWithPath:path isDirectory:YES];
  NSString *bundle = [NSBundle bundleWithURL:url].bundleIdentifier;
  check(bundle && ![NSRunningApplication
                       runningApplicationsWithBundleIdentifier:bundle]
                       .count,
        @"Not an app or already running");
  NSWorkspaceOpenConfiguration *cfg =
      [NSWorkspaceOpenConfiguration configuration];
  cfg.activates = NO;
  cfg.addsToRecentItems = NO;
  __block BOOL finished = NO;
  __block NSRunningApplication *owned = nil;
  [NSWorkspace.sharedWorkspace
      openApplicationAtURL:url
             configuration:cfg
         completionHandler:^(NSRunningApplication *app, NSError *err) {
           owned = app;
           finished = YES;
         }];
  NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:8];
  while (!finished && limit.timeIntervalSinceNow > 0)
    [NSRunLoop.currentRunLoop
        runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.04]];
  check(owned &&
            [owned.bundleURL.path.stringByResolvingSymlinksInPath isEqual:path],
        @"Unexpected app or launch timeout");
  emit(@{
    @"pid" : @(owned.processIdentifier),
    @"birth" : @(owned.launchDate.timeIntervalSince1970)
  });
}
static void collectButtons(id u, NSString *label, NSMutableArray *matches,
                           int depth, int *budget) {
  if (!u || depth > 18 || --(*budget) < 0)
    return;
  if ([attr(u, @"AXRole") isEqual:@"AXButton"] &&
      ([attr(u, @"AXTitle") isEqual:label] ||
       [attr(u, @"AXDescription") isEqual:label]))
    [matches addObject:u];
  for (id child in attr(u, @"AXChildren"))
    collectButtons(child, label, matches, depth + 1, budget);
}

static void operate(NSDictionary *q) {
  if (q[@"launch"]) {
    launchNative(q[@"launch"]);
    return;
  }

  pid_t pid = [q[@"pid"] intValue];
  unsigned did = [q[@"display"] unsignedIntValue];
  CGRect b = area(did);
  guard(pid);
  NSString *op = q[@"op"];
  id ax = CFBridgingRelease(AXUIElementCreateApplication(pid));
  NSRunningApplication *app =
      [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
  if (q[@"nativePath"])
    check([app.bundleURL.path.stringByResolvingSymlinksInPath
              isEqual:q[@"nativePath"]] &&
              fabs(app.launchDate.timeIntervalSince1970 -
                   [q[@"birth"] doubleValue]) < 0.001,
          @"App identity changed");
  if ([op isEqual:@"place"]) {
    NSArray *windows = attr(ax, @"AXWindows");
    check(windows.count == 1, @"Expected one new window");
    id w = windows[0];
    check(q[@"nativePath"] || [attr(w, @"AXTitle") hasPrefix:q[@"document"]],
          @"Unexpected document");
    CGPoint p = {b.origin.x + 48, b.origin.y + 62};
    CGSize size = {850, 530};
    AXValueRef s = AXValueCreate(kAXValueCGSizeType, &size),
               pos = AXValueCreate(kAXValueCGPointType, &p);
    if (!q[@"nativePath"])
      AXUIElementSetAttributeValue((__bridge AXUIElementRef)w, kAXSizeAttribute,
                                   s);
    AXError error = AXUIElementSetAttributeValue((__bridge AXUIElementRef)w,
                                                 kAXPositionAttribute, pos);
    CFRelease(s);
    CFRelease(pos);
    check(error == 0, @"Window move refused");
    usleep(120000);
  }
  unsigned wid = 0;
  CGRect r = CGRectZero;
  for (NSDictionary *i in CFBridgingRelease(CGWindowListCopyWindowInfo(
           kCGWindowListOptionOnScreenOnly, kCGNullWindowID))) {
    if ([i[@"kCGWindowOwnerPID"] intValue] != pid ||
        [i[@"kCGWindowLayer"] intValue] != 0)
      continue;
    CGRect v;
    if (!CGRectMakeWithDictionaryRepresentation(
            (__bridge CFDictionaryRef)i[@"kCGWindowBounds"], &v) ||
        v.size.width < 20 || v.size.height < 20)
      continue;
    check(!wid && CGRectContainsRect(b, v),
          @"Extra window or window outside GhostDesk");
    wid = [i[@"kCGWindowNumber"] unsignedIntValue];
    r = v;
  }
  check(wid && (!q[@"window"] || wid == [q[@"window"] unsignedIntValue]),
        @"Window missing or changed");
  NSMutableDictionary *res = [@{
    @"window" : @(wid),
    @"width" : @(r.size.width),
    @"height" : @(r.size.height)
  } mutableCopy];
  if (q[@"document"]) {
    NSArray *ws = attr(ax, @"AXWindows");
    check(ws.count == 1 && [attr(ws[0], @"AXTitle") hasPrefix:q[@"document"]],
          @"Document changed");
    id text = findRole(ws[0], @"AXTextArea", 0);
    NSMutableArray *lengths = [NSMutableArray array];
    for (id range in attr(text, @"AXSelectedTextRanges")) {
      CFRange v;
      if (AXValueGetValue((__bridge AXValueRef)range, kAXValueCFRangeType, &v))
        [lengths addObject:@(v.length)];
    }
    res[@"selectionLengths"] = lengths;
  }
  if ([op isEqual:@"press"]) {
    NSArray *windows = attr(ax, @"AXWindows");
    check(windows.count == 1, @"Expected one window");
    NSMutableArray *matches = [NSMutableArray array];
    int budget = 2000;
    collectButtons(windows[0], q[@"label"], matches, 0, &budget);
    check(matches.count == 1 && budget >= 0,
          @"Expected one unambiguous button");
    guard(pid);
    check(AXUIElementPerformAction((__bridge AXUIElementRef)matches[0],
                                   kAXPressAction) == 0,
          @"Button press refused");
  }
  if ([op isEqual:@"quit"]) {
    check([attr(ax, @"AXWindows") count] == 1,
          @"Extra windows, leaving app open");
    guard(pid);
    check([app terminate], @"Quit request refused");
  }
  if ([op isEqual:@"drag"] || [op isEqual:@"click"]) {
    void (*setPoint)(CGEventRef, CGPoint) =
        dlsym(RTLD_DEFAULT, "CGEventSetWindowLocation");
    check(setPoint != NULL, @"Targeted coordinates unsupported");
    int steps = [op isEqual:@"drag"] ? 22 : 0;
    double x = [q[@"x"] doubleValue], y = [q[@"y"] doubleValue];
    double dx = [q[@"toX"] doubleValue] - x, dy = [q[@"toY"] doubleValue] - y;
    BOOL command = [q[@"command"] boolValue];
    pid_t fg =
        NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    for (int i = 0; i <= steps + 1; i++) {
      guard(pid);
      area(did);
      check(
          NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier ==
              fg,
          @"Foreground changed");
      double t = steps ? MIN(i, steps) / (double)steps : 0;
      CGPoint point = CGPointMake(x + dx * t, y + dy * t);
      check(point.x >= 0 && point.y >= 32 && point.x < r.size.width &&
                point.y < r.size.height,
            @"Outside window content");
      int type = i == 0 ? 1 : i == steps + 1 ? 2 : 6;
      NSEvent *ne = [NSEvent
          mouseEventWithType:type
                    location:NSMakePoint(point.x, r.size.height - point.y)
               modifierFlags:command ? NSEventModifierFlagCommand : 0
                   timestamp:NSProcessInfo.processInfo.systemUptime
                windowNumber:wid
                     context:nil
                 eventNumber:1
                  clickCount:1
                    pressure:type == 2 ? 0 : 1];
      CGEventRef e = CGEventCreateCopy(ne.CGEvent);
      CGEventSetLocation(
          e, CGPointMake(r.origin.x + point.x, r.origin.y + point.y));
      CGEventSetIntegerValueField(e, kCGMouseEventWindowUnderMousePointer, wid);
      CGEventSetIntegerValueField(
          e, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, wid);
      CGEventSetFlags(e, command ? kCGEventFlagMaskCommand : 0);
      setPoint(e, point);
      CGEventPostToPid(pid, e);
      CFRelease(e);
      usleep(21500);
    }
    guard(pid);
  }
  emit(res);
}
int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc != 2)
      return 2;
    @try {
      NSString *arg = @(argv[1]);
      if ([arg isEqual:@"doctor"])
        emit(@{
          @"accessibility" : @(AXIsProcessTrusted()),
          @"capture" : @(CGPreflightScreenCaptureAccess()),
          @"post" : @(CGPreflightPostEventAccess()),
          @"displayAPI" : @(NSClassFromString(@"CGVirtualDisplay") != nil),
          @"windowCoordinates" :
              @(dlsym(RTLD_DEFAULT, "CGEventSetWindowLocation") != NULL),
          @"screens" : @(NSScreen.screens.count),
          @"textEditRunning" : @(
              [NSRunningApplication
                  runningApplicationsWithBundleIdentifier:@"com.apple.TextEdit"]
                  .count > 0)
        });
      else if ([arg isEqual:@"display"])
        display();
      else
        operate([NSJSONSerialization
            JSONObjectWithData:[arg dataUsingEncoding:4]
                       options:0
                         error:nil]);
    } @catch (NSException *e) {
      check(NO, e.name);
    }
  }
}
