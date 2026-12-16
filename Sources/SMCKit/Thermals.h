#ifndef MAC_FAN_OVERRIDE_THERMALS_H
#define MAC_FAN_OVERRIDE_THERMALS_H

#include <stdbool.h>

// Number of direct and aggregate temperature channels for this Mac.
// Unsupported models return zero. Indices remain stable across failed reads.
int FMThermalCount(void);
const char *FMThermalID(int index);
const char *FMThermalLabel(int index);

// Synchronous; call on the serial sampling queue. Every provided slot is
// overwritten. NaN marks unavailable data for this specific sampling pass.
// wanted (one flag per channel, or NULL for all) skips channels nobody needs;
// an average pulls in the channels it is made of.
void FMReadThermals(double *celsius, int capacity, const bool *wanted);

#endif
