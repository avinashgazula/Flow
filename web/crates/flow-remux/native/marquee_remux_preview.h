#ifndef MARQUEE_REMUX_PREVIEW_H
#define MARQUEE_REMUX_PREVIEW_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    const uint8_t *data;
    size_t len;
} MarqueeRemuxPreview;

typedef enum {
    MarqueeRemuxSuccess = 0,
    MarqueeRemuxInvalidArgument = 1,
    MarqueeRemuxInvalidHeader = 2,
    MarqueeRemuxUnsupportedVideo = 3,
    MarqueeRemuxNeedsMoreData = 4
} MarqueeRemuxStatus;

// Pass a complete file or a prefix starting at byte zero, plus the full file size.
// Output is video-only fMP4. A prefix may produce less than ten seconds.
// Pass writable output without a live preview. Free a successful result with the function below.
int32_t marquee_remux_preview(const uint8_t *input, size_t len, uint64_t source_len,
                             MarqueeRemuxPreview *output);

// Releases the result and clears both fields. An already cleared result can be passed again.
void marquee_remux_preview_free(MarqueeRemuxPreview *preview);

#endif
