#import <ApplicationServices/ApplicationServices.h>
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
@interface NSObject (VD)
- (id)initWithDescriptor:(id)x;
- (id)initWithWidth:(unsigned)w height:(unsigned)h refreshRate:(double)r;
- (BOOL)applySettings:(id)x;
- (unsigned)displayID;
- (void)setQueue:(dispatch_queue_t)x;
@end
#import <dlfcn.h>
#import <objc/runtime.h>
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
// Windows that a launched app opens later would show on the main display.
// Move each one as soon as it is reported, unless the user took the app over.
static void moveNewWindow(AXObserverRef o, AXUIElementRef w, CFStringRef n,
                          void *display) {
  pid_t pid = 0;
  AXUIElementGetPid(w, &pid);
  CGRect b = CGDisplayBounds((unsigned)(uintptr_t)display), now = CGRectZero;
  id pos = attr((__bridge id)w, @"AXPosition");
  if (pos)
    AXValueGetValue((__bridge AXValueRef)pos, kAXValueCGPointType, &now.origin);
  if ([NSRunningApplication runningApplicationWithProcessIdentifier:pid]
          .active ||
      CGRectContainsPoint(b, now.origin))
    return;
  CGPoint p = {b.origin.x + 10, b.origin.y + 32};
  AXValueRef v = AXValueCreate(kAXValueCGPointType, &p);
  AXUIElementSetAttributeValue(w, kAXPositionAttribute, v);
  CFRelease(v);
}
static void followApp(pid_t pid, unsigned did) {
  AXObserverRef o = NULL;
  AXUIElementRef app = AXUIElementCreateApplication(pid);
  if (AXObserverCreate(pid, moveNewWindow, &o) == 0 &&
      AXObserverAddNotification(o, app, kAXWindowCreatedNotification,
                                (void *)(uintptr_t)did) == 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o),
                       kCFRunLoopCommonModes);
  CFRelease(app);
}
static void display(unsigned width, unsigned height) {
  check(trusted(), @"Missing Accessibility or Screen Recording. Run doctor.");
  check(NSScreen.screens.count == 1,
        @"Preview requires one display before start.");
  id desc = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
  [desc setQueue:dispatch_get_main_queue()];
  [desc setValuesForKeysWithDictionary:@{
    @"name" : @"GhostDesk",
    @"vendorID" : @1234,
    @"productID" : @9812,
    // macOS remembers the mode per serial number.
    @"serialNum" : @(993134 + width - 1280),
    @"maxPixelsWide" : @(width * 2),
    @"maxPixelsHigh" : @(height * 2),
    @"sizeInMillimeters" : [NSValue valueWithSize:NSMakeSize(width / 4, height / 4)]
  }];
  __attribute__((objc_precise_lifetime)) id disp =
      [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:desc];
  id setting = [NSClassFromString(@"CGVirtualDisplaySettings") new];
  [setting setValue:@[ [[NSClassFromString(@"CGVirtualDisplayMode") alloc]
                        initWithWidth:width
                               height:height
                          refreshRate:60] ]
             forKey:@"modes"];
  // Retina like the Mac's own screen. Some apps keep the scale of the screen a
  // window opened on and would draw twice too large on a 1x display.
  [setting setValue:@1 forKey:@"hiDPI"];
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
    int pid = 0;
    while (scanf("%d", &pid) == 1)
      dispatch_async(dispatch_get_main_queue(), ^{
        followApp(pid, did);
      });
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
static void view(NSDictionary *q);
static void attachNative(NSString *path) {
  NSString *bundle =
      [NSBundle bundleWithURL:[NSURL fileURLWithPath:path]].bundleIdentifier;
  NSArray *apps = bundle ? [NSRunningApplication
                               runningApplicationsWithBundleIdentifier:bundle]
                         : @[];
  check(apps.count == 1, @"The app must already be running once");
  NSRunningApplication *app = apps[0];
  check([app.bundleURL.path.stringByResolvingSymlinksInPath
              isEqual:path.stringByResolvingSymlinksInPath],
        @"Unexpected app");
  guard(app.processIdentifier);
  emit(@{
    @"pid" : @(app.processIdentifier),
    @"birth" : @(app.launchDate.timeIntervalSince1970)
  });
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
  // Its first windows would open on the main display. They are moved before the
  // app is shown.
  cfg.hides = YES;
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
            [owned.bundleURL.path.stringByResolvingSymlinksInPath
              isEqual:path.stringByResolvingSymlinksInPath],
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

static unsigned windowID(id w) {
  AXError (*get)(AXUIElementRef, CGWindowID *) =
      dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
  CGWindowID wid = 0;
  return w && get && get((__bridge AXUIElementRef)w, &wid) == 0 ? wid : 0;
}
// Floating tool panels, such as a transport bar, sit above layer 0. They can
// hold focus while the document window stays the one to work with.
static BOOL normalWindow(unsigned wid) {
  NSArray *info = wid ? CFBridgingRelease(CGWindowListCopyWindowInfo(
                            kCGWindowListOptionIncludingWindow, wid))
                      : nil;
  return info.count == 1 && [info[0][@"kCGWindowLayer"] intValue] == 0;
}
static CGRect windowRect(unsigned wid) {
  CGRect r = CGRectNull;
  // The full list also has windows that are not drawn right now.
  for (NSDictionary *i in CFBridgingRelease(
           CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID)))
    if ([i[@"kCGWindowNumber"] unsignedIntValue] == wid)
      CGRectMakeWithDictionaryRepresentation(
          (__bridge CFDictionaryRef)i[@"kCGWindowBounds"], &r);
  return r;
}
// After its last dialog closes, an app on another Space can report no window at
// all. Look its document window up by element number and make it main again.
static id hiddenWindow(pid_t pid) {
  AXUIElementRef (*create)(CFDataRef) =
      dlsym(RTLD_DEFAULT, "_AXUIElementCreateWithRemoteToken");
  NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:4];
  id best = nil;
  double area = 0;
  for (uint64_t n = 0; create && n < 1500 && limit.timeIntervalSinceNow > 0;
       n++) {
    struct __attribute__((packed)) {
      int32_t pid, zero;
      uint32_t magic;
      uint64_t element;
    } token = {pid, 0, 0x636f636f, n};
    id w = CFBridgingRelease(create((__bridge CFDataRef)[NSData
        dataWithBytes:&token
               length:sizeof token]));
    if (!w || ![attr(w, @"AXSubrole") isEqual:@"AXStandardWindow"] ||
        !normalWindow(windowID(w)))
      continue;
    CGRect r = windowRect(windowID(w));
    if (r.size.width * r.size.height > area) {
      area = r.size.width * r.size.height;
      best = w;
    }
  }
  if (best)
    AXUIElementSetAttributeValue((__bridge AXUIElementRef)best,
                                 kAXMainAttribute, kCFBooleanTrue);
  return best;
}
// AXWindows lists only the current Space. The focused and main windows are
// still reported when the user works in a full-screen app.
static id frontWindow(id ax, pid_t pid) {
  NSMutableArray *found = [NSMutableArray array];
  for (NSString *k in @[ @"AXFocusedWindow", @"AXMainWindow" ]) {
    id w = attr(ax, k);
    if (w)
      [found addObject:w];
  }
  [found addObjectsFromArray:attr(ax, @"AXWindows") ?: @[]];
  for (id w in found)
    if (normalWindow(windowID(w)))
      return w;
  return hiddenWindow(pid);
}
// Every window the app reports, floating plug-in windows included.
static NSArray *allWindows(id ax) {
  NSMutableArray *found = [NSMutableArray array];
  NSMutableSet *seen = [NSMutableSet setWithObject:@0];
  NSMutableArray *from = [NSMutableArray array];
  for (NSString *k in @[ @"AXFocusedWindow", @"AXMainWindow" ]) {
    id w = attr(ax, k);
    if (w)
      [from addObject:w];
  }
  [from addObjectsFromArray:attr(ax, @"AXWindows") ?: @[]];
  for (id w in from)
    if (![seen containsObject:@(windowID(w))]) {
      [seen addObject:@(windowID(w))];
      [found addObject:w];
    }
  return found;
}
// An app in the background can stop drawing its floating panels, such as plug-in
// windows, and drop them from its window list. They still take input and can
// still be captured. A panel that was closed can linger here too.
static NSArray *undrawnPanels(pid_t pid) {
  NSMutableArray *found = [NSMutableArray array];
  for (NSDictionary *i in CFBridgingRelease(
           CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID))) {
    int layer = [i[@"kCGWindowLayer"] intValue];
    CGRect r;
    if ([i[@"kCGWindowOwnerPID"] intValue] == pid && layer > 0 && layer < 20 &&
        ![i[@"kCGWindowIsOnscreen"] boolValue] &&
        [i[@"kCGWindowName"] length] > 0 &&
        CGRectMakeWithDictionaryRepresentation(
            (__bridge CFDictionaryRef)i[@"kCGWindowBounds"], &r) &&
        r.size.height > 60)
      [found addObject:i];
  }
  return found;
}
static NSDictionary *undrawnPanel(pid_t pid, unsigned wid) {
  for (NSDictionary *i in undrawnPanels(pid))
    if ([i[@"kCGWindowNumber"] unsignedIntValue] == wid)
      return i;
  return nil;
}
static id pickedWindow(id ax, unsigned wid) {
  for (id w in allWindows(ax))
    if (windowID(w) == wid)
      return w;
  return nil;
}
static BOOL onscreen(unsigned wid, pid_t pid, CGRect *r) {
  for (NSDictionary *i in CFBridgingRelease(CGWindowListCopyWindowInfo(
           kCGWindowListOptionOnScreenOnly, kCGNullWindowID)))
    if ([i[@"kCGWindowNumber"] unsignedIntValue] == wid &&
        [i[@"kCGWindowOwnerPID"] intValue] == pid)
      return CGRectMakeWithDictionaryRepresentation(
          (__bridge CFDictionaryRef)i[@"kCGWindowBounds"], r);
  if (!undrawnPanel(pid, wid))
    return NO;
  *r = windowRect(wid);
  return YES;
}
// On the virtual display, or an undrawn panel, which nobody sees anywhere.
static BOOL usable(unsigned wid, pid_t pid, CGRect b, CGRect *r) {
  return onscreen(wid, pid, r) &&
         (CGRectContainsRect(b, *r) || undrawnPanel(pid, wid));
}
static void setFrame(id w, CGPoint p, CGSize size) {
  AXValueRef pos = AXValueCreate(kAXValueCGPointType, &p),
             s = AXValueCreate(kAXValueCGSizeType, &size);
  AXUIElementSetAttributeValue((__bridge AXUIElementRef)w, kAXPositionAttribute,
                               pos);
  AXUIElementSetAttributeValue((__bridge AXUIElementRef)w, kAXSizeAttribute, s);
  CFRelease(pos);
  CFRelease(s);
}
// Move a window onto the virtual display and shrink it only if it is too big.
// Returns the earlier frame if it moved, so an attached app can be put back.
static NSDictionary *bringIn(id w, unsigned wid, pid_t pid, CGRect b,
                             CGRect *r) {
  if (usable(wid, pid, b, r))
    return nil;
  CGPoint from = CGPointZero;
  CGSize was = CGSizeZero;
  id oldPos = attr(w, @"AXPosition"), oldSize = attr(w, @"AXSize");
  check(oldPos && oldSize, @"Window frame unavailable");
  AXValueGetValue((__bridge AXValueRef)oldPos, kAXValueCGPointType, &from);
  AXValueGetValue((__bridge AXValueRef)oldSize, kAXValueCGSizeType, &was);
  NSDictionary *moved = @{
    @"window" : @(wid),
    @"x" : @(from.x),
    @"y" : @(from.y),
    @"width" : @(was.width),
    @"height" : @(was.height)
  };
  CGPoint p = {b.origin.x + 10, b.origin.y + 32};
  AXValueRef pos = AXValueCreate(kAXValueCGPointType, &p);
  AXError error = AXUIElementSetAttributeValue((__bridge AXUIElementRef)w,
                                               kAXPositionAttribute, pos);
  CFRelease(pos);
  check(error == 0, @"Window move refused");
  CGSize size = CGSizeMake(MIN(was.width, b.size.width - 20),
                           MIN(was.height, b.size.height - 45));
  BOOL shrink = !CGSizeEqualToSize(size, was);
  // Wait until the move settles, two equal readings in a row. A maximized
  // window can ignore the first resize while it changes desktops, so repeat it.
  CGRect last = CGRectNull;
  for (int i = 0; i < 30; i++) {
    if (shrink && i % 5 == 0 &&
        !(onscreen(wid, pid, r) && CGRectContainsRect(b, *r)))
      setFrame(w, p, size);
    usleep(100000);
    if (onscreen(wid, pid, r) && CGRectContainsRect(b, *r) &&
        CGRectEqualToRect(last, *r))
      return moved;
    last = *r;
  }
  setFrame(w, from, was);
  check(NO, @"Window does not fit on the GhostDesk display");
  return nil;
}
static void postMouse(pid_t pid, unsigned wid, CGRect r, CGPoint point,
                      CGPoint from, int type, CGEventFlags flags, int count) {
  void (*setPoint)(CGEventRef, CGPoint) =
      dlsym(RTLD_DEFAULT, "CGEventSetWindowLocation");
  check(setPoint != NULL, @"Targeted coordinates unsupported");
  NSEvent *ne = [NSEvent
      mouseEventWithType:type
                location:NSMakePoint(point.x, r.size.height - point.y)
           modifierFlags:(NSEventModifierFlags)flags
               timestamp:NSProcessInfo.processInfo.systemUptime
            windowNumber:wid
                 context:nil
             eventNumber:1
              clickCount:count
                pressure:type == 1 || type == 3 || type > 5];
  CGEventRef e = CGEventCreateCopy(ne.CGEvent);
  CGEventSetLocation(e,
                     CGPointMake(r.origin.x + point.x, r.origin.y + point.y));
  CGEventSetIntegerValueField(e, kCGMouseEventWindowUnderMousePointer, wid);
  CGEventSetIntegerValueField(
      e, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, wid);
  CGEventSetFlags(e, flags);
  // Faders and knobs follow the movement, not the position.
  CGEventSetIntegerValueField(e, kCGMouseEventDeltaX,
                              lround(point.x) - lround(from.x));
  CGEventSetIntegerValueField(e, kCGMouseEventDeltaY,
                              lround(point.y) - lround(from.y));
  setPoint(e, point);
  CGEventPostToPid(pid, e);
  CFRelease(e);
}
static void postScroll(pid_t pid, unsigned wid, CGRect r, CGPoint point,
                       int delta, int across) {
  void (*setPoint)(CGEventRef, CGPoint) =
      dlsym(RTLD_DEFAULT, "CGEventSetWindowLocation");
  check(setPoint != NULL, @"Targeted coordinates unsupported");
  CGEventRef e = CGEventCreateScrollWheelEvent2(NULL, kCGScrollEventUnitPixel,
                                                2, -delta, -across, 0);
  // Undocumented window number field. Mouse events get it from NSEvent. A scroll
  // event without it never reaches an app in the background.
  CGEventSetIntegerValueField(e, 51, wid);
  CGEventSetLocation(e,
                     CGPointMake(r.origin.x + point.x, r.origin.y + point.y));
  CGEventSetIntegerValueField(e, kCGMouseEventWindowUnderMousePointer, wid);
  CGEventSetIntegerValueField(
      e, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, wid);
  setPoint(e, point);
  CGEventPostToPid(pid, e);
  CFRelease(e);
}
static void postKey(pid_t pid, CGKeyCode code, NSString *text) {
  for (int down = 1; down >= 0; down--) {
    CGEventRef e = CGEventCreateKeyboardEvent(NULL, code, down);
    CGEventSetFlags(e, 0);
    if (text) {
      unichar c[20];
      [text getCharacters:c range:NSMakeRange(0, text.length)];
      CGEventKeyboardSetUnicodeString(e, text.length, c);
    }
    CGEventPostToPid(pid, e);
    CFRelease(e);
    usleep(12000);
  }
}
// Until its window is clicked once, an app that was never in front can keep
// document commands disabled. A title bar click is not enough for Cubase, so
// click the empty margin right below the title bar.
static void focusEdge(pid_t pid, unsigned wid) {
  CGRect r = windowRect(wid);
  check(r.size.width > 200, @"Window frame unavailable");
  CGPoint point = {r.size.width / 3, 35};
  guard(pid);
  postMouse(pid, wid, r, point, point, 1, 0, 1);
  usleep(30000);
  postMouse(pid, wid, r, point, point, 2, 0, 1);
  usleep(900000);
}
static id menuItem(id menu, NSString *title) {
  id match = nil;
  for (id c in attr(menu, @"AXChildren"))
    if ([attr(c, @"AXTitle") isEqual:title]) {
      check(!match, @"Ambiguous menu item");
      match = c;
    }
  return match;
}
static BOOL pressMenu(id ax, NSString *path, pid_t pid, unsigned wid) {
  id item = nil, menu = attr(ax, @"AXMenuBar");
  for (NSString *title in [path componentsSeparatedByString:@" > "]) {
    item = menuItem(menu, title);
    check(item != nil,
          [NSString stringWithFormat:@"Menu item not found: %@", title]);
    // The first click may only move focus from a floating panel.
    for (int i = 0; i < 2 && ![attr(item, @"AXEnabled") boolValue]; i++)
      focusEdge(pid, wid);
    check([attr(item, @"AXEnabled") boolValue],
          [NSString stringWithFormat:@"Menu item disabled: %@", title]);
    menu = [attr(item, @"AXChildren") firstObject];
  }
  check(item && !menu, @"Give the full path to one menu command");
  AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)item, 2);
  AXError error = AXUIElementPerformAction((__bridge AXUIElementRef)item,
                                           kAXPressAction);
  // A command that opens a modal window can hold its reply until it closes.
  check(error == 0 || error == kAXErrorCannotComplete, @"Menu press refused");
  return error == 0;
}

static id findNode(id e, NSString *key, NSString *value, int depth) {
  if ([attr(e, key) isEqual:value])
    return e;
  // Folder contents can hold thousands of nodes and never hold a control.
  if (depth > 0 && ![attr(e, @"AXRole") isEqual:@"AXList"])
    for (id c in attr(e, @"AXChildren")) {
      id n = findNode(c, key, value, depth - 1);
      if (n)
        return n;
    }
  return nil;
}
static void collectLists(id e, NSMutableArray *found) {
  for (id c in attr(e, @"AXChildren")) {
    if ([attr(c, @"AXRole") isEqual:@"AXList"])
      [found addObject:c];
    else if ([attr(c, @"AXRole") isEqual:@"AXScrollArea"])
      collectLists(c, found);
  }
}
static NSString *itemPath(id item) {
  for (id c in attr(item, @"AXChildren")) {
    id u = attr(c, @"AXURL");
    NSURL *url = [u isKindOfClass:NSURL.class] ? u : nil;
    if (url)
      return (url.filePathURL ?: url).path.stringByStandardizingPath;
  }
  return nil;
}
// Find a folder by its real path in a column, waiting for the panel to load.
static id columnItem(id panel, NSUInteger column, NSString *path) {
  for (int i = 0; i < 20; i++) {
    NSMutableArray *lists = [NSMutableArray array];
    collectLists(findNode(panel, @"AXRole", @"AXBrowser", 8), lists);
    if (lists.count > column)
      for (id item in attr(lists[column], @"AXChildren"))
        if ([itemPath(item) isEqual:path])
          return @[ lists[column], item ];
    usleep(150000);
  }
  return nil;
}
static BOOL rowNamed(id e, NSString *name, int depth) {
  if ([attr(e, @"AXValue") isEqual:name])
    return YES;
  if (depth > 0)
    for (id c in attr(e, @"AXChildren"))
      if (rowNamed(c, name, depth - 1))
        return YES;
  return NO;
}
// Fill in a macOS save panel through accessibility. Key presses do not reach
// the panel, which another process draws.
static void savePanel(id panel, NSString *path) {
  check([attr(panel, @"AXIdentifier") isEqual:@"save-panel"],
        @"The active window is not a macOS save panel");
  NSString *folder = path.stringByDeletingLastPathComponent;
  NSURL *volume = nil;
  NSString *disk = nil;
  [[NSURL fileURLWithPath:folder] getResourceValue:&volume
                                            forKey:NSURLVolumeURLKey
                                             error:nil];
  [volume getResourceValue:&disk forKey:NSURLVolumeNameKey error:nil];
  check(disk.length > 0, @"Cannot identify the disk");
  check(findNode(panel, @"AXRole", @"AXBrowser", 8) != nil,
        @"Switch the save panel to column view first");
  NSString *root = volume.path;
  NSArray *steps = [[folder substringFromIndex:root.length]
      componentsSeparatedByString:@"/"];
  steps = [steps
      filteredArrayUsingPredicate:[NSPredicate
                                      predicateWithFormat:@"length > 0"]];
  check(steps.count > 0, @"Choose a folder inside the disk");
  NSString *part = root;
  for (NSString *step in steps) {
    NSNumber *hidden = nil;
    part = [part stringByAppendingPathComponent:step];
    [[NSURL fileURLWithPath:part] getResourceValue:&hidden
                                            forKey:NSURLIsHiddenKey
                                             error:nil];
    check(!hidden.boolValue,
          [NSString stringWithFormat:@"Hidden folder: %@", step]);
  }
  id found = nil;
  NSString *at = [root stringByAppendingPathComponent:steps[0]];
  id sidebar = findNode(panel, @"AXRole", @"AXOutline", 8);
  for (id row in attr(sidebar, @"AXRows")) {
    if (!rowNamed(row, disk, 4))
      continue;
    AXUIElementSetAttributeValue((__bridge AXUIElementRef)row,
                                 kAXSelectedAttribute, kCFBooleanTrue);
    if ((found = columnItem(panel, 0, at)))
      break;
  }
  check(found != nil, @"Disk or folder is not shown in the save panel");
  for (NSUInteger i = 0; i < steps.count; i++) {
    if (i) {
      at = [at stringByAppendingPathComponent:steps[i]];
      found = columnItem(panel, i, at);
      check(found != nil,
            [NSString stringWithFormat:@"Folder is not shown: %@", steps[i]]);
    }
    check(AXUIElementSetAttributeValue(
              (__bridge AXUIElementRef)found[0], kAXSelectedChildrenAttribute,
              (__bridge CFArrayRef) @[ found[1] ]) == 0,
          @"Folder selection refused");
  }
  id where = findNode(panel, @"AXIdentifier", @"where popup", 8);
  NSString *shown = [NSFileManager.defaultManager displayNameAtPath:folder];
  for (int i = 0; i < 20 && ![attr(where, @"AXValue") isEqual:shown]; i++)
    usleep(150000);
  check([attr(where, @"AXValue") isEqual:shown],
        @"The save panel shows another folder");
  id name = findNode(panel, @"AXIdentifier", @"saveAsNameTextField", 8),
     save = findNode(panel, @"AXIdentifier", @"OKButton", 8);
  check(name && save, @"Save panel controls missing");
  AXUIElementSetAttributeValue((__bridge AXUIElementRef)name, kAXValueAttribute,
                               (__bridge CFStringRef)path.lastPathComponent);
  usleep(200000);
  check([attr(name, @"AXValue") isEqual:path.lastPathComponent],
        @"The save panel changed the file name");
  check(![NSFileManager.defaultManager fileExistsAtPath:path],
        @"File already exists");
  AXError error = AXUIElementPerformAction((__bridge AXUIElementRef)save,
                                           kAXPressAction);
  check(error == 0 || error == kAXErrorCannotComplete, @"Save refused");
}

// Move every window over while the app is hidden, then show it.
static void reveal(NSRunningApplication *app, id ax, CGRect b) {
  NSArray *windows = attr(ax, @"AXWindows");
  check(windows.count > 0, @"No app window yet");
  for (id w in windows) {
    CGSize size = CGSizeZero;
    id s = attr(w, @"AXSize");
    if (s)
      AXValueGetValue((__bridge AXValueRef)s, kAXValueCGSizeType, &size);
    CGPoint p = {b.origin.x + 10, b.origin.y + 32};
    // Moving first lets the window take the size of its new display.
    setFrame(w, p,
             CGSizeMake(MIN(size.width, b.size.width - 20),
                        MIN(size.height, b.size.height - 45)));
    id now = attr(w, @"AXPosition");
    CGPoint at = CGPointZero;
    if (now)
      AXValueGetValue((__bridge AXValueRef)now, kAXValueCGPointType, &at);
    check(CGRectContainsPoint(b, at), @"A window did not move, still hidden");
  }
  [app unhide];
  usleep(200000);
}

static void operate(NSDictionary *q) {
  if (q[@"attach"]) {
    attachNative(q[@"attach"]);
    return;
  }
  if (q[@"view"]) {
    view(q);
    return;
  }
  if (q[@"launch"]) {
    launchNative(q[@"launch"]);
    return;
  }

  pid_t pid = [q[@"pid"] intValue];
  unsigned did = [q[@"display"] unsignedIntValue];
  NSString *op = q[@"op"];
  BOOL restore = [op isEqual:@"restore"];
  CGRect b = area(did);
  if (!restore)
    guard(pid);
  id ax = CFBridgingRelease(AXUIElementCreateApplication(pid));
  NSRunningApplication *app =
      [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
  if (q[@"nativePath"])
    check([app.bundleURL.path.stringByResolvingSymlinksInPath
              isEqual:[q[@"nativePath"] stringByResolvingSymlinksInPath]] &&
              fabs(app.launchDate.timeIntervalSince1970 -
                   [q[@"birth"] doubleValue]) < 0.001,
          @"App identity changed");
  if (restore) {
    for (NSDictionary *m in q[@"moved"])
      for (id w in attr(ax, @"AXWindows"))
        if (windowID(w) == [m[@"window"] unsignedIntValue]) {
          CGPoint p = {[m[@"x"] doubleValue], [m[@"y"] doubleValue]};
          CGSize size = {[m[@"width"] doubleValue],
                         [m[@"height"] doubleValue]};
          // The size is clipped while the window still counts as being on the
          // smaller display, so repeat until it is back.
          for (int i = 0; i < 12; i++) {
            setFrame(w, p, size);
            usleep(150000);
            CGRect now = windowRect([m[@"window"] unsignedIntValue]);
            if (fabs(now.size.width - size.width) < 2 &&
                fabs(now.size.height - size.height) < 2)
              break;
          }
        }
    emit(@{});
    return;
  }
  id target = nil;
  NSDictionary *moved = nil;
  unsigned wid = 0;
  CGRect r = CGRectZero;
  if (q[@"nativePath"]) {
    if ([op isEqual:@"quit"]) {
      check([app terminate], @"Quit request refused");
      emit(@{});
      return;
    }
    if ([op isEqual:@"windows"]) {
      AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)ax, 1);
      check(attr(ax, @"AXRole") != nil, @"The app is busy. Try again.");
      NSMutableArray *list = [NSMutableArray array];
      for (id w in allWindows(ax)) {
        CGRect f = windowRect(windowID(w));
        [list addObject:@{
          @"window" : @(windowID(w)),
          @"title" : attr(w, @"AXTitle") ?: @"",
          @"width" : @(f.size.width),
          @"height" : @(f.size.height)
        }];
      }
      NSArray *known = [list valueForKey:@"window"];
      for (NSDictionary *i in undrawnPanels(pid))
        if (![known containsObject:i[@"kCGWindowNumber"]])
          [list addObject:@{
            @"window" : i[@"kCGWindowNumber"],
            @"title" : i[@"kCGWindowName"],
            @"width" : i[@"kCGWindowBounds"][@"Width"],
            @"height" : i[@"kCGWindowBounds"][@"Height"],
            @"drawn" : @NO
          }];
      emit(@{@"windows" : list});
      return;
    }
    if (app.hidden && [q[@"follow"] boolValue] && ![q[@"attached"] boolValue])
      reveal(app, ax, b);
    unsigned pick = [q[@"pick"] unsignedIntValue];
    target = pick ? pickedWindow(ax, pick) : frontWindow(ax, pid);
    wid = windowID(target);
    if (pick && !target && undrawnPanel(pid, pick))
      wid = pick;
    check(wid, pick ? @"The selected window is closed. Call windows."
                    : @"No app window yet");
    if ([q[@"follow"] boolValue])
      moved = bringIn(target, wid, pid, b, &r);
    else if ([op isEqual:@"peek"] || [op isEqual:@"menu"])
      // Menus work wherever the window is, so leave it in place.
      check(!q[@"window"] || wid == [q[@"window"] unsignedIntValue],
            @"Another window is active. Check status first.");
    else
      check(wid == [q[@"window"] unsignedIntValue] && usable(wid, pid, b, &r),
            @"Another window is active. Take a new snapshot first.");
  } else if ([op isEqual:@"place"]) {
    NSArray *windows = attr(ax, @"AXWindows");
    check(windows.count == 1, @"Expected one new window");
    id w = windows[0];
    check([attr(w, @"AXTitle") hasPrefix:q[@"document"]],
          @"Unexpected document");
    CGPoint p = {b.origin.x + 48, b.origin.y + 62};
    CGSize size = {850, 530};
    AXValueRef s = AXValueCreate(kAXValueCGSizeType, &size),
               pos = AXValueCreate(kAXValueCGPointType, &p);
    AXUIElementSetAttributeValue((__bridge AXUIElementRef)w, kAXSizeAttribute,
                                 s);
    AXError error = AXUIElementSetAttributeValue((__bridge AXUIElementRef)w,
                                                 kAXPositionAttribute, pos);
    CFRelease(s);
    CFRelease(pos);
    check(error == 0, @"Window move refused");
    usleep(120000);
  }
  if (!wid) {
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
  }
  check(target || (wid && (!q[@"window"] || [q[@"follow"] boolValue] ||
                           wid == [q[@"window"] unsignedIntValue])),
        @"Window missing or changed");
  NSMutableDictionary *res = [@{
    @"window" : @(wid),
    @"width" : @(r.size.width),
    @"height" : @(r.size.height)
  } mutableCopy];
  if (q[@"nativePath"])
    res[@"title"] =
        attr(target, @"AXTitle") ?: undrawnPanel(pid, wid)[@"kCGWindowName"] ?: @"";
  if (moved)
    res[@"moved"] = moved;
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
    check(target != nil, @"press supports native apps only");
    NSMutableArray *matches = [NSMutableArray array];
    int budget = 2000;
    collectButtons(target, q[@"label"], matches, 0, &budget);
    check(matches.count == 1 && budget >= 0,
          @"Expected one unambiguous button");
    guard(pid);
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)matches[0], 2);
    AXError error = AXUIElementPerformAction(
        (__bridge AXUIElementRef)matches[0], kAXPressAction);
    // A button that opens a window can hold its reply until that is done.
    check(error == 0 || error == kAXErrorCannotComplete,
          @"Button press refused");
    res[@"confirmed"] = @(error == 0);
  }
  if ([op isEqual:@"menu"]) {
    check(target != nil, @"menu supports native apps only");
    guard(pid);
    res[@"confirmed"] = @(pressMenu(ax, q[@"path"], pid, wid));
  }
  if ([op isEqual:@"save_as"]) {
    check(target != nil, @"save_as supports native apps only");
    guard(pid);
    savePanel(target, q[@"path"]);
  }
  if ([op isEqual:@"quit"]) {
    check([attr(ax, @"AXWindows") count] == 1,
          @"Extra windows, leaving app open");
    guard(pid);
    check([app terminate], @"Quit request refused");
  }
  if ([op isEqual:@"scroll"]) {
    guard(pid);
    postScroll(pid, wid, r,
               CGPointMake([q[@"x"] doubleValue], [q[@"y"] doubleValue]),
               [q[@"delta"] intValue], 0);
  }
  if ([op isEqual:@"type"] || [op isEqual:@"key"]) {
    check(q[@"nativePath"] != nil, @"Native apps only");
    guard(pid);
    check(![attr(attr(ax, @"AXFocusedUIElement"), @"AXSubrole")
              isEqual:@"AXSecureTextField"],
          @"Password fields are not allowed");
    if (q[@"code"])
      postKey(pid, [q[@"code"] intValue], nil);
    NSString *text = q[@"text"];
    // A field that opens on a click takes a moment. Text sent before that is
    // lost, or runs as the app's shortcuts.
    if (text) {
      NSArray *roles = @[ @"AXTextField", @"AXTextArea", @"AXComboBox" ];
      BOOL field = NO;
      for (int i = 0; i < 20 && !field; i++) {
        field = [roles
            containsObject:attr(attr(ax, @"AXFocusedUIElement"), @"AXRole")
                               ?: @""];
        if (!field)
          usleep(50000);
      }
      check(![attr(attr(ax, @"AXFocusedUIElement"), @"AXSubrole")
                isEqual:@"AXSecureTextField"],
            @"Password fields are not allowed");
      res[@"textField"] = @(field);
    }
    for (NSUInteger i = 0; i < text.length;) {
      NSRange c = [text rangeOfComposedCharacterSequenceAtIndex:i];
      check(c.length <= 20, @"Unsupported character");
      guard(pid);
      postKey(pid, 0, [text substringWithRange:c]);
      i = NSMaxRange(c);
    }
  }
  if ([op isEqual:@"drag"] || [op isEqual:@"click"]) {
    // Cubase drops a drag as soon as it sees that no real button is down. One
    // quick move is over before it looks: 16 of 16 fader drags landed, against
    // almost none in 22 slow steps.
    BOOL quick = [op isEqual:@"drag"] && q[@"nativePath"];
    int steps = quick ? 1 : [op isEqual:@"drag"] ? 22 : 0;
    int clicks = MAX(1, [q[@"count"] intValue]);
    CGPoint before = {[q[@"x"] doubleValue], [q[@"y"] doubleValue]};
    double x = [q[@"x"] doubleValue], y = [q[@"y"] doubleValue];
    double dx = [q[@"toX"] doubleValue] - x, dy = [q[@"toY"] doubleValue] - y;
    BOOL command = [q[@"command"] boolValue];
    pid_t fg =
        NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    for (int n = 0; n < clicks * (steps + 2); n++) {
      int i = n % (steps + 2);
      if (!quick || n == 0) {
        guard(pid);
        area(did);
        check(NSWorkspace.sharedWorkspace.frontmostApplication
                      .processIdentifier == fg,
              @"Foreground changed");
      }
      double t = steps ? MIN(i, steps) / (double)steps : 0;
      CGPoint point = CGPointMake(x + dx * t, y + dy * t);
      check(point.x >= 0 && point.y >= 32 && point.x < r.size.width &&
                point.y < r.size.height,
            @"Outside window content");
      postMouse(pid, wid, r, point, before,
                i == 0           ? 1
                : i == steps + 1 ? 2
                                 : 6,
                command ? kCGEventFlagMaskCommand : 0, n / (steps + 2) + 1);
      before = point;
      if (!quick)
        usleep(21500);
    }
    guard(pid);
  }
  // Events still on their way are lost when this helper exits.
  usleep(60000);
  emit(res);
}
// A window on the user's own screen that shows the virtual display live. Clicks,
// scrolling and keys in it go to the app, and its menus appear in the menu bar.
// Panels the app stopped drawing are put back in their place.
@class Viewer;
@interface Screen : NSView <NSTextInputClient>
@property(weak) Viewer *viewer;
@property unsigned wid;
@property CGRect frameOfTarget;
@property CGPoint last;
// Text the input method is still composing, already shown in the app.
@property NSString *composing;
@property NSEvent *event;
@end
@interface Viewer
    : NSObject <NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate,
                SCStreamOutput>
@property unsigned did;
// The display without its menu bar, which shows some other app's name because
// the tested app is never made active.
@property CGRect region;
@property pid_t pid;
@property unsigned pick;
@property NSWindow *window;
@property CALayer *screen;
@property SCStream *stream;
@property NSMutableDictionary<NSNumber *, CALayer *> *panels;
// Open undrawn panels, the front one last.
@property NSArray<NSNumber *> *open;
@property unsigned closing;
@property double touched;
- (CGRect)shown:(CGRect)f;
- (CGRect)picture;
- (void)touch;
@end
@implementation Screen
- (BOOL)acceptsFirstMouse:(NSEvent *)e {
  return YES;
}
- (BOOL)acceptsFirstResponder {
  return YES;
}
- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  for (NSTrackingArea *t in self.trackingAreas)
    [self removeTrackingArea:t];
  [self addTrackingArea:[[NSTrackingArea alloc]
                            initWithRect:self.bounds
                                 options:NSTrackingMouseMoved |
                                         NSTrackingActiveInKeyWindow
                                   owner:self
                                userInfo:nil]];
}
// Where the event is on the virtual display.
- (CGPoint)place:(NSEvent *)e {
  NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
  CGRect b = self.viewer.region, pic = self.viewer.picture;
  double k = b.size.width / pic.size.width;
  return CGPointMake(b.origin.x + (p.x - pic.origin.x) * k,
                     CGRectGetMaxY(b) - (p.y - pic.origin.y) * k);
}
// Pick the app's window under the point: open menus, undrawn panels, the rest.
- (BOOL)aim:(CGPoint)p {
  Viewer *v = self.viewer;
  if (!v.pid || !CGRectContainsPoint(v.region, p))
    return NO;
  NSMutableArray *menus = [NSMutableArray array], *rest = [NSMutableArray array];
  for (NSDictionary *i in CFBridgingRelease(CGWindowListCopyWindowInfo(
           kCGWindowListOptionOnScreenOnly, kCGNullWindowID)))
    if ([i[@"kCGWindowOwnerPID"] intValue] == v.pid)
      [[i[@"kCGWindowLayer"] intValue] >= 20 ? menus : rest
          addObject:i[@"kCGWindowNumber"]];
  [menus addObjectsFromArray:v.open.reverseObjectEnumerator.allObjects];
  [menus addObjectsFromArray:rest];
  for (NSNumber *n in menus) {
    CGRect f = windowRect(n.unsignedIntValue);
    if ([v.open containsObject:n])
      f = [v shown:f];
    if (!CGRectContainsPoint(f, p))
      continue;
    self.wid = n.unsignedIntValue;
    self.frameOfTarget = f;
    return YES;
  }
  return NO;
}
- (void)send:(NSEvent *)e {
  CGPoint p = [self place:e];
  NSEventType t = e.type;
  BOOL starts = t == NSEventTypeLeftMouseDown || t == NSEventTypeRightMouseDown;
  // A drag stays with the window it started in.
  if (starts || t == NSEventTypeMouseMoved) {
    self.wid = 0;
    [self aim:p];
  }
  if (!self.wid)
    return;
  CGRect f = self.frameOfTarget;
  CGPoint local = {p.x - f.origin.x, p.y - f.origin.y};
  if (t == NSEventTypeLeftMouseUp && local.x < 30 && local.y < 32)
    self.viewer.closing = self.wid;
  if (starts) {
    self.last = local;
    self.composing = nil;
    [self.inputContext discardMarkedText];
  }
  if (t != NSEventTypeMouseMoved)
    [self.viewer touch];
  postMouse(self.viewer.pid, self.wid, windowRect(self.wid), local, self.last,
            (int)t, e.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask,
            t == NSEventTypeMouseMoved ? 0 : (int)e.clickCount);
  self.last = local;
}
- (void)mouseDown:(NSEvent *)e {
  [self send:e];
}
- (void)mouseDragged:(NSEvent *)e {
  [self send:e];
}
- (void)mouseUp:(NSEvent *)e {
  [self send:e];
}
- (void)rightMouseDown:(NSEvent *)e {
  [self send:e];
}
- (void)rightMouseDragged:(NSEvent *)e {
  [self send:e];
}
- (void)rightMouseUp:(NSEvent *)e {
  [self send:e];
}
// Only while the user is working here, so a resting pointer never disturbs the
// agent.
- (void)mouseMoved:(NSEvent *)e {
  if (NSProcessInfo.processInfo.systemUptime - self.viewer.touched < 3)
    [self send:e];
}
- (void)scrollWheel:(NSEvent *)e {
  CGPoint p = [self place:e];
  if (![self aim:p])
    return;
  [self.viewer touch];
  double k = e.hasPreciseScrollingDeltas ? 1 : 10;
  CGRect f = self.frameOfTarget;
  postScroll(self.viewer.pid, self.wid, windowRect(self.wid),
             CGPointMake(p.x - f.origin.x, p.y - f.origin.y),
             (int)lround(-e.scrollingDeltaY * k),
             (int)lround(-e.scrollingDeltaX * k));
}
- (void)forwardKey:(NSEvent *)e {
  if (!self.viewer.pid)
    return;
  [self.viewer touch];
  CGEventPostToPid(self.viewer.pid, e.CGEvent);
}
- (void)keyDown:(NSEvent *)e {
  // Korean and other composed text needs the input method. Everything else goes
  // through as it is, so shortcuts keep working.
  BOOL composed = e.characters.length && [e.characters characterAtIndex:0] > 127 &&
                  [e.characters characterAtIndex:0] < 0xF700;
  if (self.composing.length || (composed && self.inTextField)) {
    self.event = e;
    [self interpretKeyEvents:@[ e ]];
    self.event = nil;
  } else
    [self forwardKey:e];
}
- (BOOL)inTextField {
  if (!self.viewer.pid)
    return NO;
  id ax = CFBridgingRelease(AXUIElementCreateApplication(self.viewer.pid));
  AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)ax, 0.3);
  id role = attr(attr(ax, @"AXFocusedUIElement"), @"AXRole");
  return role && [@[ @"AXTextField", @"AXTextArea", @"AXComboBox" ]
                     containsObject:role];
}
// Swap the text being composed for the new text in the app.
- (void)replaceWith:(NSString *)text {
  [self.viewer touch];
  for (NSUInteger i = 0; i < self.composing.length; i++)
    postKey(self.viewer.pid, 51, nil);
  for (NSUInteger i = 0; i < text.length;) {
    NSRange c = [text rangeOfComposedCharacterSequenceAtIndex:i];
    if (c.length <= 20)
      postKey(self.viewer.pid, 0, [text substringWithRange:c]);
    i = NSMaxRange(c);
  }
}
static NSString *plain(id s) {
  return [s isKindOfClass:NSAttributedString.class] ? [s string] : s;
}
- (void)insertText:(id)s replacementRange:(NSRange)r {
  if (![plain(s) isEqual:self.composing])
    [self replaceWith:plain(s)];
  self.composing = nil;
}
- (void)setMarkedText:(id)s
        selectedRange:(NSRange)sel
     replacementRange:(NSRange)r {
  if (![plain(s) isEqual:self.composing])
    [self replaceWith:plain(s)];
  self.composing = plain(s);
}
- (void)unmarkText {
  self.composing = nil;
}
- (void)doCommandBySelector:(SEL)x {
  if (self.event)
    [self forwardKey:self.event];
}
- (BOOL)hasMarkedText {
  return self.composing.length > 0;
}
- (NSRange)markedRange {
  return self.hasMarkedText ? NSMakeRange(0, self.composing.length)
                            : NSMakeRange(NSNotFound, 0);
}
- (NSRange)selectedRange {
  return NSMakeRange(self.composing.length, 0);
}
- (NSArray *)validAttributesForMarkedText {
  return @[];
}
- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)r
                                                actualRange:(NSRangePointer)a {
  return nil;
}
- (NSUInteger)characterIndexForPoint:(NSPoint)p {
  return NSNotFound;
}
- (NSRect)firstRectForCharacterRange:(NSRange)r actualRange:(NSRangePointer)a {
  return self.window.frame;
}
- (void)keyUp:(NSEvent *)e {
  [self forwardKey:e];
}
- (void)flagsChanged:(NSEvent *)e {
  [self forwardKey:e];
}
- (BOOL)performKeyEquivalent:(NSEvent *)e {
  if (!(e.modifierFlags & NSEventModifierFlagCommand))
    return NO;
  [self forwardKey:e];
  return YES;
}
@end
@implementation Viewer
// Tell the server, so the agent waits while the user works.
- (void)touch {
  double now = NSProcessInfo.processInfo.systemUptime;
  if (now - self.touched > 0.2)
    emit(@{@"user" : @YES});
  self.touched = now;
  self.window.subtitle = @"You have control";
  [NSObject cancelPreviousPerformRequestsWithTarget:self
                                           selector:@selector(idle)
                                             object:nil];
  [self performSelector:@selector(idle) withObject:nil afterDelay:3];
}
- (void)idle {
  self.window.subtitle = @"";
}
// Where the display is drawn. The rest of the window is black, as in full screen.
- (CGRect)picture {
  CGSize b = self.region.size, v = self.screen.bounds.size;
  double k = MIN(v.width / b.width, v.height / b.height);
  CGSize s = {b.width * k, b.height * k};
  return CGRectMake((v.width - s.width) / 2, (v.height - s.height) / 2, s.width,
                    s.height);
}
- (CGRect)shown:(CGRect)f {
  CGRect b = self.region;
  if (!CGRectIntersectsRect(b, f))
    f.origin = CGPointMake(b.origin.x + 10, b.origin.y + 32);
  return f;
}
// The app's own menus, read when they are opened.
- (void)menuNeedsUpdate:(NSMenu *)menu {
  id source = objc_getAssociatedObject(menu, @selector(menuNeedsUpdate:));
  [menu removeAllItems];
  for (id c in attr([attr(source, @"AXChildren") firstObject], @"AXChildren")) {
    NSString *title = attr(c, @"AXTitle");
    if (!title.length) {
      [menu addItem:NSMenuItem.separatorItem];
      continue;
    }
    NSMenuItem *item = [menu addItemWithTitle:title
                                       action:@selector(choose:)
                                keyEquivalent:@""];
    item.target = self;
    item.representedObject = c;
    item.enabled = [attr(c, @"AXEnabled") boolValue];
    item.state = [attr(c, @"AXMenuItemMarkChar") length] > 0;
    if ([attr(c, @"AXChildren") count])
      item.submenu = [self mirror:c title:title];
  }
}
- (NSMenu *)mirror:(id)source title:(NSString *)title {
  NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
  menu.autoenablesItems = NO;
  menu.delegate = self;
  objc_setAssociatedObject(menu, @selector(menuNeedsUpdate:), source,
                           OBJC_ASSOCIATION_RETAIN);
  return menu;
}
- (void)choose:(NSMenuItem *)item {
  [self touch];
  id source = item.representedObject;
  // A command that opens a dialog can hold its reply.
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    AXUIElementPerformAction((__bridge AXUIElementRef)source, kAXPressAction);
  });
}
- (void)buildMenus {
  NSMenu *bar = [NSMenu new], *own = [NSMenu new];
  [own addItemWithTitle:@"Close view" action:@selector(terminate:) keyEquivalent:@""];
  [bar addItemWithTitle:@"" action:nil keyEquivalent:@""].submenu = own;
  if (self.pid) {
    id ax = CFBridgingRelease(AXUIElementCreateApplication(self.pid));
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)ax, 1);
    NSArray *items = attr(attr(ax, @"AXMenuBar"), @"AXChildren");
    // The first one is the Apple menu.
    for (NSUInteger i = 1; i < items.count; i++) {
      NSString *title = attr(items[i], @"AXTitle") ?: @"";
      [bar addItemWithTitle:title action:nil keyEquivalent:@""].submenu =
          [self mirror:items[i] title:title];
    }
  }
  NSApp.mainMenu = bar;
}
// The menu bar of an app can change with its document.
- (void)windowDidBecomeKey:(NSNotification *)n {
  [self buildMenus];
}
// The system does not say if an undrawn panel is open or closed. It is open once
// the agent picked it or it had the focus, until its close button is used.
- (void)findOpenPanels {
  NSMutableArray *open = [self.open ?: @[] mutableCopy];
  id ax = CFBridgingRelease(AXUIElementCreateApplication(self.pid));
  AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)ax, 1);
  id focused = attr(ax, @"AXFocusedWindow");
  unsigned front = focused ? windowID(focused) : 0;
  if (self.closing && self.closing != front) {
    [open removeObject:@(self.closing)];
    if (self.pick == self.closing)
      self.pick = 0;
    self.closing = 0;
  }
  for (NSNumber *n in @[ @(self.pick), @(front) ])
    if (n.unsignedIntValue && ![n isEqual:open.lastObject]) {
      if ([n isEqual:@(self.pick)] && [open containsObject:n])
        continue;
      [open removeObject:n];
      [open addObject:n];
    }
  NSArray *known = [undrawnPanels(self.pid) valueForKey:@"kCGWindowNumber"];
  [open filterUsingPredicate:[NSPredicate
                                 predicateWithBlock:^(id n, NSDictionary *x) {
                                   return [known containsObject:n];
                                 }]];
  self.open = open;
}
- (void)windowWillClose:(NSNotification *)n {
  exit(0);
}
- (void)stream:(SCStream *)st
    didOutputSampleBuffer:(CMSampleBufferRef)buffer
                   ofType:(SCStreamOutputType)type {
  CVImageBufferRef image = CMSampleBufferGetImageBuffer(buffer);
  id surface =
      image ? (__bridge id)CVPixelBufferGetIOSurface(image) : nil;
  if (surface)
    [self draw:^{
      self.screen.contents = surface;
    }];
}
- (void)draw:(void (^)(void))change {
  dispatch_async(dispatch_get_main_queue(), ^{
    [CATransaction begin];
    CATransaction.disableActions = YES;
    change();
    [CATransaction commit];
  });
}
- (void)refresh {
  [SCShareableContent
      getShareableContentExcludingDesktopWindows:YES
                             onScreenWindowsOnly:NO
                               completionHandler:^(SCShareableContent *all,
                                                   NSError *e) {
                                 [self showPanels:all];
                                 dispatch_after(
                                     dispatch_time(0, 300 * NSEC_PER_MSEC),
                                     dispatch_get_global_queue(0, 0), ^{
                                       [self refresh];
                                     });
                               }];
}
- (void)showPanels:(SCShareableContent *)all {
  CGRect b = self.region;
  [self findOpenPanels];
  NSArray *open = self.open;
  NSMutableSet *shown = [NSMutableSet set];
  for (SCWindow *w in all.windows) {
    NSNumber *key = @(w.windowID);
    if (![open containsObject:key])
      continue;
    [shown addObject:key];
    SCStreamConfiguration *cfg = [SCStreamConfiguration new];
    cfg.width = w.frame.size.width;
    cfg.height = w.frame.size.height;
    cfg.showsCursor = NO;
    cfg.ignoreShadowsSingleWindow = YES;
    [SCScreenshotManager
        captureImageWithFilter:[[SCContentFilter alloc]
                                          initWithDesktopIndependentWindow:w]
                        configuration:cfg
                    completionHandler:^(CGImageRef image, NSError *e) {
                      if (!image)
                        return;
                      id picture = (__bridge id)image;
                      [self draw:^{
                        CALayer *l = self.panels[key];
                        if (!l) {
                          l = self.panels[key] = [CALayer layer];
                          [self.screen addSublayer:l];
                        }
                        CGRect pic = self.picture;
                        double k = pic.size.width / b.size.width;
                        CGRect f = [self shown:w.frame];
                        l.frame = CGRectMake(
                            pic.origin.x + (f.origin.x - b.origin.x) * k,
                            pic.origin.y +
                                (CGRectGetMaxY(b) - CGRectGetMaxY(f)) * k,
                            f.size.width * k, f.size.height * k);
                        l.contents = picture;
                        l.zPosition = [open indexOfObject:key] + 1;
                      }];
                    }];
  }
  [self draw:^{
    for (NSNumber *key in self.panels.allKeys)
      if (![shown containsObject:key]) {
        [self.panels[key] removeFromSuperlayer];
        [self.panels removeObjectForKey:key];
      }
  }];
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
  CGRect whole = CGDisplayBounds(self.did);
  double bar = 0;
  for (NSScreen *s in NSScreen.screens)
    if ([s.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == self.did)
      bar = NSMaxY(s.frame) - NSMaxY(s.visibleFrame);
  self.region = CGRectMake(whole.origin.x, whole.origin.y + bar,
                           whole.size.width, whole.size.height - bar);
  CGRect b = self.region;
  NSRect area = NSScreen.screens[0].visibleFrame;
  double width = MIN(960, area.size.width * 0.6),
         height = width * b.size.height / b.size.width;
  self.panels = [NSMutableDictionary dictionary];
  self.window = [[NSWindow alloc]
      initWithContentRect:NSMakeRect(NSMaxX(area) - width - 20,
                                     NSMinY(area) + 20, width, height)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                          NSWindowStyleMaskMiniaturizable |
                          NSWindowStyleMaskResizable
                  backing:NSBackingStoreBuffered
                    defer:NO];
  self.window.title = @"Ghost Desk";
  self.window.contentAspectRatio = b.size;
  self.window.releasedWhenClosed = NO;
  self.window.delegate = self;
  Screen *content = [Screen new];
  content.viewer = self;
  content.wantsLayer = YES;
  self.window.contentView = content;
  [self.window makeFirstResponder:content];
  self.screen = self.window.contentView.layer;
  self.screen.backgroundColor = NSColor.blackColor.CGColor;
  self.screen.contentsGravity = kCAGravityResizeAspect;
  self.screen.masksToBounds = YES;
  [self buildMenus];
  // Show it without taking the keyboard from the app in front.
  [self.window orderFrontRegardless];
  [SCShareableContent getShareableContentWithCompletionHandler:^(
                          SCShareableContent *all, NSError *e) {
    SCDisplay *display = nil;
    for (SCDisplay *d in all.displays)
      if (d.displayID == self.did)
        display = d;
    check(display != nil, @"Virtual display missing");
    // Another app can leave a window here. Helpers of the tested app, such as the
    // save panel, are not regular apps and stay visible.
    NSMutableArray *others = [NSMutableArray array];
    for (SCRunningApplication *a in all.applications) {
      NSRunningApplication *r = [NSRunningApplication
          runningApplicationWithProcessIdentifier:a.processID];
      if (self.pid && a.processID != self.pid && r &&
          r.activationPolicy == NSApplicationActivationPolicyRegular)
        [others addObject:a];
    }
    SCStreamConfiguration *cfg = [SCStreamConfiguration new];
    cfg.sourceRect = CGRectOffset(b, -whole.origin.x, -whole.origin.y);
    cfg.width = b.size.width;
    cfg.height = b.size.height;
    cfg.minimumFrameInterval = CMTimeMake(1, 30);
    cfg.pixelFormat = kCVPixelFormatType_32BGRA;
    self.stream = [[SCStream alloc]
        initWithFilter:[[SCContentFilter alloc] initWithDisplay:display
                                          excludingApplications:others
                                               exceptingWindows:@[]]
         configuration:cfg
              delegate:nil];
    [self.stream addStreamOutput:self
                            type:SCStreamOutputTypeScreen
              sampleHandlerQueue:dispatch_get_global_queue(0, 0)
                           error:nil];
    [self.stream startCaptureWithCompletionHandler:^(NSError *failed) {
      check(!failed, @"Cannot capture the virtual display");
      emit(@{@"viewing" : @YES});
    }];
    if (self.pid)
      [self refresh];
  }];
}
@end
static void view(NSDictionary *q) {
  Viewer *v = [Viewer new];
  v.did = [q[@"view"] unsignedIntValue];
  v.pid = [q[@"pid"] intValue];
  v.pick = [q[@"pick"] unsignedIntValue];
  area(v.did);
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    unsigned pick = 0;
    while (scanf("%u", &pick) == 1)
      v.pick = pick;
    exit(0);
  });
  NSApplication *app = NSApplication.sharedApplication;
  app.activationPolicy = NSApplicationActivationPolicyRegular;
  app.delegate = v;
  [app run];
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
        display(1280, 800);
      else if ([arg isEqual:@"display-native"])
        // Room for large plug-in windows, which cannot be resized.
        display(1920, 1200);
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
