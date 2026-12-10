#ifndef MFO_FAN_ACTUATOR_H
#define MFO_FAN_ACTUATOR_H
#include <stdbool.h>
#include <stdint.h>
typedef struct { int32_t mode, target, actual, minimum, maximum; } MFControlFan;
bool MFControlRead(MFControlFan fans[2], int32_t *diagnosticFlag);
bool MFControlManual(int32_t index, bool expectedDiagnostic);
bool MFControlTarget(int32_t index, int32_t rpm, bool expectedDiagnostic);
bool MFControlAuto(int32_t index, bool expectedDiagnostic);
// Success acknowledges the command. Observe MFControlRead on a later sample
// to confirm that the firmware actually applied it.
bool MFSetDiagnostic(bool enabled);
bool MFCompetingApp(void);
int MFThermalLevel(void);
bool MFWatchPower(void (*onSleepOrWake)(intptr_t, bool));
void MFAcknowledgeSleep(intptr_t token);
#endif
