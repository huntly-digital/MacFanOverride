#ifndef MAC_FAN_OVERRIDE_POWER_READINGS_H
#define MAC_FAN_OVERRIDE_POWER_READINGS_H

// Whole-system power from the SMC (PSTR), in watts; NaN when unavailable.
double FMReadSystemWatts(void);

// Average GPU power since the previous call, from IOReport's Energy Model; NaN on the
// first call or when IOReport is unavailable. Call on one serial queue only.
double FMReadGPUWatts(void);

#endif
