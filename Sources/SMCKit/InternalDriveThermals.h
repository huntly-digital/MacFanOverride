#ifndef MACFANOVERRIDE_INTERNAL_DRIVE_THERMALS_H
#define MACFANOVERRIDE_INTERNAL_DRIVE_THERMALS_H

#include <stdbool.h>

// Reads the built-in NVMe drive on the supported notebook. Returns true if
// the device and model were found; an unavailable SMART reading is NAN.
bool FMReadInternalDriveTemperature(char *model, int capacity, double *celsius);

#endif
