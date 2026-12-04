#import "SafariMediaRemote.h"
#import <dlfcn.h>

@protocol SafariRemoteRequest <NSObject>
+ (instancetype)alloc;
+ (id)localNowPlayingPlayerPath;
- (instancetype)initWithPlayerPath:(id)path;
- (void)nowPlayingPlayerPathOnQueue:(dispatch_queue_t)queue completion:(void (^)(id path))completion;
- (void)sendCommand:(unsigned int)command options:(NSDictionary *)options queue:(dispatch_queue_t)queue completion:(void (^)(void))completion;
@end

@protocol SafariRemoteClient <NSObject>
- (NSString *)bundleIdentifier;
- (NSString *)parentApplicationBundleIdentifier;
- (int)processIdentifier;
@end

@protocol SafariRemotePlayer <NSObject>
- (NSString *)identifier;
@end

@protocol SafariRemotePath <NSObject>
- (id<SafariRemoteClient>)client;
- (id<SafariRemotePlayer>)player;
- (id)origin;
@end

SafariMediaResult SendSafariMediaCommand(SafariMediaCommand command) {
    static Class<SafariRemoteRequest> requestClass;
    static dispatch_once_t load;
    // The private framework can address the local Now Playing session without
    // input-event privileges. Resolve Safari's path before sending a command.
    dispatch_once(&load, ^{
        if (dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY | RTLD_LOCAL)) {
            requestClass = (Class<SafariRemoteRequest>)NSClassFromString(@"MRNowPlayingRequest");
        }
    });
    if (![requestClass respondsToSelector:@selector(localNowPlayingPlayerPath)] ||
        ![(Class)requestClass instancesRespondToSelector:@selector(initWithPlayerPath:)] ||
        ![(Class)requestClass instancesRespondToSelector:@selector(nowPlayingPlayerPathOnQueue:completion:)] ||
        ![(Class)requestClass instancesRespondToSelector:@selector(sendCommand:options:queue:completion:)]) {
        return SafariMediaResultUnavailable;
    }

    id localRoute = [requestClass localNowPlayingPlayerPath];
    if (!localRoute) return SafariMediaResultUnavailable;

    dispatch_queue_t queue = dispatch_queue_create("shixpeer.play.safari-media-remote", DISPATCH_QUEUE_SERIAL);
    dispatch_semaphore_t resolved = dispatch_semaphore_create(0);
    id<SafariRemoteRequest> discovery = [[requestClass alloc] initWithPlayerPath:localRoute];
    if (!discovery) return SafariMediaResultUnavailable;
    __block id<SafariRemotePath> local;
    [discovery nowPlayingPlayerPathOnQueue:queue completion:^(id path) {
        local = path;
        dispatch_semaphore_signal(resolved);
    }];
    if (dispatch_semaphore_wait(resolved, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC))) {
        return SafariMediaResultTimedOut;
    }

    id<SafariRemoteClient> client = [local respondsToSelector:@selector(client)] ? local.client : nil;
    NSString *bundle = [client respondsToSelector:@selector(bundleIdentifier)] ? client.bundleIdentifier : nil;
    NSString *parent = [client respondsToSelector:@selector(parentApplicationBundleIdentifier)] ?
        client.parentApplicationBundleIdentifier : nil;
    BOOL isSafari = [bundle isEqualToString:@"com.apple.Safari"] ||
        ([bundle isEqualToString:@"com.apple.WebKit.GPU"] && [parent isEqualToString:@"com.apple.Safari"]);
    id<SafariRemotePlayer> player = [local respondsToSelector:@selector(player)] ? local.player : nil;
    if (!isSafari || ![client respondsToSelector:@selector(processIdentifier)] ||
        client.processIdentifier <= 0 || ![player respondsToSelector:@selector(identifier)] ||
        !player.identifier.length || ![local respondsToSelector:@selector(origin)] || !local.origin) {
        return SafariMediaResultNoSession;
    }

    // Send only to the resolved path with explicit Safari attribution.
    id<SafariRemoteRequest> request = [[requestClass alloc] initWithPlayerPath:local];
    if (!request) return SafariMediaResultUnavailable;
    dispatch_semaphore_t completed = dispatch_semaphore_create(0);
    [request sendCommand:(unsigned int)command options:@{} queue:queue completion:^{
        dispatch_semaphore_signal(completed);
    }];
    return dispatch_semaphore_wait(completed, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)) ?
        SafariMediaResultTimedOut : SafariMediaResultSubmitted;
}
