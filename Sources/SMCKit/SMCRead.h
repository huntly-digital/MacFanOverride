#ifndef MAC_FAN_OVERRIDE_SMC_READ_H
#define MAC_FAN_OVERRIDE_SMC_READ_H

#include <IOKit/IOKitLib.h>
#include <stdbool.h>
#include <stdint.h>

// An unavailable service returns IO_OBJECT_NULL. Close once after each batch (the helper's pattern).
io_connect_t FMOpenSMC(void);
void FMCloseSMC(io_connect_t connection);

// The app's monitors share one connection for the life of the process instead of opening one per poll.
// Never close it: a call that finds it dead (after sleep, a service restart) drops it, and the next
// FMSharedSMC opens a fresh one.
io_connect_t FMSharedSMC(void);

// Reads four ASCII key bytes. The number is written only after a successful decode.
bool FMReadNumber(io_connect_t connection, const char key[4], double *number);

// type and size are optional. When key metadata is available, these describe
// the stored data even if the value cannot be read or decoded.
bool FMReadNumberWithType(io_connect_t connection, const char key[4], double *number,
                          char type[5], uint32_t *size);

#endif
