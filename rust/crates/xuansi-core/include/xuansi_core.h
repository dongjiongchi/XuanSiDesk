#ifndef XUANSI_CORE_H
#define XUANSI_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct XuanSiEngineHandle XuanSiEngineHandle;
typedef struct XuanSiSessionHandle XuanSiSessionHandle;

typedef void (*XuanSiVideoFrameCallback)(
    void *user_data,
    uint8_t codec,
    bool is_keyframe,
    uint64_t timestamp_us,
    const uint8_t *data,
    size_t len
);

typedef void (*XuanSiControlJsonCallback)(void *user_data, const char *json_utf8);
typedef void (*XuanSiStateCallback)(void *user_data, const char *state_utf8);

uint32_t xuansi_core_abi_version(void);
XuanSiEngineHandle *xuansi_engine_new(void);
void xuansi_engine_free(XuanSiEngineHandle *handle);
char *xuansi_engine_device_id(const XuanSiEngineHandle *handle);
char *xuansi_parse_target_json(const char *raw_input);
char *xuansi_resolve_virtual_display_json(const char *profile_json);
void xuansi_string_free(char *ptr);

XuanSiSessionHandle *xuansi_host_listen_direct(
    const char *bind_addr,
    void *user_data,
    XuanSiVideoFrameCallback on_video,
    XuanSiControlJsonCallback on_control,
    XuanSiStateCallback on_state
);

XuanSiSessionHandle *xuansi_controller_connect_direct(
    const char *peer_addr,
    void *user_data,
    XuanSiVideoFrameCallback on_video,
    XuanSiControlJsonCallback on_control,
    XuanSiStateCallback on_state
);

bool xuansi_session_send_video_frame(
    const XuanSiSessionHandle *session,
    uint8_t codec,
    bool is_keyframe,
    uint64_t timestamp_us,
    const uint8_t *data,
    size_t len,
    bool enable_fec
);

bool xuansi_session_send_control_json(
    const XuanSiSessionHandle *session,
    const char *json_utf8
);

void xuansi_session_close(XuanSiSessionHandle *session);

#ifdef __cplusplus
}
#endif

#endif // XUANSI_CORE_H
