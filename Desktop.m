#import "Desktop.h"
#import <CoreGraphics/CoreGraphics.h>

// Undocumented CoreGraphics interfaces. Resolve at runtime, so an OS update that
// removes them costs only the virtual display and not the whole app.
@protocol LBDescriptor
@property(nonatomic, strong) NSString *name;
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic) unsigned vendorID, productID, serialNum, maxPixelsWide, maxPixelsHigh;
@property(nonatomic) CGSize sizeInMillimeters;
@end
@protocol LBMode
- (instancetype)initWithWidth:(unsigned)width height:(unsigned)height refreshRate:(double)rate;
@end
@protocol LBSettings
@property(nonatomic) unsigned hiDPI;
@property(nonatomic, strong) NSArray *modes;
@end
@protocol LBDisplay
- (instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
@property(nonatomic, readonly) CGDirectDisplayID displayID;
@end

@implementation AgentDesktop {
    id<LBDisplay> _display;
    unsigned _width, _height;
    BOOL _retina;
    double _absentSince, _retryAt;
}

// A physical display always takes precedence, even when it is asleep.
// Never mirror, move, or set a mode on an existing display.
- (BOOL)updateForClosedLid:(BOOL)closed {
    CGDirectDisplayID screens[32];
    uint32_t count = 0;
    BOOL known = CGGetOnlineDisplayList(32, screens, &count) == kCGErrorSuccess;
    if (!known && closed) {
        _absentSince = 0;
        return NO;
    }
    BOOL other = NO;
    for (uint32_t i = 0; known && i < count; ++i) {
        if (screens[i] != _display.displayID) { other = YES; break; }
    }
    if (!closed || other) {
        _absentSince = _retryAt = 0;
        _display = nil;
        if (known && other) {
            CGDisplayModeRef mode = CGDisplayCopyDisplayMode(CGMainDisplayID());
            if (mode) {
                _width = (unsigned)CGDisplayModeGetWidth(mode);
                _height = (unsigned)CGDisplayModeGetHeight(mode);
                _retina = CGDisplayModeGetPixelWidth(mode) == 2 * _width;
                CGDisplayModeRelease(mode);
            }
        }
        return YES;
    }
    if (_display && CGDisplayIsOnline(_display.displayID)) return CGDisplayIsActive(_display.displayID);
    if (_display) {
        _display = nil;
        _absentSince = 0;
    }
    double now = NSProcessInfo.processInfo.systemUptime;
    if (!_absentSince) _absentSince = now;
    if (now - _absentSince < 2 || now < _retryAt) return NO;
    // Recheck immediately before creating a headless display.
    if (CGGetOnlineDisplayList(32, screens, &count) != kCGErrorSuccess || count) return NO;
    // The session goes on without a display, so do not retry every second.
    _retryAt = now + 30;
    @try {
        id<LBDescriptor> d = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
        d.name = @"LumenBar";
        d.queue = dispatch_get_main_queue();
        d.vendorID = 0x4C42;
        d.productID = 2;
        d.serialNum = 1;
        unsigned w = _width ?: 1920;
        unsigned h = _height ?: 1080;
        BOOL retina = _retina;
        d.maxPixelsWide = retina ? 2 * w : w;
        d.maxPixelsHigh = retina ? 2 * h : h;
        d.sizeInMillimeters = CGSizeMake(w * 0.23, h * 0.23);
        id<LBMode> mode = [NSClassFromString(@"CGVirtualDisplayMode") alloc];
        mode = [mode initWithWidth:w height:h refreshRate:60.0];
        if (!mode) return NO;
        id<LBSettings> settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
        settings.hiDPI = retina;
        settings.modes = @[mode];
        id<LBDisplay> screen = [NSClassFromString(@"CGVirtualDisplay") alloc];
        screen = [screen initWithDescriptor:d];
        if (![screen applySettings:settings] || !screen.displayID) return NO;
        _display = screen;
    } @catch (NSException *exception) {
        return NO;
    }
    return CGDisplayIsActive(_display.displayID);
}
@end
