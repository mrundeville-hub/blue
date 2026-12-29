// The chosen icon in the Dock while Blue is closed. The Dock loads this from Blue.app/Contents/PlugIns; scripts/bundle.sh builds it.
// Changing the app's own files instead would break its signature, and with it updates.
#import <AppKit/AppKit.h>

@interface BlueDockTile : NSObject <NSDockTilePlugIn>
@end

@implementation BlueDockTile {
    id watcher;
}

- (void)setDockTile:(NSDockTile *)tile {
    if (watcher) [NSDistributedNotificationCenter.defaultCenter removeObserver:watcher];
    watcher = nil;
    if (!tile) return;
    NSURL *app = [NSBundle bundleForClass:self.class].bundleURL.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent;
    NSString *blue = [NSBundle bundleWithURL:app].bundleIdentifier;
    if (!blue) return;
    void (^show)(NSNotification *) = ^(NSNotification *note) {
        CFPreferencesAppSynchronize((__bridge CFStringRef)blue);
        id name = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("appIcon"), (__bridge CFStringRef)blue));
        NSString *file = [name isKindOfClass:NSString.class] && [name length] ? [NSString stringWithFormat:@"Contents/Resources/appicons/%@.heic", [name lastPathComponent]] : nil;
        NSImage *image = file ? [[NSImage alloc] initWithContentsOfURL:[app URLByAppendingPathComponent:file]] : nil;
        tile.contentView = image ? [NSImageView imageViewWithImage:image] : nil;
        [tile display];
    };
    watcher = [NSDistributedNotificationCenter.defaultCenter addObserverForName:[blue stringByAppendingString:@".icon"] object:nil queue:NSOperationQueue.mainQueue usingBlock:show];
    show(nil);
}
@end
