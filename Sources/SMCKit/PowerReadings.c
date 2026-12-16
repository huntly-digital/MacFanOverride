#include "PowerReadings.h"
#include "SMCRead.h"
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <mach/mach_time.h>
#include <math.h>

double FMReadSystemWatts(void) {
    io_connect_t connection = FMSharedSMC();
    if (connection == IO_OBJECT_NULL) return NAN;
    double watts = NAN;
    bool ok = FMReadNumber(connection, "PSTR", &watts);
    if (!ok) FMDropSharedSMC(connection);
    return ok && isfinite(watts) && watts >= 0 && watts < 2000 ? watts : NAN;
}

// IOReport is a private library, so it is loaded at run time and every symbol is optional.
typedef CFDictionaryRef (*CopyChannelsFn)(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
typedef void *(*CreateSubscriptionFn)(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
typedef CFDictionaryRef (*CreateSamplesFn)(void *, CFMutableDictionaryRef, CFTypeRef);
typedef CFDictionaryRef (*CreateDeltaFn)(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
typedef CFStringRef (*ChannelStringFn)(CFDictionaryRef);
typedef int64_t (*ChannelValueFn)(CFDictionaryRef, int32_t);

static struct {
    bool tried;
    void *subscription;
    CFMutableDictionaryRef channels;
    CFDictionaryRef last;
    uint64_t lastTime;
    CreateSamplesFn samples;
    CreateDeltaFn delta;
    ChannelStringFn name, unit;
    ChannelValueFn value;
} io;

static void setUp(void) {
    io.tried = true;
    void *lib = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY);
    if (!lib) return;
    CopyChannelsFn copy = (CopyChannelsFn)dlsym(lib, "IOReportCopyChannelsInGroup");
    CreateSubscriptionFn create = (CreateSubscriptionFn)dlsym(lib, "IOReportCreateSubscription");
    io.samples = (CreateSamplesFn)dlsym(lib, "IOReportCreateSamples");
    io.delta = (CreateDeltaFn)dlsym(lib, "IOReportCreateSamplesDelta");
    io.name = (ChannelStringFn)dlsym(lib, "IOReportChannelGetChannelName");
    io.unit = (ChannelStringFn)dlsym(lib, "IOReportChannelGetUnitLabel");
    io.value = (ChannelValueFn)dlsym(lib, "IOReportSimpleGetIntegerValue");
    if (!copy || !create || !io.samples || !io.delta || !io.name || !io.unit || !io.value) return;
    CFDictionaryRef found = copy(CFSTR("Energy Model"), NULL, 0, 0, 0);
    if (!found) return;
    CFMutableDictionaryRef wanted = CFDictionaryCreateMutableCopy(NULL, 0, found);
    CFRelease(found);
    CFMutableDictionaryRef subscribed = NULL;
    io.subscription = create(NULL, wanted, &subscribed, 0, NULL);
    CFRelease(wanted);
    io.channels = subscribed;
    if (!io.channels) io.subscription = NULL;
}

static double joules(CFStringRef unit) {
    if (!unit) return 0;
    if (CFStringCompare(unit, CFSTR("mJ"), 0) == kCFCompareEqualTo) return 1e-3;
    if (CFStringCompare(unit, CFSTR("uJ"), 0) == kCFCompareEqualTo) return 1e-6;
    if (CFStringCompare(unit, CFSTR("nJ"), 0) == kCFCompareEqualTo) return 1e-9;
    return 0;
}

double FMReadGPUWatts(void) {
    if (!io.tried) setUp();
    if (!io.subscription) return NAN;
    CFDictionaryRef now = io.samples(io.subscription, io.channels, NULL);
    uint64_t time = mach_absolute_time();
    double watts = NAN;
    if (now && io.last) {
        mach_timebase_info_data_t base;
        mach_timebase_info(&base);
        double seconds = (double)(time - io.lastTime) * base.numer / base.denom / 1e9;
        CFDictionaryRef delta = io.delta(io.last, now, NULL);
        CFArrayRef list = delta ? CFDictionaryGetValue(delta, CFSTR("IOReportChannels")) : NULL;
        if (list && seconds > 0.2) {
            double energy = 0;
            for (CFIndex i = 0; i < CFArrayGetCount(list); i++) {
                CFDictionaryRef channel = CFArrayGetValueAtIndex(list, i);
                CFStringRef name = io.name(channel);
                if (name && CFStringCompare(name, CFSTR("GPU Energy"), 0) == kCFCompareEqualTo) {
                    energy += (double)io.value(channel, 0) * joules(io.unit(channel));
                }
            }
            watts = energy / seconds;
        }
        if (delta) CFRelease(delta);
    }
    if (io.last) CFRelease(io.last);
    io.last = now;
    io.lastTime = time;
    return watts;
}
