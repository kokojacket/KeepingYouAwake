//
//  KYAClosedLidSleepInhibitor.m
//  KYASleepWakeTimer
//

#import <KYASleepWakeTimer/KYAClosedLidSleepInhibitor.h>
#import <KYACommon/KYACommon.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <IOKit/pwr_mgt/IOPMLibDefs.h>
#import <signal.h>

/// powerd shares the clamshell sleep state with us and resets it, e.g. after an
/// external display was disconnected. Re-apply the state regularly to win it back.
static const uint64_t KYAClosedLidRefreshInterval = 5 * NSEC_PER_SEC;

static IOReturn KYASetClosedLidSleepDisabled(BOOL disabled)
{
    io_connect_t connection = IOPMFindPowerManagement(kIOMainPortDefault);
    if(connection == IO_OBJECT_NULL)
    {
        return kIOReturnNotFound;
    }
    
    uint64_t input = disabled ? 1 : 0;
    IOReturn result = IOConnectCallScalarMethod(connection, kPMSetClamshellSleepState, &input, 1, NULL, NULL);
    IOServiceClose(connection);
    return result;
}

static void KYAIgnoreSignal(int signal) {}

@interface KYAClosedLidSleepInhibitor ()
@property (atomic, readwrite, getter=isActive) BOOL active;
@property (nonatomic, nullable) dispatch_source_t refreshTimer;
@property (nonatomic, nullable) dispatch_source_t terminationSignalSource;
@property (nonatomic) os_log_t log;
@end

@implementation KYAClosedLidSleepInhibitor

- (instancetype)init
{
    self = [super init];
    if(self)
    {
        self.log = KYALogCreateWithCategory("ClosedLidSleepInhibitor");
    }
    return self;
}

- (void)dealloc
{
    [self deactivate];
}

- (void)activate
{
    @synchronized(self)
    {
        if([self isActive]) { return; }
        
        IOReturn result = KYASetClosedLidSleepDisabled(YES);
        if(result != kIOReturnSuccess)
        {
            os_log_error(self.log, "Failed to prevent closed lid sleep: 0x%{public}x", result);
            return;
        }
        
        self.active = YES;
        [self startRefreshTimer];
        [self startObservingTerminationSignal];
        os_log(self.log, "Closed lid sleep is now prevented.");
    }
}

- (void)deactivate
{
    @synchronized(self)
    {
        if([self isActive] == NO) { return; }
        
        self.active = NO;
        [self stopRefreshTimer];
        [self stopObservingTerminationSignal];
        [self reset];
    }
}

- (void)reset
{
    @synchronized(self)
    {
        IOReturn result = KYASetClosedLidSleepDisabled(NO);
        if(result != kIOReturnSuccess)
        {
            os_log_error(self.log, "Failed to allow closed lid sleep: 0x%{public}x", result);
            return;
        }
        os_log(self.log, "Closed lid sleep is now allowed.");
    }
}

#pragma mark - Refresh Timer

- (void)startRefreshTimer
{
    Auto queue = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
    Auto timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(timer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)KYAClosedLidRefreshInterval),
                              KYAClosedLidRefreshInterval,
                              NSEC_PER_SEC);
    
    AutoWeak weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        [weakSelf refresh];
    });
    dispatch_resume(timer);
    self.refreshTimer = timer;
}

- (void)stopRefreshTimer
{
    if(self.refreshTimer == nil) { return; }
    
    dispatch_source_cancel(self.refreshTimer);
    self.refreshTimer = nil;
}

- (void)refresh
{
    @synchronized(self)
    {
        // The timer could have fired while it was being cancelled
        if([self isActive] == NO) { return; }
        
        IOReturn result = KYASetClosedLidSleepDisabled(YES);
        if(result != kIOReturnSuccess)
        {
            os_log_error(self.log, "Failed to refresh closed lid sleep prevention: 0x%{public}x", result);
        }
    }
}

#pragma mark - Termination Signal

// AppKit doesn't post NSApplicationWillTerminateNotification for SIGTERM, which
// would leave a Mac behind that no longer sleeps when its lid is closed.
- (void)startObservingTerminationSignal
{
    // Use an empty handler instead of SIG_IGN, because child processes
    // like `caffeinate` would inherit SIG_IGN and could not be terminated.
    signal(SIGTERM, KYAIgnoreSignal);
    
    Auto queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    Auto source = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, queue);
    
    AutoWeak weakSelf = self;
    dispatch_source_set_event_handler(source, ^{
        [weakSelf deactivate];
        raise(SIGTERM);
    });
    dispatch_resume(source);
    self.terminationSignalSource = source;
}

- (void)stopObservingTerminationSignal
{
    if(self.terminationSignalSource == nil) { return; }
    
    dispatch_source_cancel(self.terminationSignalSource);
    self.terminationSignalSource = nil;
    signal(SIGTERM, SIG_DFL);
}

@end
