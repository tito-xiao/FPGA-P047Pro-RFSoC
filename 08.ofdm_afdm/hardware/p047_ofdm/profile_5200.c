/* P047Pro DAC-229-00. Firmware initialization finishes with the OFDM gate low. */
#include <math.h>
#include <stdio.h>
#include "xil_cache.h"
#include "xil_io.h"
#include "xparameters.h"
#include "xrfdc.h"
#include "sleep.h"

#define CTRL XPAR_UP_AXI_0_BASEADDR
#define WIZ XPAR_CLK_WIZ_0_BASEADDR
#define DAC XRFDC_DAC_TILE
#define TX_TILE 1U
#define TX_BLOCK 0U
#define PLL_TILE 2U
#define DAC_MHZ 5898.24
#define CARRIER_MHZ 5200.0
#define DUC_MHZ (CARRIER_MHZ - DAC_MHZ)
#ifdef P047_COAX_5200
/* Match the vendor 1 GHz conducted loopback's full-scale DAC current. */
#define P047_DAC_CURRENT_UA 40500U
int p047_configure_coax_adc(XRFdc *rf);
#else
#define P047_DAC_CURRENT_UA 10000U
#endif

/* XSCT reads this uncached copy after each step, including partial failures. */
volatile u32 p047_5200_status;

static void status_word(u32 value)
{
    p047_5200_status = value;
    Xil_DCacheFlushRange((INTPTR)&p047_5200_status, sizeof(p047_5200_status));
}

static int failed(unsigned step)
{
    Xil_Out32(CTRL + 0x04, 0);
    Xil_Out32(CTRL + 0x1c, 0);
    status_word(0xBAD00000U | step);
    printf("P047 5200 configuration failed at step %u, TX gate cleared\n", step);
    return XST_FAILURE;
}

static int configure_dac_clocks(XRFdc *rf)
{
    XRFdc_Distribution_Settings clock = {0};
    clock.SourceType = DAC;
    clock.SourceTileId = PLL_TILE;
    clock.EdgeTypes[0] = DAC;
    clock.EdgeTypes[1] = DAC;
    clock.EdgeTileIds[0] = 0;
    clock.EdgeTileIds[1] = 3;
    clock.DistRefClkFreq = 245.76;
    clock.DistributedClock = XRFDC_DIST_OUT_OUTDIV;
    for (unsigned tile = 0; tile < 4; ++tile)
        clock.SampleRates[DAC][tile] = DAC_MHZ;
    return XRFdc_SetClkDistribution(rf, &clock);
}

static int configure_fabric_clock(void)
{
    /* clk_dac2 supplies Fs/32. 184.32 MHz * 6 / 18 = 61.44 MHz. */
    Xil_Out32(WIZ + 0x200, (6U << 8) | 1U);
    Xil_Out32(WIZ + 0x208, 18U);
    Xil_Out32(WIZ + 0x25c, 3U);
    usleep(1000);
    for (unsigned attempt = 0; attempt < 1000; ++attempt) {
        if ((Xil_In32(WIZ + 4) & 1U) &&
            Xil_In32(WIZ + 0x200) == 0x601U && Xil_In32(WIZ + 0x208) == 18U)
            return XST_SUCCESS;
        usleep(1000);
    }
    return XST_FAILURE;
}

int p047_configure_5200(XRFdc *rf)
{
    XRFdc_PLL_Settings pll, forwarded;
    XRFdc_Mixer_Settings mixer;
    u32 lock, factor, zone, mode;
    u16 inverse_sinc;

    Xil_Out32(CTRL + 0x04, 0);
    Xil_Out32(CTRL + 0x1c, 0);
    status_word(1);
    if (Xil_In32(CTRL + 0x04) != 0 || configure_dac_clocks(rf) != XST_SUCCESS)
        return failed(1);
    status_word(2);
    if (XRFdc_GetPLLConfig(rf, DAC, PLL_TILE, &pll) != XST_SUCCESS ||
        XRFdc_GetPLLConfig(rf, DAC, TX_TILE, &forwarded) != XST_SUCCESS ||
        XRFdc_GetPLLLockStatus(rf, DAC, PLL_TILE, &lock) != XST_SUCCESS)
        return failed(2);
    printf("DAC source tile2 enabled %u lock %u ref_kHz %u sample_kHz %u "
           "refdiv %u fb %u outdiv %u; tile1 sample_kHz %u\n", pll.Enabled, lock,
           (unsigned)(pll.RefClkFreq * 1000 + 0.5), (unsigned)(pll.SampleRate * 1e6 + 0.5),
           pll.RefClkDivider, pll.FeedbackDivider, pll.OutputDivider,
           (unsigned)(forwarded.SampleRate * 1e6 + 0.5));
    if (lock != XRFDC_PLL_LOCKED || !pll.Enabled ||
        fabs(pll.RefClkFreq - 245.76) > 0.002 ||
        fabs(pll.SampleRate * 1000 - DAC_MHZ) > 0.01 ||
        fabs(forwarded.SampleRate * 1000 - DAC_MHZ) > 0.01)
        return failed(2);
    if (configure_fabric_clock() != XST_SUCCESS) {
        printf("MMCM locked %08x mult %08x divider %08x\n", (unsigned)Xil_In32(WIZ + 4),
               (unsigned)Xil_In32(WIZ + 0x200), (unsigned)Xil_In32(WIZ + 0x208));
        return failed(3);
    }

    status_word(4);
    /* All four DACs share tile 2's clock and the same AXI stream clock. */
    for (unsigned tile = 0; tile < 4; ++tile) {
        for (unsigned block = 0; block < 4; block += 2) {
            if (XRFdc_SetInterpolationFactor(rf, tile, block, XRFDC_INTERP_DECIM_24X) != XST_SUCCESS)
                return failed(4);
        }
        if (XRFdc_SetupFIFO(rf, DAC, tile, 1U) != XST_SUCCESS)
            return failed(5);
    }
    status_word(6);
    if (XRFdc_SetNyquistZone(rf, DAC, TX_TILE, TX_BLOCK, XRFDC_EVEN_NYQUIST_ZONE) != XST_SUCCESS ||
        XRFdc_SetInvSincFIR(rf, TX_TILE, TX_BLOCK, XRFDC_EVEN_NYQUIST_ZONE) != XST_SUCCESS ||
        XRFdc_SetDACVOP(rf, TX_TILE, TX_BLOCK, P047_DAC_CURRENT_UA) != XST_SUCCESS ||
        XRFdc_GetMixerSettings(rf, DAC, TX_TILE, TX_BLOCK, &mixer) != XST_SUCCESS)
        return failed(6);

    /* Set the effective signed NCO directly. The real-DAC image at Fs + NCO
       carries the original complex envelope, centred at 5200 MHz. */
    mixer.MixerType = XRFDC_MIXER_TYPE_FINE;
    mixer.MixerMode = XRFDC_MIXER_MODE_C2R;
    mixer.CoarseMixFreq = XRFDC_COARSE_MIX_OFF;
    mixer.EventSource = XRFDC_EVNT_SRC_TILE;
    mixer.Freq = DUC_MHZ;
    if (XRFdc_SetMixerSettings(rf, DAC, TX_TILE, TX_BLOCK, &mixer) != XST_SUCCESS ||
        XRFdc_ResetNCOPhase(rf, DAC, TX_TILE, TX_BLOCK) != XST_SUCCESS ||
        XRFdc_UpdateEvent(rf, DAC, TX_TILE, TX_BLOCK, XRFDC_EVENT_MIXER) != XST_SUCCESS)
        return failed(7);
    if (XRFdc_GetMixerSettings(rf, DAC, TX_TILE, TX_BLOCK, &mixer) != XST_SUCCESS ||
        XRFdc_GetInterpolationFactor(rf, TX_TILE, TX_BLOCK, &factor) != XST_SUCCESS ||
        XRFdc_GetNyquistZone(rf, DAC, TX_TILE, TX_BLOCK, &zone) != XST_SUCCESS ||
        XRFdc_GetInvSincFIR(rf, TX_TILE, TX_BLOCK, &inverse_sinc) != XST_SUCCESS ||
        XRFdc_GetDataPathMode(rf, TX_TILE, TX_BLOCK, &mode) != XST_SUCCESS)
        return failed(8);
    printf("P047 5200 DAC tile1 NCO_kHz %d interp %u zone %u invsinc %u mode %u\n",
           (int)lround(mixer.Freq * 1000), factor, zone, inverse_sinc, mode);
    if (fabs(mixer.Freq - DUC_MHZ) > 0.01 || factor != 24 ||
        zone != XRFDC_EVEN_NYQUIST_ZONE || inverse_sinc != zone ||
        mode != XRFDC_DATAPATH_MODE_DUC_0_FSDIVTWO ||
        mixer.MixerType != XRFDC_MIXER_TYPE_FINE || mixer.MixerMode != XRFDC_MIXER_MODE_C2R ||
        Xil_In32(CTRL + 0x04) != 0)
        return failed(9);
#ifdef P047_COAX_5200
    status_word(10);
    if (p047_configure_coax_adc(rf) != XST_SUCCESS)
        return failed(10);
    Xil_Out32(CTRL + 0x1c, 1);
    status_word(0x52000002U);
#else
    Xil_Out32(CTRL + 0x1c, 1);
    status_word(0x52000001U);
#endif
    printf("P047 5200 ready, TX gate is 0\n");
    return XST_SUCCESS;
}
