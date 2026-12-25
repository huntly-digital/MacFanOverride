#include "FanActuator.h"
#include "SMCRead.h"
#include <libproc.h>
#include <IOKit/IOMessage.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <dispatch/dispatch.h>
#include <math.h>
#include <os/log.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

// The public operations address two mode keys, two target keys and the paired
// mode flag. The engine journals ownership before issuing any operation.
typedef struct {
    uint32_t key;
    uint8_t pad0[24];
    uint32_t size;
    uint8_t pad1[8], result, status, operation, pad2[5], bytes[32];
} ControlPacket;
_Static_assert(sizeof(ControlPacket) == 80, "AppleSMC packet size");

static bool readDiagnostic(io_connect_t connection, bool *enabled) {
    double value;
    char type[5];
    if (!FMReadNumberWithType(connection, "Ftst", &value, type, NULL) ||
        strcmp(type, "ui8 ") != 0 || (value != 0 && value != 1)) return false;
    *enabled = value == 1;
    return true;
}

static bool writeControl(io_connect_t connection, ControlPacket *request) {
    request->operation = 6;
    ControlPacket reply = {0};
    size_t size = sizeof(reply);
    kern_return_t transport = IOConnectCallStructMethod(connection, 2, request, sizeof(*request), &reply, &size);
    if (transport != KERN_SUCCESS || size != sizeof(reply)) {
        os_log_error(OS_LOG_DEFAULT, "SMC write %{public}08x: transport %{public}d, reply bytes %{public}zu",
                     request->key, transport, size);
        return false;
    }
    if (reply.result != 0) {
        os_log_info(OS_LOG_DEFAULT, "SMC write %{public}08x: controller result %{public}02x", request->key, reply.result);
        return false;
    }
    return true;
}
static bool indexed(io_connect_t c, int index, const char suffix[2], const char *expected, int32_t *out) {
    char key[4] = {'F', (char)('0' + index), suffix[0], suffix[1]}, type[5];
    double value;
    if (!FMReadNumberWithType(c, key, &value, type, NULL) || strcmp(type, expected) ||
        !isfinite(value) || value < 0 || value > 65535) return false;
    *out = (int32_t)lround(value);
    return true;
}
bool MFControlRead(MFControlFan fans[2], int32_t *flag) {
    io_connect_t c = FMOpenSMC();
    if (!c || !fans || !flag) { FMCloseSMC(c); return false; }
    double number;
    bool diagnostic;
    bool ok = FMReadNumber(c, "FNum", &number) && number == 2 &&
              readDiagnostic(c, &diagnostic);
    if (ok) *flag = diagnostic;
    for (int i=0; i<2 && ok; i++) {
        ok = indexed(c,i,"Md","ui8 ",&fans[i].mode) && indexed(c,i,"Tg","flt ",&fans[i].target) &&
             indexed(c,i,"Ac","flt ",&fans[i].actual) && indexed(c,i,"Mn","flt ",&fans[i].minimum) &&
             indexed(c,i,"Mx","flt ",&fans[i].maximum) &&
             fans[i].minimum > 0 && fans[i].minimum < fans[i].maximum;
    }
    FMCloseSMC(c);
    return ok;
}

static bool set(int index, int mode, int rpm, bool expectedDiagnostic) {
    if (index < 0 || index > 1) return false;
    io_connect_t c = FMOpenSMC();
    if (!c) return false;
    int32_t currentMode, min, max;
    bool ok = indexed(c,index,"Md","ui8 ",&currentMode);
    ControlPacket request = {0};
    char last1, last2;
    if (mode >= 0) {
        last1='M'; last2='d'; request.size=1; request.bytes[0]=(uint8_t)mode;
        ok = ok && (mode == 1 ? (currentMode == 0 || currentMode == 3) : currentMode == 1);
    } else {
        last1='T'; last2='g'; request.size=4;
        ok = ok && currentMode == 1 && indexed(c,index,"Mn","flt ",&min) && indexed(c,index,"Mx","flt ",&max) &&
             rpm >= min && rpm <= max && min > 0 && min < max;
        const float value = (float)rpm; memcpy(request.bytes,&value,sizeof(value));
    }
    request.key = (uint32_t)'F' << 24 | (uint32_t)('0'+index) << 16 | (uint32_t)last1 << 8 | (uint32_t)last2;
    bool diagnostic;
    ok = ok && readDiagnostic(c, &diagnostic) && diagnostic == expectedDiagnostic &&
         writeControl(c, &request);
    FMCloseSMC(c);
    return ok;
}
bool MFControlManual(int32_t index, bool expectedDiagnostic) { return set(index, 1, 0, expectedDiagnostic); }
bool MFControlTarget(int32_t index, int32_t rpm, bool expectedDiagnostic) {
    return set(index, -1, rpm, expectedDiagnostic);
}
bool MFControlAuto(int32_t index, bool expectedDiagnostic) { return set(index, 0, 0, expectedDiagnostic); }

bool MFSetDiagnostic(bool enabled) {
    io_connect_t connection = FMOpenSMC();
    if (!connection) return false;
    const uint32_t flagKey = (uint32_t)'F' << 24 | (uint32_t)'t' << 16 | (uint32_t)'s' << 8 | 't';
    ControlPacket request = { .key = flagKey, .size = 1, .bytes = { enabled } };
    bool observed;
    // A pending enable can still read as zero. A journaled rollback sends
    // disable even then, so that the last request seen by firmware is Auto.
    bool ok = readDiagnostic(connection, &observed) && (!enabled || !observed) && writeControl(connection, &request);
    FMCloseSMC(connection);
    return ok;
}

int MFThermalLevel(void) {
    // An independent helper read; UI display values may be stale or absent.
    // Loss of any qualified die zone disqualifies manual control (-1), and so does an implausibly
    // cold CPU zone. A power-gated GPU reports below zero (Tg05 -1.95 on battery at idle): that is
    // an idle GPU, not a lost one. 0: below 85 °C, 1: hot, 2: 100 °C or more.
    static const char *keys[] = {"Te05","Tp0V","Tg05"};
    io_connect_t c = FMOpenSMC();
    if (!c) { os_log(OS_LOG_DEFAULT, "MacFanOverride helper: die read could not open AppleSMC"); return -1; }
    int level = 0;
    for (unsigned i=0; i<sizeof(keys)/sizeof(keys[0]); i++) {
        double v; char type[5];
        bool read = FMReadNumberWithType(c, keys[i], &v, type, NULL);
        bool gpu = keys[i][1] == 'g';
        if (gpu && read && !strcmp(type,"flt ") && isfinite(v) && v > -40 && v < 15) continue;
        if (!read || strcmp(type,"flt ") || !isfinite(v) || v < 15) {
            os_log(OS_LOG_DEFAULT, "MacFanOverride helper: die %{public}s unusable: read %d type '%{public}s' value %.2f",
                   keys[i], read, type, read ? v : -1.0);
            level = -1; break;
        }
        if (v >= 100) level = 2;
        else if (v >= 85 && level < 1) level = 1;
    }
    FMCloseSMC(c);
    return level;
}

bool MFCompetingApp(void) {
    // The engine asks up to 9 times per operation, and each scan walks every process. A clean answer is kept
    // for less than the 1 s between daemon ticks, so the next tick always scans. Hardware queue only.
    static uint64_t cleanUntil;
    const uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    if (now < cleanUntil) return false;
    const char *names[] = {"/Macs Fan Control.app/Contents/MacOS/Macs Fan Control",
                           "/TG Pro.app/Contents/MacOS/TG Pro"};
    int count = proc_listallpids(NULL, 0);
    if (count <= 0) return true;
    int capacity = count + 64;
    pid_t *pids = calloc((size_t)capacity,sizeof(*pids));
    if (!pids) return true;
    count = proc_listallpids(pids, capacity * (int)sizeof(*pids));
    bool found = count <= 0 || count >= capacity;
    for (int i=0; i<count && !found; i++) {
        char path[PROC_PIDPATHINFO_MAXSIZE];
        if (proc_pidpath(pids[i], path, sizeof(path)) <= 0) continue;
        for (unsigned n=0; n<sizeof(names)/sizeof(names[0]); n++) {
            size_t a=strlen(path), b=strlen(names[n]);
            if (a>=b && !strcmp(path+a-b,names[n])) { found=true; break; }
        }
    }
    free(pids);
    if (!found) cleanUntil = now + 500 * NSEC_PER_MSEC;
    return found;
}

static io_connect_t powerRoot;
static IONotificationPortRef powerPort;
static io_object_t powerNotifier;
static void (*powerChange)(intptr_t, bool);

static void powerEvent(void *unused, io_service_t service, natural_t message, void *value) {
    (void)unused; (void)service;
    if (message == kIOMessageSystemWillSleep) powerChange((intptr_t)value, true);
    if (message == kIOMessageSystemHasPoweredOn) powerChange(0, false);
    if (message == kIOMessageCanSystemSleep)
        IOAllowPowerChange(powerRoot, (long)value);
}

void MFAcknowledgeSleep(intptr_t token) { IOAllowPowerChange(powerRoot, (long)token); }

bool MFWatchPower(void (*onSleepOrWake)(intptr_t, bool)) {
    if (!onSleepOrWake) return false;
    powerChange = onSleepOrWake;
    powerRoot = IORegisterForSystemPower(NULL, &powerPort, powerEvent, &powerNotifier);
    if (!powerRoot || !powerPort) return false;
    IONotificationPortSetDispatchQueue(powerPort, dispatch_get_main_queue());
    return true;
}
