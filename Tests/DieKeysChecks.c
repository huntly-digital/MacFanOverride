// The list of die zones behind the thermal limit of Macs without a sensor map, read from a fake controller.
#define IOConnectCallStructMethod fakeCall
#include "../Sources/SMCKit/ReadFans.c"
#include <assert.h>
#include <stdio.h>

static const struct { const char *key, *type; } listed[] = {
    {"FNum", "ui8 "}, {"Te01", "flt "}, {"Tf14", "flt "}, {"Tg01", "flt "}, {"Tp01", "flt "}, {"Tp02", "ui8 "}, {"Tp03", "flt "}
};
enum { Listed = sizeof(listed) / sizeof(listed[0]) };
static uint32_t failingKey;

kern_return_t fakeCall(mach_port_t connection, uint32_t selector, const void *input, size_t inputSize, void *output, size_t *outputSize) {
    (void)connection; (void)selector; (void)inputSize; (void)outputSize;
    const ReadPacket *ask = input;
    ReadPacket *answer = output;
    memset(answer, 0, sizeof(*answer));
    if (ask->command == 5 && ask->key == tag("#KEY")) { answer->data[3] = Listed; return KERN_SUCCESS; }
    if (ask->command == 8) { answer->key = tag(listed[ask->index].key); return KERN_SUCCESS; }
    if (ask->key == failingKey) return kIOReturnBusy;
    // Values stay unreadable: a zone must not drop out of the limit because of that.
    if (ask->command != 9) return kIOReturnBusy;
    for (int i = 0; i < Listed; ++i) if (tag(listed[i].key) == ask->key) { answer->type = tag(listed[i].type); answer->size = 4; }
    return KERN_SUCCESS;
}

int main(void) {
    const char (*keys)[5];
    failingKey = tag("Tp03");
    assert(FMDieKeys(1, &keys) == -1); // a zone nobody could ask about: no list at all
    failingKey = 0;
    assert(FMDieKeys(1, &keys) == 4);
    assert(!strcmp(keys[0], "Te01") && !strcmp(keys[1], "Tg01") && !strcmp(keys[2], "Tp01") && !strcmp(keys[3], "Tp03"));
    puts("PASS: complete die zone list or none");
    return 0;
}
