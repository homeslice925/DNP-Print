#include <cups/cups.h>
#include <cups/raster.h>
#include <stdint.h>
#include <stdbool.h>

bool dnpHeader(const char *path, const char *options, cups_page_header2_t *header);
bool dnpEditICC(const void *original, uint32_t length, const uint16_t *curves, const char *name,
                void *buffer, uint32_t *outputSize);
void *dnpOpenTransform(const void *icc, uint32_t length, bool proof);
void dnpCloseTransform(void *transform);
void dnpConvert(void *transform, const uint8_t *input, uint8_t *output, uint32_t count);
void dnpPhotoColor(uint8_t *pixels, uint32_t count, int vibrance, int contrast, int yellow, int shadows);
