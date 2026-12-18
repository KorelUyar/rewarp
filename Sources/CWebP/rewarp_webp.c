#include "rewarp_webp.h"
#include <stdlib.h>
#include <string.h>
#include <webp/encode.h>
#include <webp/mux.h>

int rewarp_webp_encode(const uint8_t *rgba, int width, int height, int stride, float quality, const uint8_t *exif, size_t exif_size, uint8_t **out, size_t *out_size) {
    WebPConfig config;
    WebPPicture pic;
    if (!WebPConfigPreset(&config, WEBP_PRESET_PHOTO, quality) || !WebPPictureInit(&pic)) return 0;
    config.thread_level = 1;
    pic.use_argb = 0;
    pic.width = width;
    pic.height = height;
    WebPMemoryWriter writer;
    WebPMemoryWriterInit(&writer);
    pic.writer = WebPMemoryWrite;
    pic.custom_ptr = &writer;
    int ok = WebPValidateConfig(&config) && WebPPictureImportRGBA(&pic, rgba, stride) && WebPEncode(&config, &pic);
    WebPPictureFree(&pic);
    if (ok) {
        WebPData data = { writer.mem, writer.size }, result = { NULL, 0 };
        WebPMux *mux = exif_size > 0 ? WebPMuxCreate(&data, 1) : NULL;
        if (mux) {
            WebPData facts = { exif, exif_size };
            if (WebPMuxSetChunk(mux, "EXIF", &facts, 1) == WEBP_MUX_OK && WebPMuxAssemble(mux, &result) == WEBP_MUX_OK) data = result;
        }
        *out = malloc(data.size);
        ok = *out != NULL;
        if (ok) { memcpy(*out, data.bytes, data.size); *out_size = data.size; }
        if (mux) WebPMuxDelete(mux);
        WebPDataClear(&result);
    }
    WebPMemoryWriterClear(&writer);
    return ok;
}

void rewarp_webp_free(uint8_t *p) { free(p); }
