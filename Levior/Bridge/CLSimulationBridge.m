#import "CLSimulationBridge.h"
#import <dlfcn.h>

@protocol LeviorCLSimulationManagerRuntime <NSObject>
@property (assign, nonatomic) uint8_t locationDeliveryBehavior;
@property (assign, nonatomic) double locationDistance;
@property (assign, nonatomic) double locationInterval;
@property (assign, nonatomic) double locationSpeed;
@property (assign, nonatomic) uint8_t locationRepeatBehavior;
- (void)clearSimulatedLocations;
- (void)startLocationSimulation;
- (void)stopLocationSimulation;
- (void)appendSimulatedLocation:(CLLocation *)location;
- (void)flush;
@end

typedef CFTypeRef _Nullable (*LeviorSecTaskCreateFromSelfFn)(CFAllocatorRef _Nullable allocator);
typedef CFTypeRef _Nullable (*LeviorSecTaskCopyValueForEntitlementFn)(
    CFTypeRef task,
    CFStringRef entitlement,
    CFErrorRef _Nullable * _Nullable error
);

@interface CLSimulationBridge ()
@property (nonatomic, strong, nullable) id<LeviorCLSimulationManagerRuntime> simManager;
@property (nonatomic, assign) BOOL simulationActive;
@end

@implementation CLSimulationBridge

+ (instancetype)shared {
    static CLSimulationBridge *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[CLSimulationBridge alloc] init];
    });
    return instance;
}

- (BOOL)isRuntimeClassPresent {
    return NSClassFromString(@"CLSimulationManager") != nil;
}

- (BOOL)hasSimulationEntitlement {
    void *handle = RTLD_DEFAULT;
    LeviorSecTaskCreateFromSelfFn createFn =
        (LeviorSecTaskCreateFromSelfFn)dlsym(handle, "SecTaskCreateFromSelf");
    LeviorSecTaskCopyValueForEntitlementFn copyFn =
        (LeviorSecTaskCopyValueForEntitlementFn)dlsym(handle, "SecTaskCopyValueForEntitlement");

    if (createFn == NULL || copyFn == NULL) {
        // Fallback if Security symbols change: allow attempt if runtime class exists
        return self.isRuntimeClassPresent;
    }

    CFTypeRef task = createFn(kCFAllocatorDefault);
    if (task == NULL) {
        return NO;
    }

    CFTypeRef val = copyFn(task, CFSTR("com.apple.locationd.simulation"), NULL);
    BOOL granted = NO;
    if (val != NULL) {
        if (CFGetTypeID(val) == CFBooleanGetTypeID()) {
            granted = CFBooleanGetValue((CFBooleanRef)val);
        }
        CFRelease(val);
    }
    CFRelease(task);
    return granted;
}

- (nullable id<LeviorCLSimulationManagerRuntime>)ensureManager {
    if (self.simManager != nil) {
        return self.simManager;
    }
    Class cls = NSClassFromString(@"CLSimulationManager");
    if (cls == nil) {
        return nil;
    }
    id raw = [[cls alloc] init];
    if (raw == nil) {
        return nil;
    }
    id<LeviorCLSimulationManagerRuntime> typed = (id<LeviorCLSimulationManagerRuntime>)raw;
    // 0 = Immediate delivery (value 2 fails enum decode in iOS 17 locationd!);
    // 1 = RepeatLastLocation so locationd holds simulated coordinate cleanly without gaps.
    if ([typed respondsToSelector:@selector(setLocationDeliveryBehavior:)]) {
        typed.locationDeliveryBehavior = 0;
    }
    if ([typed respondsToSelector:@selector(setLocationRepeatBehavior:)]) {
        typed.locationRepeatBehavior = 1;
    }
    if ([typed respondsToSelector:@selector(setLocationInterval:)]) {
        typed.locationInterval = 1.0;
    }
    self.simManager = typed;
    return typed;
}

- (BOOL)pushSimulatedLocation:(CLLocation *)location error:(NSError * _Nullable * _Nullable)error {
    @synchronized (self) {
        id<LeviorCLSimulationManagerRuntime> mgr = [self ensureManager];
        if (mgr == nil) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"app.levior.ios.sim"
                                             code:1001
                                         userInfo:@{NSLocalizedDescriptionKey: @"当前系统环境未找到 CLSimulationManager"}];
            }
            return NO;
        }

        if (!self.hasSimulationEntitlement) {
            if (error != NULL) {
                *error = [NSError errorWithDomain:@"app.levior.ios.sim"
                                             code:1002
                                         userInfo:@{NSLocalizedDescriptionKey: @"缺少 com.apple.locationd.simulation 权限，请通过 TrollStore / 巨魔安装此 IPA，或切换为免越狱隧道模式"}];
            }
            return NO;
        }

        if (!self.simulationActive) {
            // Configure behaviors once at session start; do NOT spam clearSimulatedLocations every tick!
            if ([mgr respondsToSelector:@selector(setLocationDeliveryBehavior:)]) {
                mgr.locationDeliveryBehavior = 0;
            }
            if ([mgr respondsToSelector:@selector(setLocationRepeatBehavior:)]) {
                mgr.locationRepeatBehavior = 1;
            }
            if ([mgr respondsToSelector:@selector(setLocationInterval:)]) {
                mgr.locationInterval = 1.0;
            }
            if ([mgr respondsToSelector:@selector(clearSimulatedLocations)]) {
                [mgr clearSimulatedLocations];
            }
            if ([mgr respondsToSelector:@selector(appendSimulatedLocation:)]) {
                [mgr appendSimulatedLocation:location];
            }
            if ([mgr respondsToSelector:@selector(startLocationSimulation)]) {
                [mgr startLocationSimulation];
            }
            self.simulationActive = YES;
        } else {
            // Stream update in place without clearing active simulation (eliminates real-GPS flash gaps)
            if ([mgr respondsToSelector:@selector(appendSimulatedLocation:)]) {
                [mgr appendSimulatedLocation:location];
            }
        }
        if ([mgr respondsToSelector:@selector(flush)]) {
            [mgr flush];
        }
        return YES;
    }
}

- (void)stopSimulation {
    @synchronized (self) {
        id<LeviorCLSimulationManagerRuntime> mgr = self.simManager ?: [self ensureManager];
        if (mgr != nil) {
            if ([mgr respondsToSelector:@selector(stopLocationSimulation)]) {
                [mgr stopLocationSimulation];
            }
            if ([mgr respondsToSelector:@selector(clearSimulatedLocations)]) {
                [mgr clearSimulatedLocations];
            }
            if ([mgr respondsToSelector:@selector(flush)]) {
                [mgr flush];
            }
        }
        self.simulationActive = NO;
    }
}

@end
