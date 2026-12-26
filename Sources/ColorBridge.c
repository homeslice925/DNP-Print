#include "CUPS.h"
#include <cups/ppd.h>
#include <lcms2.h>
#include <stdlib.h>
#include <string.h>

// Interpret the installed DNP driver settings exactly as cgpdftoraster does.
// CUPS 2 includes the PPD API needed by this model's vendor raster filter.
bool dnpHeader(const char *path, const char *options, cups_page_header2_t *header) {
    ppd_file_t *ppd = ppdOpenFile(path);
    if (!ppd) return false;
    cups_option_t *opts = NULL;
    int count = cupsParseOptions(options, 0, &opts);
    ppdMarkDefaults(ppd);
    bool ok = !cupsMarkOptions(ppd, count, opts) &&
        !cupsRasterInterpretPPD(header, ppd, count, opts, NULL);
    cupsFreeOptions(count, opts);
    ppdClose(ppd);
    return ok && header->cupsColorSpace == CUPS_CSPACE_RGB && header->cupsBitsPerColor == 8 &&
        header->cupsBitsPerPixel == 24 && header->cupsColorOrder == CUPS_ORDER_CHUNKED &&
        header->cupsBytesPerLine == 3 * header->cupsWidth && header->CutMedia == 0;
}

static bool rgbPrinter(cmsHPROFILE p) {
    return p && cmsGetDeviceClass(p) == cmsSigOutputClass && cmsGetColorSpace(p) == cmsSigRgbData;
}

void *dnpOpenTransform(const void *icc, uint32_t length, bool proof) {
    cmsHPROFILE printer = cmsOpenProfileFromMem(icc, length);
    cmsHPROFILE srgb = cmsCreate_sRGBProfile();
    cmsHTRANSFORM x = NULL;
    if (rgbPrinter(printer) && srgb) {
        if (proof)
            x = cmsCreateTransform(printer, TYPE_RGB_8, srgb, TYPE_RGBA_8, INTENT_RELATIVE_COLORIMETRIC, 0);
        else
            x = cmsCreateTransform(srgb, TYPE_RGBA_8, printer, TYPE_RGB_8, INTENT_PERCEPTUAL, 0);
    }
    if (printer) cmsCloseProfile(printer);
    if (srgb) cmsCloseProfile(srgb);
    return x;
}
void dnpCloseTransform(void *transform) { if (transform) cmsDeleteTransform(transform); }
void dnpConvert(void *transform, const uint8_t *input, uint8_t *output, uint32_t count) {
    if (transform) cmsDoTransform(transform, input, output, count);
    else for (uint32_t i = 0; i < count; i++) memcpy(output + 3*i, input + 4*i, 3);
}

static uint32_t read16(const uint8_t *p) { return ((uint32_t)p[0] << 8) | p[1]; }

// DNP's v2 profiles use ICC lut16Type. Remap only the three output curves
// in each PCS-to-printer table, leaving measured device-to-PCS tables intact.
static bool remap(cmsHPROFILE p, cmsTagSignature tag, const uint16_t *curves) {
    uint32_t length = cmsReadRawTag(p, tag, NULL, 0);
    if (length < 52 || length > 16000000) return false;
    uint8_t *data = malloc(length);
    if (!data) return false;
    bool result = false;
    if (cmsReadRawTag(p, tag, data, length) != length || memcmp(data, "mft2", 4) ||
        data[8] != 3 || data[9] != 3 || data[10] < 2) goto end;
    uint32_t grid = data[10], inCount = read16(data+48), outCount = read16(data+50);
    uint32_t offset = 52 + 6 * (inCount + grid*grid*grid);
    if (inCount < 2 || outCount < 2 || offset + 6*outCount > length) goto end;
    for (uint32_t c = 0; c < 3; c++) {
        for (uint32_t j = 0; j < outCount; j++) {
            uint8_t *entry = data + offset + 2 * (c*outCount + j);
            uint16_t n = curves[c * 65536 + read16(entry)];
            entry[0] = n >> 8;
            entry[1] = n & 255;
        }
    }
    result = cmsWriteRawTag(p, tag, data, length);
end:
    free(data);
    return result;
}

bool dnpEditICC(const void *original, uint32_t length, const uint16_t *curves, const char *name,
                void *buffer, uint32_t *outputSize) {
    cmsHPROFILE p = cmsOpenProfileFromMem(original, length);
    if (!p) return false;
    cmsMLU *desc = cmsMLUalloc(NULL, 1);
    bool ok = rgbPrinter(p) && cmsGetProfileVersion(p) < 4 && desc && cmsMLUsetASCII(desc, "en", "US", name)
        && cmsWriteTag(p, cmsSigProfileDescriptionTag, desc) && cmsIsTag(p, cmsSigBToA0Tag);
    cmsTagSignature tags[] = { cmsSigBToA0Tag, cmsSigBToA1Tag, cmsSigBToA2Tag };
    for (int i=0; ok && i<3; i++) {
        if (cmsIsTag(p,tags[i]) && !cmsTagLinkedTo(p,tags[i])) ok = remap(p,tags[i],curves);
    }
    // Recompute the ICC profile's identifier for the new copy.
    if (ok) ok = cmsMD5computeID(p) && cmsSaveProfileToMem(p, buffer, outputSize);
    if (desc) cmsMLUfree(desc);
    cmsCloseProfile(p);
    return ok;
}

#include <math.h>
static inline float smooth(float x) {
    x = fminf(1.f, fmaxf(0.f, x));
    return x*x*(3.f - 2.f*x);
}

// A per-photo adjustment in encoded sRGB, before printer conversion. Ease
// into the yellow band and attenuate chroma changes on orange and red hues.
void dnpPhotoColor(uint8_t *pixels, uint32_t count, int vibrance, int contrast, int yellow, int shadows) {
    for (uint32_t i = 0; i < count; i++) {
        uint8_t *p = pixels + 4*i;
        float r=p[0], g=p[1], b=p[2];
        float hi=fmaxf(r,fmaxf(g,b)), lo=fminf(r,fminf(g,b)), span=hi-lo;
        float luma=0.2126f*r+0.7152f*g+0.0722f*b;
        float vivid=smooth((span-4.f)/32.f);
        float yellowBand=smooth(((fminf(r,g)-b)/fmaxf(span,1.f)-0.43f)/0.36f);
        float warm=smooth((r-b)/25.f)*smooth((r-g)/28.f)*(1.f-yellowBand);
        float gain = 1.f + vivid * (vibrance*0.01f*(1.f-0.7f*warm)*(1.f-span/300.f) + yellow*0.01f*yellowBand);
        float t = luma/255.f;
        float curve = contrast*0.01f*(luma-112.f)*4.f*t*(1.f-t);
        float lift = yellow*0.25f*yellowBand*vivid*4.f*t*(1.f-t);
        // Lift dark detail progressively, fading to zero in the highlights.
        float detail = shadows * smooth(luma/54.f) * (1.f-smooth((luma-54.f)/135.f));
        gain += 0.65f * detail/fmaxf(luma,20.f);
        for(int c=0; c<3; c++) {
            float v = luma + (p[c]-luma)*gain + curve + lift + detail;
            p[c]=(uint8_t)fminf(255.f,fmaxf(0.f,v+0.5f));
        }
    }
}
