/* J14 uses dual ADC tile 1, block 0. RF is in the third Nyquist zone. */
#include <math.h>
#include <stdio.h>
#include "xrfdc.h"

#define RX_TILE 1U
#define RX_BLOCK 0U
#define ADC_MHZ 4915.2
#define RF_MHZ 5200.0

int p047_configure_coax_adc(XRFdc *rf)
{
    XRFdc_PLL_Settings pll;
    XRFdc_Mixer_Settings mixer;
    u32 lock, decimation, zone, current;
    u8 fifo;
    const double ddc = ADC_MHZ - RF_MHZ;

    if (XRFdc_GetPLLConfig(rf, XRFDC_ADC_TILE, RX_TILE, &pll) != XST_SUCCESS ||
        XRFdc_GetPLLLockStatus(rf, XRFDC_ADC_TILE, RX_TILE, &lock) != XST_SUCCESS ||
        lock != XRFDC_PLL_LOCKED || fabs(pll.SampleRate * 1000.0 - ADC_MHZ) > 0.01)
        return XST_FAILURE;

    for (unsigned tile = 0; tile < 4; ++tile) {
        for (unsigned block = 0; block < 2; ++block) {
            if (XRFdc_SetDecimationFactor(rf, tile, block, XRFDC_INTERP_DECIM_20X) != XST_SUCCESS)
                return XST_FAILURE;
        }
        if (XRFdc_SetupFIFO(rf, XRFDC_ADC_TILE, tile, 1) != XST_SUCCESS)
            return XST_FAILURE;
    }

    if (XRFdc_SetNyquistZone(rf, XRFDC_ADC_TILE, RX_TILE, RX_BLOCK, XRFDC_ODD_NYQUIST_ZONE) != XST_SUCCESS ||
        XRFdc_GetMixerSettings(rf, XRFDC_ADC_TILE, RX_TILE, RX_BLOCK, &mixer) != XST_SUCCESS)
        return XST_FAILURE;
    mixer.MixerMode = XRFDC_MIXER_MODE_R2C;
    mixer.MixerType = XRFDC_MIXER_TYPE_FINE;
    mixer.CoarseMixFreq = XRFDC_COARSE_MIX_OFF;
    mixer.EventSource = XRFDC_EVNT_SRC_TILE;
    mixer.PhaseOffset = 0.0;
    mixer.Freq = ddc;
    if (XRFdc_SetMixerSettings(rf, XRFDC_ADC_TILE, RX_TILE, RX_BLOCK, &mixer) != XST_SUCCESS ||
        XRFdc_ResetNCOPhase(rf, XRFDC_ADC_TILE, RX_TILE, RX_BLOCK) != XST_SUCCESS ||
        XRFdc_UpdateEvent(rf, XRFDC_ADC_TILE, RX_TILE, RX_BLOCK, XRFDC_EVENT_MIXER) != XST_SUCCESS)
        return XST_FAILURE;

    if (XRFdc_GetMixerSettings(rf, XRFDC_ADC_TILE, RX_TILE, RX_BLOCK, &mixer) != XST_SUCCESS ||
        XRFdc_GetDecimationFactor(rf, RX_TILE, RX_BLOCK, &decimation) != XST_SUCCESS ||
        XRFdc_GetNyquistZone(rf, XRFDC_ADC_TILE, RX_TILE, RX_BLOCK, &zone) != XST_SUCCESS ||
        XRFdc_GetFIFOStatus(rf, XRFDC_ADC_TILE, RX_TILE, &fifo) != XST_SUCCESS ||
        XRFdc_GetOutputCurr(rf, 1, 0, &current) != XST_SUCCESS)
        return XST_FAILURE;
    printf("P047 COAX ADC J14 Fs_kHz %u DDC_kHz %d decim %u zone_parity %u FIFO %u lock %u, DAC J22 %u uA\n",
           (unsigned)lround(pll.SampleRate * 1e6), (int)lround(mixer.Freq * 1000),
           decimation, zone, (unsigned)fifo, lock, current);
    return (fabs(mixer.Freq - ddc) < 0.005 && mixer.MixerMode == XRFDC_MIXER_MODE_R2C &&
            mixer.MixerType == XRFDC_MIXER_TYPE_FINE && decimation == 20 &&
            zone == XRFDC_ODD_NYQUIST_ZONE && fifo == 1) ? XST_SUCCESS : XST_FAILURE;
}
