#ifndef PJ_BRIDGE_H
#define PJ_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct PjBridgeAccountConfig {
    const char *account_name;
    const char *sip_server;
    const char *outbound_proxy;
    const char *domain;
    const char *username;
    const char *auth_login;
    const char *password;
    const char *display_name;
    const char *stun_server;
    const char *client_cert_path;
    int32_t transport;          /* 0 = UDP, 1 = TCP, 2 = TLS */
    int32_t srtp_mode;          /* 0 = disabled, 1 = optional, 2 = mandatory */
    int32_t keep_alive_sec;
    int32_t reg_timeout_sec;
    bool ice_enabled;
    bool allow_ip_rewrite;
    bool use_rport;
    bool allow_self_signed_tls;
} PjBridgeAccountConfig;

typedef struct PjBridgeCallbacks {
    void *context;
    void (*on_reg_state)(
        void *context,
        int32_t acc_id,
        bool is_registered,
        int32_t status_code,
        const char *reason
    );
    void (*on_incoming_call)(
        void *context,
        int32_t acc_id,
        int32_t call_id,
        const char *remote_uri,
        const char *remote_name,
        const char *call_info_header,
        const char *alert_info_header
    );
    void (*on_call_state)(
        void *context,
        int32_t call_id,
        int32_t state_code,
        int32_t last_status_code,
        const char *state_text
    );
    void (*on_call_media_state)(
        void *context,
        int32_t call_id,
        int32_t media_status,
        int32_t conf_slot
    );
    void (*on_dtmf_digit)(
        void *context,
        int32_t call_id,
        char digit
    );
    void (*on_transfer_status)(
        void *context,
        int32_t call_id,
        int32_t status_code,
        const char *status_text,
        bool is_final
    );
} PjBridgeCallbacks;

int32_t pj_bridge_init(const PjBridgeCallbacks *callbacks, const char *stun_server, bool aec_enabled);
void pj_bridge_destroy(void);

int32_t pj_bridge_add_account(const PjBridgeAccountConfig *config);
int32_t pj_bridge_remove_account(int32_t acc_id);
int32_t pj_bridge_reregister_account(int32_t acc_id);

int32_t pj_bridge_make_call(int32_t acc_id, const char *target_uri);
int32_t pj_bridge_answer_call(int32_t call_id, int32_t status_code);
int32_t pj_bridge_hangup_call(int32_t call_id, int32_t status_code);
int32_t pj_bridge_set_hold(int32_t call_id, bool on_hold);
int32_t pj_bridge_set_mute(int32_t call_id, bool muted);
int32_t pj_bridge_set_global_mute(bool muted);
int32_t pj_bridge_send_dtmf(int32_t call_id, const char *digits, int32_t mode);

int32_t pj_bridge_transfer_call(int32_t call_id, const char *target_uri);
int32_t pj_bridge_transfer_replaces(int32_t call_id, int32_t dest_call_id);

int32_t pj_bridge_conf_connect(int32_t source_port, int32_t sink_port);
int32_t pj_bridge_conf_disconnect(int32_t source_port, int32_t sink_port);

int32_t pj_bridge_start_recording(int32_t call_id, const char *file_path);
int32_t pj_bridge_stop_recording(int32_t recorder_id, int32_t call_id);

int32_t pj_bridge_set_sound_devices(int32_t capture_dev, int32_t playback_dev);
int32_t pj_bridge_set_sound_devices_by_name(const char *capture_name, const char *playback_name);
int32_t pj_bridge_set_mic_gain(float level);
int32_t pj_bridge_set_speaker_gain(float level);
int32_t pj_bridge_set_aec_enabled(bool enabled);

int32_t pj_bridge_set_codec_priorities(const char **codec_prefixes, const uint8_t *priorities, int32_t count);
int32_t pj_bridge_handle_ip_change(void);

#ifdef __cplusplus
}
#endif

#endif /* PJ_BRIDGE_H */
