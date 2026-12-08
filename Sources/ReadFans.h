#ifndef MAC_FAN_OVERRIDE_READ_FANS_H
#define MAC_FAN_OVERRIDE_READ_FANS_H

#include <stdint.h>
#include <stdbool.h>

bool FMIsMac15_7(void);

enum { FMMaxFans = 10 };

// Values are RPM. Zero is valid. A negative field is unavailable independently
// of other fields. Actual may be below minimum when a fan stops under Auto.
typedef struct {
    int32_t actual;
    int32_t minimum;
    int32_t maximum;
} FMFanInfo;

// Fan count, or -1 if the service or count could not be read.
int fm_read_fan_info(FMFanInfo data[FMMaxFans]);
int fm_read_fans(int32_t rpm[FMMaxFans]);

#endif
