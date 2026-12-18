#include <stddef.h>
#include <stdint.h>
/// RGBA (not premultiplied) to WebP. quality 0–100. exif may be NULL. Returns 0 on failure; free *out with rewarp_webp_free.
int rewarp_webp_encode(const uint8_t *rgba, int width, int height, int stride, float quality, const uint8_t *exif, size_t exif_size, uint8_t **out, size_t *out_size);
void rewarp_webp_free(uint8_t *p);
