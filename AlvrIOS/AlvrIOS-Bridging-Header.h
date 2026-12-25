
#ifndef AlvrIOS_Bridging_Header_h
#define AlvrIOS_Bridging_Header_h

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

typedef void (*AlvrOnFrameCallback)(
    void *ctx,
    const uint8_t *data,
    size_t len,
    uint64_t pts_ms,
    bool is_idr
);

typedef struct {
    void *ctx;
    AlvrOnFrameCallback on_frame;
} AlvrCallbacks;

int32_t alvr_ios_start(
    const char *host_ip,
    uint16_t control_port,
    const char *codec_hint,
    AlvrCallbacks callbacks
);
void alvr_ios_send_head_pose(float qx, float qy, float qz, float qw, uint64_t timestamp_ns);
void alvr_ios_stop(void);
const char *alvr_ios_version_string(void);

#endif
