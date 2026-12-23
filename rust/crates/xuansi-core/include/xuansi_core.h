#ifndef XUANSI_CORE_H
#define XUANSI_CORE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct XuanSiEngineHandle XuanSiEngineHandle;

/// Returns the C-ABI version of xuansi-core.
uint32_t xuansi_core_abi_version(void);

/// Creates a new XuanSiEngine instance with an Ed25519/X25519 device identity.
XuanSiEngineHandle *xuansi_engine_new(void);

/// Frees a XuanSiEngine instance.
void xuansi_engine_free(XuanSiEngineHandle *handle);

/// Returns a newly allocated UTF-8 string containing the 9-digit Device ID.
/// Caller must free the string using `xuansi_string_free`.
char *xuansi_engine_device_id(const XuanSiEngineHandle *handle);

/// Parses a user connection string (9-digit ID, IPv4/IPv6, or hostname) into JSON.
/// Caller must free the string using `xuansi_string_free`.
char *xuansi_parse_target_json(const char *raw_input);

/// Resolves the optimal virtual display specification (up to 4K@144Hz) from a controller
/// DisplayCapabilityProfile JSON string.
/// Caller must free the string using `xuansi_string_free`.
char *xuansi_resolve_virtual_display_json(const char *profile_json);

/// Frees any UTF-8 string allocated by xuansi-core.
void xuansi_string_free(char *ptr);

#ifdef __cplusplus
}
#endif

#endif // XUANSI_CORE_H
