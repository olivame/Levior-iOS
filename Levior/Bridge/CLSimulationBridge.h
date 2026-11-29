#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>

NS_ASSUME_NONNULL_BEGIN

/// Objective-C dynamic runtime bridge to CoreLocation's private CLSimulationManager.
/// Uses NSClassFromString so builds link cleanly against standard Apple iOS SDKs without private TBDs.
@interface CLSimulationBridge : NSObject

@property (class, nonatomic, readonly) CLSimulationBridge *shared;

/// YES when CLSimulationManager exists in CoreLocation runtime on this iOS build.
@property (nonatomic, readonly) BOOL isRuntimeClassPresent;

/// YES when the running binary holds `com.apple.locationd.simulation` (installed via TrollStore / Jailbreak).
@property (nonatomic, readonly) BOOL hasSimulationEntitlement;

/// Starts or updates simulated system-wide GPS location in `locationd` (imported as `throws` in Swift).
- (BOOL)pushSimulatedLocation:(CLLocation *)location error:(NSError * _Nullable * _Nullable)error;

/// Stops system-wide location simulation and restores real GPS/Wi-Fi/Cell positioning.
- (void)stopSimulation;

@end

NS_ASSUME_NONNULL_END
