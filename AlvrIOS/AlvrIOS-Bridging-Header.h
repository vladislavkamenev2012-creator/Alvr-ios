
#ifndef AlvrIOS_Bridging_Header_h
#define AlvrIOS_Bridging_Header_h

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

typedef bool (*AlvrOnFrameCallback)(
    void *ctx,
    const uint8_t *data,
    size_t len,
    uint64_t pts_ns
);

typedef struct {
    void *ctx;
    AlvrOnFrameCallback on_frame;
} AlvrCallbacks;

typedef struct {
    int32_t kind;
    int32_t codec;
} AlvrEvent;

int32_t alvr_ios_start(const char *host_ip, bool use_usb_tunnel, AlvrCallbacks callbacks);
void alvr_ios_send_head_pose(
    float qx,
    float qy,
    float qz,
    float qw,
    float px,
    float py,
    float pz,
    const float *left_hand_positions,
    const float *right_hand_positions,
    uint64_t timestamp_ns
);
void alvr_ios_send_view_params(float ipd_m);
void alvr_ios_stop(void);
bool alvr_ios_poll_event(AlvrEvent *event);
size_t alvr_ios_copy_status(char *buffer, size_t capacity);
size_t alvr_ios_copy_decoder_config(uint8_t *buffer, size_t capacity);
const char *alvr_ios_version_string(void);

#endif
