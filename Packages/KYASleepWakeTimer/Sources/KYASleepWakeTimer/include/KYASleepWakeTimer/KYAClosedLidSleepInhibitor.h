//
//  KYAClosedLidSleepInhibitor.h
//  KYASleepWakeTimer
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Prevents a portable Mac from going to sleep when its lid is closed.
///
/// `caffeinate` and power assertions only prevent idle sleep. This class changes
/// the clamshell sleep state of the kernel's power management root domain instead,
/// which neither requires root privileges nor additional sandbox entitlements.
///
/// The state is global and is not reset by the kernel when the app exits. Every
/// call to `activate` must be balanced with a call to `deactivate`.
@interface KYAClosedLidSleepInhibitor : NSObject

/// Returns YES while closing the lid does not put the Mac to sleep.
@property (atomic, readonly, getter=isActive) BOOL active;

/// Prevents sleep when the lid is closed. Does nothing if already active.
- (void)activate;

/// Restores the default behavior. If the lid is currently closed,
/// the Mac will immediately go to sleep. Does nothing if not active.
- (void)deactivate;

/// Restores the default behavior even if this instance is not active,
/// e.g. because a previous instance of the app crashed or was killed.
- (void)reset;

@end

NS_ASSUME_NONNULL_END
