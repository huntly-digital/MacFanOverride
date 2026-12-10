// xcrun clang -ISources/SMCKit -ISources/MacFanOverrideHelper Tests/FanActuatorChecks.c -framework IOKit -framework CoreFoundation -o /tmp/mfo-actuator-checks
// Compiling the actuator here binds its only write transport to the fake even
// when this executable is run on a supported Mac.
#define IOConnectCallStructMethod FakeControlMethod
#include "../Sources/MacFanOverrideHelper/FanActuator.c"
#include <assert.h>
#include <stdio.h>

static bool visibleFlag, acknowledgeWrite, wrongType, lastRequested;
static kern_return_t transportResult;
static bool shortReply;
static unsigned writes, openConnections;
static const io_connect_t fakePort = 1;

io_connect_t FMOpenSMC(void) {
    ++openConnections;
    return fakePort;
}

void FMCloseSMC(io_connect_t connection) {
    assert(connection == fakePort && openConnections == 1);
    --openConnections;
}

bool FMReadNumber(io_connect_t connection, const char key[4], double *value) {
    assert(connection == fakePort && memcmp(key, "FNum", 4) == 0);
    *value = 2;
    return true;
}

bool FMReadNumberWithType(io_connect_t connection, const char key[4], double *value, char type[5], uint32_t *size) {
    assert(connection == fakePort && size == NULL);
    if (memcmp(key, "Ftst", 4) == 0) {
        strcpy(type, wrongType ? "flt " : "ui8 ");
        *value = visibleFlag;
        return true;
    }
    assert(key[0] == 'F' && (key[1] == '0' || key[1] == '1'));
    bool isMode = memcmp(key + 2, "Md", 2) == 0;
    strcpy(type, isMode ? "ui8 " : "flt ");
    if (memcmp(key + 2, "Mn", 2) == 0) *value = 1350;
    else if (memcmp(key + 2, "Mx", 2) == 0) *value = 5349;
    else *value = isMode ? 3 : 0;
    return true;
}

kern_return_t FakeControlMethod(mach_port_t connection, uint32_t selector, const void *input, size_t inputSize,
                                void *output, size_t *outputSize) {
    assert(connection == fakePort && selector == 2 && inputSize == sizeof(ControlPacket));
    const ControlPacket *request = input;
    ControlPacket *reply = output;
    assert(request->key == 0x46747374 && request->operation == 6 && request->size == 1);
    assert(request->bytes[0] <= 1);
    lastRequested = request->bytes[0] != 0;
    ++writes;
    *outputSize = shortReply ? 0 : sizeof(*reply);
    reply->result = acknowledgeWrite ? 0 : 0x82;
    return transportResult;
}

static bool observedDiagnostic(void) {
    MFControlFan fans[2];
    int32_t flag;
    assert(MFControlRead(fans, &flag));
    return flag != 0;
}

int main(void) {
    acknowledgeWrite = true;
    assert(MFSetDiagnostic(true) && writes == 1 && lastRequested);
    assert(!observedDiagnostic());
    visibleFlag = true;  // Firmware publishes an acknowledged write on a later sample.
    assert(observedDiagnostic());
    assert(!MFSetDiagnostic(true) && writes == 1);
    assert(MFSetDiagnostic(false) && writes == 2 && !lastRequested && observedDiagnostic());
    visibleFlag = false;
    assert(!observedDiagnostic());

    assert(MFSetDiagnostic(true) && lastRequested && !observedDiagnostic());
    assert(MFSetDiagnostic(false) && !lastRequested && writes == 4);
    acknowledgeWrite = false;
    assert(!MFSetDiagnostic(true) && writes == 5);
    acknowledgeWrite = true;
    transportResult = KERN_FAILURE;
    assert(!MFSetDiagnostic(true) && writes == 6);
    transportResult = KERN_SUCCESS;
    shortReply = true;
    assert(!MFSetDiagnostic(true) && writes == 7);
    wrongType = true;
    assert(!MFSetDiagnostic(true) && writes == 7 && openConnections == 0);
    puts("PASS: command acknowledgement, delayed enable and disable, SMC refusal, transport failure and invalid metadata");
}
