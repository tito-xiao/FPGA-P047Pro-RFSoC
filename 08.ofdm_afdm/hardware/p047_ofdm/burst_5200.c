/* Warm A53 test for the already initialized 5.2 GHz OFDM profile.
 * The helper, mailbox and stack live in unused DDR above the loaded firmware.
 * The A53 owns the stop deadline even if the host disconnects. */
#include "xil_cache.h"
#include "xil_io.h"
#include "xparameters.h"
#include "xrfdc.h"

extern XRFdc RFdcInstPtr;
extern volatile u32 p047_5200_status;

#define CTRL XPAR_UP_AXI_0_BASEADDR
#define GATE (CTRL + 0x04U)
#define RF_BASE XPAR_USP_RF_DATA_CONVERTER_0_BASEADDR
#ifndef SECONDS_ON
#define SECONDS_ON 8U
#endif
#if SECONDS_ON < 1 || SECONDS_ON > 30
#error "This timed observation firmware supports 1 to 30 seconds"
#endif

static volatile struct {
    u32 stage, requested_ua, current_ua, counter_hz;
} *const result = (void *)0x02010000UL;

static void report(u32 stage)
{
    result->stage = stage;
    Xil_DCacheFlushRange((INTPTR)result, sizeof(*result));
}

static u64 ticks(void)
{
    u64 count;
    __asm__ volatile("isb; mrs %0, cntpct_el0" : "=r"(count));
    return count;
}

static u32 run_burst(void)
{
    u64 frequency;
    __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(frequency));
    result->counter_hz = (u32)frequency;
    result->requested_ua = result->current_ua = 0;
    report(1);
    if (p047_5200_status != 0x52000001U || Xil_In32(GATE) != 0 ||
        Xil_In32(CTRL + 0x18U) != 1 || Xil_In32(CTRL + 0x1cU) != 1 ||
        Xil_In32(XPAR_CLK_WIZ_0_BASEADDR + 4U) != 1 ||
        (Xil_In32(RF_BASE + 0xa094U) & 0xffffU) != 0xe1b1U ||
        (Xil_In32(RF_BASE + 0xa098U) & 0xffffU) != 0xc71cU ||
        (Xil_In32(RF_BASE + 0xa09cU) & 0xffffU) != 0x71c8U)
        return 0xbad00001U;
    if (frequency < 1000000U || frequency > 1000000000U)
        return 0xbad00002U;
    u64 start = ticks();
    for (unsigned i = 0; i < 10000 && ticks() == start; ++i) { }
    if (ticks() <= start)
        return 0xbad00002U;

    u32 coupling = Xil_In32(RF_BASE + XRFDC_DAC_TILE_CTRL_STATS_ADDR(1) +
                             XRFDC_CPL_TYPE_OFFSET);
    u32 requested = coupling == 0 ? 2250U : 6400U;
    u32 current = 0;
    result->requested_ua = requested;
    if (XRFdc_SetDACVOP(&RFdcInstPtr, 1, 0, requested) != XRFDC_SUCCESS ||
        XRFdc_GetOutputCurr(&RFdcInstPtr, 1, 0, &current) != XRFDC_SUCCESS)
        return 0xbad00003U;
    result->current_ua = current;
    /* The Gen 3 driver quantizes the current in 43.75 uA steps. */
    if (current > requested || requested - current >= 44U)
        return 0xbad00004U;

    start = ticks();
    Xil_Out32(GATE, 1);
    if (Xil_In32(GATE) != 1)
        return 0xbad00005U;
    report(2);
    while (ticks() - start < SECONDS_ON * frequency) { }
    return 3;
}

__attribute__((noreturn)) void p047_burst_main(void)
{
    u32 status = run_burst();
    Xil_Out32(GATE, 0);
    report(Xil_In32(GATE) == 0 ? status : 0xbad00006U);
    for (;;) __asm__ volatile("wfe");
}

/* This is a warm entry. Keep the initialized A53 MMU and driver context. */
__asm__(".pushsection .text.entry,\"ax\"\n"
        ".global p047_burst_entry\n"
        "p047_burst_entry:\n"
        "ldr x9, =0x02020000\n"
        "mov sp, x9\n"
        "b p047_burst_main\n"
        ".popsection\n");
