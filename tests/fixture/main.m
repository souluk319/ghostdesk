// A small app that records the input it receives. It opens a window on the main
// display at launch and has a floating panel, like a DAW with plug-in windows.
#import <Cocoa/Cocoa.h>
static NSString *logPath;
static void note(NSString *s) {
  NSFileHandle *f = [NSFileHandle fileHandleForWritingAtPath:logPath];
  [f seekToEndOfFile];
  [f writeData:[[s stringByAppendingString:@"\n"] dataUsingEncoding:4]];
  [f closeFile];
}
@interface Pad : NSView
@property NSString *name;
@property double value;
@end
@implementation Pad
- (BOOL)acceptsFirstMouse:(NSEvent *)e {
  return YES;
}
- (BOOL)acceptsFirstResponder {
  return YES;
}
- (void)drawRect:(NSRect)r {
  [NSColor.systemTealColor set];
  NSRectFill(self.bounds);
}
- (void)mouseDown:(NSEvent *)e {
  [self.window makeFirstResponder:self];
  note([NSString stringWithFormat:@"%@ down %ld", self.name, e.clickCount]);
}
// Faders usually add up deltaY and ignore the absolute position.
- (void)mouseDragged:(NSEvent *)e {
  self.value += e.deltaY;
}
- (void)mouseUp:(NSEvent *)e {
  note([NSString stringWithFormat:@"%@ up %.0f", self.name, self.value]);
}
- (void)scrollWheel:(NSEvent *)e {
  note([NSString stringWithFormat:@"%@ scroll %.0f", self.name,
                                  e.scrollingDeltaY]);
}
- (void)keyDown:(NSEvent *)e {
  note([NSString stringWithFormat:@"%@ key %d", self.name, e.keyCode]);
}
@end
@interface App : NSObject <NSApplicationDelegate, NSTextFieldDelegate>
@property NSMutableArray *keep;
@end
@implementation App
- (void)fill:(NSWindow *)w name:(NSString *)name {
  Pad *pad = [[Pad alloc] initWithFrame:NSMakeRect(20, 20, 300, 160)];
  pad.name = name;
  NSTextField *t =
      [[NSTextField alloc] initWithFrame:NSMakeRect(20, 200, 300, 24)];
  t.identifier = name;
  t.delegate = self;
  t.target = self;
  t.action = @selector(entered:);
  NSSecureTextField *s =
      [[NSSecureTextField alloc] initWithFrame:NSMakeRect(20, 240, 300, 24)];
  for (NSView *v in @[ pad, t, s ])
    [w.contentView addSubview:v];
  w.title = name;
  w.releasedWhenClosed = NO;
  [self.keep addObject:w];
}
- (void)controlTextDidChange:(NSNotification *)n {
  NSTextField *t = n.object;
  note([NSString stringWithFormat:@"%@ text %@", t.identifier, t.stringValue]);
}
- (void)entered:(NSTextField *)t {
  note([NSString stringWithFormat:@"%@ enter %@", t.identifier, t.stringValue]);
}
- (void)late:(id)x {
  note(@"late opened");
  NSWindow *w = [[NSWindow alloc]
      initWithContentRect:NSMakeRect(300, 300, 400, 300)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                  backing:2
                    defer:NO];
  [self fill:w name:@"late"];
  [w setFrameOrigin:NSMakePoint(300, 300)];
  [w orderFront:nil];
}
- (void)applicationDidFinishLaunching:(NSNotification *)n {
  self.keep = [NSMutableArray array];
  NSMenu *bar = [NSMenu new], *app = [NSMenu new], *file = [[NSMenu alloc]
                                                       initWithTitle:@"File"];
  [bar addItemWithTitle:@"" action:nil keyEquivalent:@""].submenu = app;
  [bar addItemWithTitle:@"File" action:nil keyEquivalent:@""].submenu = file;
  [file addItemWithTitle:@"Late window"
                  action:@selector(late:)
           keyEquivalent:@""]
      .target = self;
  NSApp.mainMenu = bar;
  NSWindow *w = [[NSWindow alloc]
      initWithContentRect:NSMakeRect(200, 200, 700, 400)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                  backing:2
                    defer:NO];
  [self fill:w name:@"main"];
  [w makeKeyAndOrderFront:nil];
  NSPanel *p = [[NSPanel alloc]
      initWithContentRect:NSMakeRect(500, 300, 400, 300)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                  backing:2
                    defer:NO];
  p.floatingPanel = YES;
  // Not drawn while the app is in the background, like Cubase plug-in windows.
  p.hidesOnDeactivate = YES;
  [self fill:p name:@"plugin"];
  [p orderFront:nil];
}
@end
int main(void) {
  @autoreleasepool {
    logPath = [NSBundle.mainBundle.bundlePath
        stringByAppendingPathExtension:@"log"];
    [NSFileManager.defaultManager createFileAtPath:logPath
                                          contents:nil
                                        attributes:nil];
    App *d = [App new];
    NSApp = NSApplication.sharedApplication;
    NSApp.activationPolicy = NSApplicationActivationPolicyRegular;
    NSApp.delegate = d;
    [NSApp run];
  }
}
