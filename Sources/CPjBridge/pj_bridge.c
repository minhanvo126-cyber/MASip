#include "pj_bridge.h"

#include <ctype.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#ifdef MASIP_REAL_PJSIP

#ifndef PJ_AUTOCONF
#define PJ_AUTOCONF 1
#endif
#include <pjsua-lib/pjsua.h>

#define MASIP_MAX_RECORDERS 32
#define MASIP_MAX_CALLS 32

typedef struct {
    bool active;
    pjsua_recorder_id rec_id;
    pjsua_conf_port_id rec_port;
    pjsua_call_id call_id;
} MasipRecorderSlot;

static PjBridgeCallbacks g_callbacks;
static bool g_pjsua_created = false;
static bool g_initialized = false;
static pjsua_transport_id g_udp_tp_id = PJSUA_INVALID_ID;
static pjsua_transport_id g_tcp_tp_id = PJSUA_INVALID_ID;
static pjsua_transport_id g_tls_tp_id = PJSUA_INVALID_ID;
static char g_stun_server_buf[256];
static float g_mic_gain = 1.0f;
static float g_speaker_gain = 1.0f;
static bool g_global_mic_muted = false;
static bool g_call_muted[MASIP_MAX_CALLS];
static MasipRecorderSlot g_recorders[MASIP_MAX_RECORDERS];

static float map_perceptual_gain(float ui_level) {
    if (ui_level <= 0.005f) {
        return 0.0f;
    }
    if (ui_level <= 1.0f) {
        float mapped = powf(ui_level, 2.5f);
        return (mapped < 0.012f) ? 0.012f : mapped;
    }
    if (ui_level > 2.0f) {
        ui_level = 2.0f;
    }
    return powf(ui_level, 2.0f);
}

static bool is_call_muted_locked(pjsua_call_id call_id) {
    return g_global_mic_muted || (call_id >= 0 && call_id < MASIP_MAX_CALLS && g_call_muted[call_id]);
}

static void apply_current_audio_gains(void) {
    if (!g_initialized) {
        return;
    }
    float eff_mic = g_global_mic_muted ? 0.0f : map_perceptual_gain(g_mic_gain);
    float eff_spk = map_perceptual_gain(g_speaker_gain);
    pjsua_conf_adjust_rx_level(0, eff_mic);
    pjsua_conf_adjust_tx_level(0, eff_spk);
}

static _Thread_local pj_thread_desc g_pj_thread_desc;

static void ensure_pj_thread(void) {
    if (!g_pjsua_created) {
        return;
    }
    if (!pj_thread_is_registered()) {
        pj_thread_t *thread = NULL;
        pj_bzero(g_pj_thread_desc, sizeof(g_pj_thread_desc));
        pj_thread_register("masip_bridge", g_pj_thread_desc, &thread);
    }
}

static void copy_pj_str(const pj_str_t *src, char *dst, size_t dst_size) {
    if (dst == NULL || dst_size == 0) {
        return;
    }
    dst[0] = '\0';
    if (src == NULL || src->ptr == NULL || src->slen <= 0) {
        return;
    }
    size_t len = (size_t)src->slen;
    if (len >= dst_size) {
        len = dst_size - 1;
    }
    memcpy(dst, src->ptr, len);
    dst[len] = '\0';
}

static const char *ci_strstr(const char *haystack, const char *needle) {
    if (haystack == NULL || needle == NULL) {
        return NULL;
    }
    if (needle[0] == '\0') {
        return haystack;
    }
    size_t needle_len = strlen(needle);
    for (const char *p = haystack; *p != '\0'; ++p) {
        if (strncasecmp(p, needle, needle_len) == 0) {
            return p;
        }
    }
    return NULL;
}

static void extract_uri_and_name(const char *raw, char *uri_out, size_t uri_size, char *name_out, size_t name_size) {
    uri_out[0] = '\0';
    name_out[0] = '\0';
    if (raw == NULL || raw[0] == '\0') {
        return;
    }

    const char *lt = strchr(raw, '<');
    const char *gt = (lt != NULL) ? strchr(lt + 1, '>') : NULL;
    if (lt != NULL && gt != NULL && gt > lt + 1) {
        size_t uri_len = (size_t)(gt - (lt + 1));
        if (uri_len >= uri_size) {
            uri_len = uri_size - 1;
        }
        memcpy(uri_out, lt + 1, uri_len);
        uri_out[uri_len] = '\0';

        const char *name_start = raw;
        const char *name_end = lt;
        while (name_start < name_end && isspace((unsigned char)*name_start)) {
            name_start++;
        }
        while (name_end > name_start && isspace((unsigned char)*(name_end - 1))) {
            name_end--;
        }
        if (name_end - name_start >= 2 && *name_start == '"' && *(name_end - 1) == '"') {
            name_start++;
            name_end--;
        }
        if (name_end > name_start) {
            size_t nlen = (size_t)(name_end - name_start);
            if (nlen >= name_size) {
                nlen = name_size - 1;
            }
            memcpy(name_out, name_start, nlen);
            name_out[nlen] = '\0';
        }
    } else {
        snprintf(uri_out, uri_size, "%s", raw);
    }
}

static bool has_sip_scheme(const char *s) {
    if (s == NULL) {
        return false;
    }
    return strncasecmp(s, "sip:", 4) == 0 || strncasecmp(s, "sips:", 5) == 0;
}

static void build_sip_uri(
    const char *user,
    const char *host,
    int32_t transport,
    bool is_proxy,
    char *out,
    size_t out_size
) {
    out[0] = '\0';
    if (host == NULL || host[0] == '\0') {
        return;
    }

    const char *tp_suffix = "";
    if (transport == 1 && ci_strstr(host, "transport=") == NULL) {
        tp_suffix = ";transport=tcp";
    } else if (transport == 2 && ci_strstr(host, "transport=") == NULL) {
        tp_suffix = ";transport=tls";
    }
    const char *lr_suffix = (is_proxy && ci_strstr(host, ";lr") == NULL) ? ";lr" : "";

    if (has_sip_scheme(host)) {
        snprintf(out, out_size, "%s%s%s", host, lr_suffix, tp_suffix);
    } else if (user != NULL && user[0] != '\0') {
        snprintf(out, out_size, "sip:%s@%s%s%s", user, host, lr_suffix, tp_suffix);
    } else {
        snprintf(out, out_size, "sip:%s%s%s", host, lr_suffix, tp_suffix);
    }
}

static void on_reg_state2_cb(pjsua_acc_id acc_id, pjsua_reg_info *info) {
    if (g_callbacks.on_reg_state == NULL || info == NULL || info->cbparam == NULL) {
        return;
    }
    char reason[256];
    copy_pj_str(&info->cbparam->reason, reason, sizeof(reason));
    int32_t status_code = (int32_t)info->cbparam->code;
    bool is_registered = (info->cbparam->status == PJ_SUCCESS) &&
                         (status_code >= 200 && status_code < 300) &&
                         (info->cbparam->expiration > 0);
    g_callbacks.on_reg_state(
        g_callbacks.context,
        (int32_t)acc_id,
        is_registered,
        status_code,
        reason
    );
}

static void on_incoming_call_cb(pjsua_acc_id acc_id, pjsua_call_id call_id, pjsip_rx_data *rdata) {
    if (call_id >= 0 && call_id < MASIP_MAX_CALLS) {
        g_call_muted[call_id] = g_global_mic_muted;
    }
    if (g_callbacks.on_incoming_call == NULL) {
        return;
    }

    char raw_from[512] = {0};
    char remote_uri[512] = {0};
    char remote_name[256] = {0};
    char call_info[256] = {0};
    char alert_info[256] = {0};

    if (rdata != NULL && rdata->msg_info.from != NULL && rdata->msg_info.from->uri != NULL) {
        int printed = pjsip_uri_print(
            PJSIP_URI_IN_FROMTO_HDR,
            rdata->msg_info.from->uri,
            raw_from,
            (pj_size_t)(sizeof(raw_from) - 1)
        );
        if (printed > 0 && printed < (int)sizeof(raw_from)) {
            raw_from[printed] = '\0';
        }
        extract_uri_and_name(raw_from, remote_uri, sizeof(remote_uri), remote_name, sizeof(remote_name));
    }

    if (rdata != NULL && rdata->msg_info.msg != NULL) {
        const pj_str_t h_call_info = pj_str("Call-Info");
        pjsip_generic_string_hdr *ci_hdr =
            (pjsip_generic_string_hdr *)pjsip_msg_find_hdr_by_name(rdata->msg_info.msg, &h_call_info, NULL);
        if (ci_hdr != NULL) {
            copy_pj_str(&ci_hdr->hvalue, call_info, sizeof(call_info));
        }

        const pj_str_t h_alert_info = pj_str("Alert-Info");
        pjsip_generic_string_hdr *ai_hdr =
            (pjsip_generic_string_hdr *)pjsip_msg_find_hdr_by_name(rdata->msg_info.msg, &h_alert_info, NULL);
        if (ai_hdr != NULL) {
            copy_pj_str(&ai_hdr->hvalue, alert_info, sizeof(alert_info));
        }
    }

    g_callbacks.on_incoming_call(
        g_callbacks.context,
        (int32_t)acc_id,
        (int32_t)call_id,
        remote_uri,
        remote_name[0] != '\0' ? remote_name : NULL,
        call_info[0] != '\0' ? call_info : NULL,
        alert_info[0] != '\0' ? alert_info : NULL
    );
}

static void on_call_state_cb(pjsua_call_id call_id, pjsip_event *e) {
    PJ_UNUSED_ARG(e);
    pjsua_call_info ci;
    if (pjsua_call_get_info(call_id, &ci) != PJ_SUCCESS) {
        return;
    }

    if (ci.state == PJSIP_INV_STATE_DISCONNECTED && call_id >= 0 && call_id < MASIP_MAX_CALLS) {
        g_call_muted[call_id] = false;
    }

    if (g_callbacks.on_call_state == NULL) {
        return;
    }

    int32_t state_code = 0;
    switch (ci.state) {
        case PJSIP_INV_STATE_NULL:
            state_code = 0;
            break;
        case PJSIP_INV_STATE_CALLING:
            state_code = 1;
            break;
        case PJSIP_INV_STATE_INCOMING:
            state_code = 2;
            break;
        case PJSIP_INV_STATE_EARLY:
            state_code = 3;
            break;
        case PJSIP_INV_STATE_CONNECTING:
            state_code = 4;
            break;
        case PJSIP_INV_STATE_CONFIRMED:
            state_code = 5;
            break;
        case PJSIP_INV_STATE_DISCONNECTED:
            state_code = 6;
            break;
        default:
            state_code = 0;
            break;
    }

    char state_text[128];
    copy_pj_str(&ci.state_text, state_text, sizeof(state_text));

    g_callbacks.on_call_state(
        g_callbacks.context,
        (int32_t)call_id,
        state_code,
        (int32_t)ci.last_status,
        state_text
    );
}

static void on_call_media_state_cb(pjsua_call_id call_id) {
    pjsua_call_info ci;
    if (pjsua_call_get_info(call_id, &ci) != PJ_SUCCESS) {
        return;
    }

    int32_t media_status = 0;
    switch (ci.media_status) {
        case PJSUA_CALL_MEDIA_NONE:
            media_status = 0;
            break;
        case PJSUA_CALL_MEDIA_ACTIVE:
            media_status = 1;
            apply_current_audio_gains();
            if (ci.conf_slot != PJSUA_INVALID_ID) {
                pjsua_conf_connect(ci.conf_slot, 0);
                if (!is_call_muted_locked(call_id)) {
                    pjsua_conf_connect(0, ci.conf_slot);
                } else {
                    pjsua_conf_disconnect(0, ci.conf_slot);
                }
            }
            break;
        case PJSUA_CALL_MEDIA_LOCAL_HOLD:
            media_status = 2;
            break;
        case PJSUA_CALL_MEDIA_REMOTE_HOLD:
            media_status = 3;
            break;
        case PJSUA_CALL_MEDIA_ERROR:
            media_status = 4;
            break;
        default:
            media_status = 0;
            break;
    }

    if (g_callbacks.on_call_media_state != NULL) {
        g_callbacks.on_call_media_state(
            g_callbacks.context,
            (int32_t)call_id,
            media_status,
            (int32_t)ci.conf_slot
        );
    }
}

static void on_dtmf_digit2_cb(pjsua_call_id call_id, const pjsua_dtmf_info *info) {
    if (g_callbacks.on_dtmf_digit == NULL || info == NULL) {
        return;
    }
    g_callbacks.on_dtmf_digit(g_callbacks.context, (int32_t)call_id, (char)info->digit);
}

static void on_call_transfer_status_cb(
    pjsua_call_id call_id,
    int st_code,
    const pj_str_t *st_text,
    pj_bool_t is_final,
    pj_bool_t *p_cont
) {
    if (p_cont != NULL) {
        *p_cont = PJ_TRUE;
    }
    if (g_callbacks.on_transfer_status == NULL) {
        return;
    }
    char status_text[256];
    copy_pj_str(st_text, status_text, sizeof(status_text));
    g_callbacks.on_transfer_status(
        g_callbacks.context,
        (int32_t)call_id,
        (int32_t)st_code,
        status_text,
        is_final != PJ_FALSE
    );
}

int32_t pj_bridge_init(const PjBridgeCallbacks *callbacks, const char *stun_server, bool aec_enabled) {
    ensure_pj_thread();

    if (g_initialized) {
        if (callbacks != NULL) {
            g_callbacks = *callbacks;
        }
        return 0;
    }

    memset(&g_callbacks, 0, sizeof(g_callbacks));
    if (callbacks != NULL) {
        g_callbacks = *callbacks;
    }
    memset(g_call_muted, 0, sizeof(g_call_muted));
    memset(g_recorders, 0, sizeof(g_recorders));
    g_global_mic_muted = false;
    g_mic_gain = 1.0f;
    g_speaker_gain = 1.0f;

    pj_status_t status = pjsua_create();
    if (status != PJ_SUCCESS) {
        return -(int32_t)status;
    }
    g_pjsua_created = true;
    ensure_pj_thread();

    pjsua_config cfg;
    pjsua_config_default(&cfg);
    cfg.max_calls = 16;
    cfg.cb.on_reg_state2 = &on_reg_state2_cb;
    cfg.cb.on_incoming_call = &on_incoming_call_cb;
    cfg.cb.on_call_state = &on_call_state_cb;
    cfg.cb.on_call_media_state = &on_call_media_state_cb;
    cfg.cb.on_dtmf_digit2 = &on_dtmf_digit2_cb;
    cfg.cb.on_call_transfer_status = &on_call_transfer_status_cb;

    if (stun_server != NULL && stun_server[0] != '\0') {
        snprintf(g_stun_server_buf, sizeof(g_stun_server_buf), "%s", stun_server);
        cfg.stun_srv_cnt = 1;
        cfg.stun_srv[0] = pj_str(g_stun_server_buf);
    }

    pjsua_logging_config log_cfg;
    pjsua_logging_config_default(&log_cfg);
    log_cfg.console_level = 3;
    log_cfg.level = 3;

    pjsua_media_config media_cfg;
    pjsua_media_config_default(&media_cfg);
    /* Dùng software AEC (Speex) để tránh Apple VoiceProcessingIO tự động làm nhỏ âm lượng toàn máy Mac */
    media_cfg.ec_tail_len = aec_enabled ? 200 : 0;
    media_cfg.ec_options = PJMEDIA_ECHO_SPEEX;
    media_cfg.snd_auto_close_time = 1;
    media_cfg.no_vad = PJ_FALSE;

    status = pjsua_init(&cfg, &log_cfg, &media_cfg);
    if (status != PJ_SUCCESS) {
        pjsua_destroy();
        g_pjsua_created = false;
        return -(int32_t)status;
    }

    pjsua_transport_config udp_cfg;
    pjsua_transport_config_default(&udp_cfg);
    status = pjsua_transport_create(PJSIP_TRANSPORT_UDP, &udp_cfg, &g_udp_tp_id);
    if (status != PJ_SUCCESS) {
        g_udp_tp_id = PJSUA_INVALID_ID;
    }

    pjsua_transport_config tcp_cfg;
    pjsua_transport_config_default(&tcp_cfg);
    status = pjsua_transport_create(PJSIP_TRANSPORT_TCP, &tcp_cfg, &g_tcp_tp_id);
    if (status != PJ_SUCCESS) {
        g_tcp_tp_id = PJSUA_INVALID_ID;
    }

    pjsua_transport_config tls_cfg;
    pjsua_transport_config_default(&tls_cfg);
    status = pjsua_transport_create(PJSIP_TRANSPORT_TLS, &tls_cfg, &g_tls_tp_id);
    if (status != PJ_SUCCESS) {
        g_tls_tp_id = PJSUA_INVALID_ID;
    }

    status = pjsua_start();
    if (status != PJ_SUCCESS) {
        pjsua_destroy();
        g_pjsua_created = false;
        return -(int32_t)status;
    }

    g_initialized = true;
    return 0;
}

void pj_bridge_destroy(void) {
    ensure_pj_thread();

    if (!g_pjsua_created) {
        g_initialized = false;
        memset(&g_callbacks, 0, sizeof(g_callbacks));
        return;
    }

    for (int i = 0; i < MASIP_MAX_RECORDERS; ++i) {
        if (g_recorders[i].active) {
            pjsua_recorder_destroy(g_recorders[i].rec_id);
            g_recorders[i].active = false;
        }
    }

    pjsua_destroy();
    g_pjsua_created = false;
    g_initialized = false;
    g_udp_tp_id = PJSUA_INVALID_ID;
    g_tcp_tp_id = PJSUA_INVALID_ID;
    g_tls_tp_id = PJSUA_INVALID_ID;
    memset(&g_callbacks, 0, sizeof(g_callbacks));
}

int32_t pj_bridge_add_account(const PjBridgeAccountConfig *config) {
    ensure_pj_thread();

    if (!g_initialized || config == NULL || config->sip_server == NULL || config->username == NULL) {
        return -1;
    }
    if (config->sip_server[0] == '\0' || config->username[0] == '\0') {
        return -1;
    }

    const char *domain = (config->domain != NULL && config->domain[0] != '\0')
                             ? config->domain
                             : config->sip_server;
    const char *auth_user = (config->auth_login != NULL && config->auth_login[0] != '\0')
                                ? config->auth_login
                                : config->username;
    const char *password = (config->password != NULL) ? config->password : "";

    char uri_buf[512];
    char id_buf[768];
    char reg_buf[512];
    char proxy_buf[512];

    build_sip_uri(config->username, domain, config->transport, false, uri_buf, sizeof(uri_buf));
    if (config->display_name != NULL && config->display_name[0] != '\0') {
        snprintf(id_buf, sizeof(id_buf), "\"%s\" <%s>", config->display_name, uri_buf);
    } else {
        snprintf(id_buf, sizeof(id_buf), "%s", uri_buf);
    }
    build_sip_uri(NULL, config->sip_server, config->transport, false, reg_buf, sizeof(reg_buf));

    pjsua_acc_config acc_cfg;
    pjsua_acc_config_default(&acc_cfg);
    acc_cfg.id = pj_str(id_buf);
    acc_cfg.reg_uri = pj_str(reg_buf);

    if (config->outbound_proxy != NULL && config->outbound_proxy[0] != '\0') {
        build_sip_uri(NULL, config->outbound_proxy, config->transport, true, proxy_buf, sizeof(proxy_buf));
        acc_cfg.proxy_cnt = 1;
        acc_cfg.proxy[0] = pj_str(proxy_buf);
    }

    acc_cfg.cred_count = 1;
    acc_cfg.cred_info[0].realm = pj_str("*");
    acc_cfg.cred_info[0].scheme = pj_str("digest");
    acc_cfg.cred_info[0].username = pj_str((char *)auth_user);
    acc_cfg.cred_info[0].data_type = PJSIP_CRED_DATA_PLAIN_PASSWD;
    acc_cfg.cred_info[0].data = pj_str((char *)password);

    acc_cfg.ka_interval = (config->keep_alive_sec > 0) ? (unsigned)config->keep_alive_sec : 20;
    acc_cfg.reg_timeout = (config->reg_timeout_sec > 0) ? (unsigned)config->reg_timeout_sec : 180;
    acc_cfg.allow_contact_rewrite = config->allow_ip_rewrite ? PJ_TRUE : PJ_FALSE;
    acc_cfg.allow_via_rewrite = config->allow_ip_rewrite ? PJ_TRUE : PJ_FALSE;

    pjsip_cfg()->endpt.disable_rport = config->use_rport ? PJ_FALSE : PJ_TRUE;

    switch (config->srtp_mode) {
        case 1:
            acc_cfg.use_srtp = PJMEDIA_SRTP_OPTIONAL;
            acc_cfg.srtp_secure_signaling = 0;
            break;
        case 2:
            acc_cfg.use_srtp = PJMEDIA_SRTP_MANDATORY;
            acc_cfg.srtp_secure_signaling = (config->transport == 2) ? 1 : 0;
            break;
        default:
            acc_cfg.use_srtp = PJMEDIA_SRTP_DISABLED;
            acc_cfg.srtp_secure_signaling = 0;
            break;
    }

    acc_cfg.ice_cfg_use = PJSUA_ICE_CONFIG_USE_CUSTOM;
    acc_cfg.ice_cfg.enable_ice = config->ice_enabled ? PJ_TRUE : PJ_FALSE;

    if (config->transport == 2) {
        bool has_client_cert = (config->client_cert_path != NULL && config->client_cert_path[0] != '\0');
        if (config->allow_self_signed_tls || has_client_cert) {
            pjsua_transport_config tls_cfg;
            pjsua_transport_config_default(&tls_cfg);
            tls_cfg.tls_setting.verify_server = config->allow_self_signed_tls ? PJ_FALSE : PJ_TRUE;
            if (has_client_cert) {
                tls_cfg.tls_setting.cert_file = pj_str((char *)config->client_cert_path);
                tls_cfg.tls_setting.privkey_file = pj_str((char *)config->client_cert_path);
            }
            pjsua_transport_id custom_tls_id = PJSUA_INVALID_ID;
            if (pjsua_transport_create(PJSIP_TRANSPORT_TLS, &tls_cfg, &custom_tls_id) == PJ_SUCCESS) {
                acc_cfg.transport_id = custom_tls_id;
            } else if (g_tls_tp_id != PJSUA_INVALID_ID) {
                acc_cfg.transport_id = g_tls_tp_id;
            }
        } else if (g_tls_tp_id != PJSUA_INVALID_ID) {
            acc_cfg.transport_id = g_tls_tp_id;
        }
    }

    pjsua_acc_id acc_id = PJSUA_INVALID_ID;
    pj_status_t status = pjsua_acc_add(&acc_cfg, PJ_TRUE, &acc_id);
    if (status != PJ_SUCCESS) {
        return -(int32_t)status;
    }

    return (int32_t)acc_id;
}

int32_t pj_bridge_remove_account(int32_t acc_id) {
    ensure_pj_thread();

    if (!g_initialized || acc_id < 0) {
        return -1;
    }
    pj_status_t status = pjsua_acc_del((pjsua_acc_id)acc_id);
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_reregister_account(int32_t acc_id) {
    ensure_pj_thread();

    if (!g_initialized || acc_id < 0) {
        return -1;
    }
    pj_status_t status = pjsua_acc_set_registration((pjsua_acc_id)acc_id, PJ_TRUE);
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_make_call(int32_t acc_id, const char *target_uri) {
    ensure_pj_thread();

    if (!g_initialized || acc_id < 0 || target_uri == NULL || target_uri[0] == '\0') {
        return -1;
    }
    pj_str_t uri = pj_str((char *)target_uri);
    pjsua_call_id call_id = PJSUA_INVALID_ID;
    pj_status_t status = pjsua_call_make_call((pjsua_acc_id)acc_id, &uri, NULL, NULL, NULL, &call_id);
    if (status != PJ_SUCCESS) {
        return -(int32_t)status;
    }
    if (call_id >= 0 && call_id < MASIP_MAX_CALLS) {
        g_call_muted[call_id] = g_global_mic_muted;
    }
    return (int32_t)call_id;
}

int32_t pj_bridge_answer_call(int32_t call_id, int32_t status_code) {
    ensure_pj_thread();

    if (!g_initialized || call_id < 0) {
        return -1;
    }
    unsigned code = (status_code >= 100 && status_code <= 699) ? (unsigned)status_code : 200;
    pj_status_t status = pjsua_call_answer((pjsua_call_id)call_id, code, NULL, NULL);
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_hangup_call(int32_t call_id, int32_t status_code) {
    ensure_pj_thread();

    if (!g_initialized || call_id < 0) {
        return -1;
    }
    unsigned code = (status_code >= 400 && status_code <= 699) ? (unsigned)status_code : 0;
    pj_status_t status = pjsua_call_hangup((pjsua_call_id)call_id, code, NULL, NULL);
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_set_hold(int32_t call_id, bool on_hold) {
    ensure_pj_thread();

    if (!g_initialized || call_id < 0) {
        return -1;
    }

    pjsua_call_id cid = (pjsua_call_id)call_id;
    if (!pjsua_call_is_active(cid)) {
        return -1;
    }

    pjsua_call_info ci;
    pj_status_t info_status = pjsua_call_get_info(cid, &ci);
    if (info_status == PJ_SUCCESS) {
        if (on_hold && ci.media_status == PJSUA_CALL_MEDIA_LOCAL_HOLD) {
            if (ci.conf_slot != PJSUA_INVALID_ID) {
                pjsua_conf_disconnect(0, ci.conf_slot);
                pjsua_conf_disconnect(ci.conf_slot, 0);
            }
            return 0;
        }
        if (!on_hold && ci.media_status == PJSUA_CALL_MEDIA_ACTIVE) {
            apply_current_audio_gains();
            if (ci.conf_slot != PJSUA_INVALID_ID) {
                pjsua_conf_connect(ci.conf_slot, 0);
                if (!is_call_muted_locked(cid)) {
                    pjsua_conf_connect(0, ci.conf_slot);
                }
            }
            return 0;
        }
    }

    pj_status_t status = PJ_SUCCESS;
    for (int attempt = 0; attempt < 4; ++attempt) {
        if (on_hold) {
            status = pjsua_call_set_hold(cid, NULL);
        } else {
            pjsua_call_setting opt;
            pjsua_call_setting_default(&opt);
            opt.aud_cnt = 1;
            opt.vid_cnt = 0;
            opt.flag = PJSUA_CALL_UNHOLD;
            status = pjsua_call_reinvite2(cid, &opt, NULL);
        }

        if (status == PJ_SUCCESS) {
            if (!on_hold) {
                apply_current_audio_gains();
            }
            return 0;
        }
        if (status != PJ_EBUSY) {
            break;
        }
        pj_thread_sleep(250);
    }

    /* Fallback Local Soft-Hold trên conference bridge nếu tổng đài Cloud VN từ chối hoặc bận giao dịch (PJ_EBUSY -70013) */
    if (status == PJ_EBUSY && pjsua_call_get_info(cid, &ci) == PJ_SUCCESS && ci.conf_slot != PJSUA_INVALID_ID) {
        if (on_hold) {
            pjsua_conf_disconnect(0, ci.conf_slot);
            pjsua_conf_disconnect(ci.conf_slot, 0);
        } else {
            apply_current_audio_gains();
            pjsua_conf_connect(ci.conf_slot, 0);
            if (!is_call_muted_locked(cid)) {
                pjsua_conf_connect(0, ci.conf_slot);
            }
        }
        return 0;
    }

    return -(int32_t)status;
}

int32_t pj_bridge_set_mute(int32_t call_id, bool muted) {
    ensure_pj_thread();

    if (!g_initialized || call_id < 0) {
        return -1;
    }
    if (call_id < MASIP_MAX_CALLS) {
        g_call_muted[call_id] = muted;
    }
    if (!muted && g_global_mic_muted) {
        g_global_mic_muted = false;
        apply_current_audio_gains();
    }

    pjsua_call_info ci;
    pj_status_t status = pjsua_call_get_info((pjsua_call_id)call_id, &ci);
    if (status != PJ_SUCCESS) {
        return -(int32_t)status;
    }

    if (ci.conf_slot != PJSUA_INVALID_ID) {
        if (muted) {
            pjsua_conf_disconnect(0, ci.conf_slot);
        } else {
            pjsua_conf_connect(0, ci.conf_slot);
        }
    }

    for (int i = 0; i < MASIP_MAX_RECORDERS; ++i) {
        if (g_recorders[i].active && g_recorders[i].call_id == (pjsua_call_id)call_id) {
            if (muted) {
                pjsua_conf_disconnect(0, g_recorders[i].rec_port);
            } else {
                pjsua_conf_connect(0, g_recorders[i].rec_port);
            }
        }
    }

    return 0;
}

int32_t pj_bridge_set_global_mute(bool muted) {
    ensure_pj_thread();

    if (!g_initialized) {
        return -1;
    }

    g_global_mic_muted = muted;
    apply_current_audio_gains();

    pjsua_call_id call_ids[MASIP_MAX_CALLS];
    unsigned count = MASIP_MAX_CALLS;
    if (pjsua_enum_calls(call_ids, &count) == PJ_SUCCESS) {
        for (unsigned i = 0; i < count; ++i) {
            pjsua_call_id cid = call_ids[i];
            if (cid >= 0 && cid < MASIP_MAX_CALLS) {
                g_call_muted[cid] = muted;
            }
            pjsua_call_info ci;
            if (pjsua_call_get_info(cid, &ci) == PJ_SUCCESS && ci.conf_slot != PJSUA_INVALID_ID) {
                if (muted) {
                    pjsua_conf_disconnect(0, ci.conf_slot);
                } else if (ci.media_status == PJSUA_CALL_MEDIA_ACTIVE) {
                    pjsua_conf_connect(0, ci.conf_slot);
                }
            }
            for (int r = 0; r < MASIP_MAX_RECORDERS; ++r) {
                if (g_recorders[r].active && g_recorders[r].call_id == cid) {
                    if (muted) {
                        pjsua_conf_disconnect(0, g_recorders[r].rec_port);
                    } else {
                        pjsua_conf_connect(0, g_recorders[r].rec_port);
                    }
                }
            }
        }
    }

    return 0;
}

int32_t pj_bridge_send_dtmf(int32_t call_id, const char *digits, int32_t mode) {
    ensure_pj_thread();

    if (!g_initialized || call_id < 0 || digits == NULL || digits[0] == '\0') {
        return -1;
    }

    pjsua_call_send_dtmf_param param;
    pjsua_call_send_dtmf_param_default(&param);
    param.digits = pj_str((char *)digits);
    if (mode == 1) {
        param.method = PJSUA_DTMF_METHOD_SIP_INFO;
    } else {
        /* Mode 0 (RFC 2833) and Mode 2 (InBand fallback via RFC 2833 when tonegen isn't attached) */
        param.method = PJSUA_DTMF_METHOD_RFC2833;
    }

    pj_status_t status = pjsua_call_send_dtmf((pjsua_call_id)call_id, &param);
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_transfer_call(int32_t call_id, const char *target_uri) {
    ensure_pj_thread();

    if (!g_initialized || call_id < 0 || target_uri == NULL || target_uri[0] == '\0') {
        return -1;
    }
    pj_str_t uri = pj_str((char *)target_uri);
    pj_status_t status = pjsua_call_xfer((pjsua_call_id)call_id, &uri, NULL);
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_transfer_replaces(int32_t call_id, int32_t dest_call_id) {
    ensure_pj_thread();

    if (!g_initialized || call_id < 0 || dest_call_id < 0) {
        return -1;
    }
    pj_status_t status = pjsua_call_xfer_replaces(
        (pjsua_call_id)call_id,
        (pjsua_call_id)dest_call_id,
        0,
        NULL
    );
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_conf_connect(int32_t source_port, int32_t sink_port) {
    ensure_pj_thread();

    if (!g_initialized || source_port < 0 || sink_port < 0) {
        return -1;
    }
    pj_status_t status = pjsua_conf_connect((pjsua_conf_port_id)source_port, (pjsua_conf_port_id)sink_port);
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_conf_disconnect(int32_t source_port, int32_t sink_port) {
    ensure_pj_thread();

    if (!g_initialized || source_port < 0 || sink_port < 0) {
        return -1;
    }
    pj_status_t status = pjsua_conf_disconnect((pjsua_conf_port_id)source_port, (pjsua_conf_port_id)sink_port);
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_start_recording(int32_t call_id, const char *file_path) {
    ensure_pj_thread();

    if (!g_initialized || call_id < 0 || file_path == NULL || file_path[0] == '\0') {
        return -1;
    }

    pjsua_call_info ci;
    pj_status_t status = pjsua_call_get_info((pjsua_call_id)call_id, &ci);
    if (status != PJ_SUCCESS) {
        return -(int32_t)status;
    }

    pj_str_t path_str = pj_str((char *)file_path);
    pjsua_recorder_id rec_id = PJSUA_INVALID_ID;
    status = pjsua_recorder_create(&path_str, 0, NULL, -1, 0, &rec_id);
    if (status != PJ_SUCCESS) {
        return -(int32_t)status;
    }

    pjsua_conf_port_id rec_port = pjsua_recorder_get_conf_port(rec_id);
    if (rec_port == PJSUA_INVALID_ID) {
        pjsua_recorder_destroy(rec_id);
        return -1;
    }

    if (!is_call_muted_locked((pjsua_call_id)call_id)) {
        pjsua_conf_connect(0, rec_port);
    }
    if (ci.conf_slot != PJSUA_INVALID_ID) {
        pjsua_conf_connect(ci.conf_slot, rec_port);
    }

    for (int i = 0; i < MASIP_MAX_RECORDERS; ++i) {
        if (!g_recorders[i].active) {
            g_recorders[i].active = true;
            g_recorders[i].rec_id = rec_id;
            g_recorders[i].rec_port = rec_port;
            g_recorders[i].call_id = (pjsua_call_id)call_id;
            break;
        }
    }

    return (int32_t)rec_id;
}

int32_t pj_bridge_stop_recording(int32_t recorder_id, int32_t call_id) {
    ensure_pj_thread();

    if (!g_initialized || recorder_id < 0) {
        return -1;
    }

    pjsua_conf_port_id rec_port = pjsua_recorder_get_conf_port((pjsua_recorder_id)recorder_id);
    for (int i = 0; i < MASIP_MAX_RECORDERS; ++i) {
        if (g_recorders[i].active && g_recorders[i].rec_id == (pjsua_recorder_id)recorder_id) {
            rec_port = g_recorders[i].rec_port;
            g_recorders[i].active = false;
            break;
        }
    }

    if (rec_port != PJSUA_INVALID_ID) {
        pjsua_conf_disconnect(0, rec_port);
        if (call_id >= 0) {
            pjsua_call_info ci;
            if (pjsua_call_get_info((pjsua_call_id)call_id, &ci) == PJ_SUCCESS &&
                ci.conf_slot != PJSUA_INVALID_ID) {
                pjsua_conf_disconnect(ci.conf_slot, rec_port);
            }
        }
    }

    pj_status_t status = pjsua_recorder_destroy((pjsua_recorder_id)recorder_id);
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_set_sound_devices(int32_t capture_dev, int32_t playback_dev) {
    ensure_pj_thread();

    if (!g_initialized) {
        return -1;
    }
    pjsua_snd_dev_param param;
    pjsua_snd_dev_param_default(&param);
    param.capture_dev = (int)capture_dev;
    param.playback_dev = (int)playback_dev;
    param.mode = (pjsua_call_get_count() == 0) ? PJSUA_SND_DEV_NO_IMMEDIATE_OPEN : 0;
    pj_status_t status = pjsua_set_snd_dev2(&param);
    if (status == PJ_SUCCESS) {
        apply_current_audio_gains();
    }
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_set_sound_devices_by_name(const char *capture_name, const char *playback_name) {
    ensure_pj_thread();

    if (!g_initialized) {
        return -1;
    }

    int cap_dev = PJMEDIA_AUD_DEFAULT_CAPTURE_DEV;
    int play_dev = PJMEDIA_AUD_DEFAULT_PLAYBACK_DEV;
    pjsua_get_snd_dev(&cap_dev, &play_dev);

    pjmedia_aud_dev_info devs[64];
    unsigned count = 64;
    pj_status_t status = pjsua_enum_aud_devs(devs, &count);
    if (status != PJ_SUCCESS) {
        return -(int32_t)status;
    }

    if (capture_name != NULL && capture_name[0] != '\0') {
        for (unsigned i = 0; i < count; ++i) {
            if (devs[i].input_count > 0 && ci_strstr(devs[i].name, capture_name) != NULL) {
                cap_dev = (int)i;
                break;
            }
        }
    }

    if (playback_name != NULL && playback_name[0] != '\0') {
        for (unsigned i = 0; i < count; ++i) {
            if (devs[i].output_count > 0 && ci_strstr(devs[i].name, playback_name) != NULL) {
                play_dev = (int)i;
                break;
            }
        }
    }

    pjsua_snd_dev_param param;
    pjsua_snd_dev_param_default(&param);
    param.capture_dev = cap_dev;
    param.playback_dev = play_dev;
    param.mode = (pjsua_call_get_count() == 0) ? PJSUA_SND_DEV_NO_IMMEDIATE_OPEN : 0;
    status = pjsua_set_snd_dev2(&param);
    if (status == PJ_SUCCESS) {
        apply_current_audio_gains();
    }
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_set_mic_gain(float level) {
    ensure_pj_thread();

    if (!g_initialized) {
        return -1;
    }
    if (level < 0.0f) {
        level = 0.0f;
    } else if (level > 2.0f) {
        level = 2.0f;
    }
    g_mic_gain = level;
    float eff = g_global_mic_muted ? 0.0f : map_perceptual_gain(g_mic_gain);
    pj_status_t status = pjsua_conf_adjust_rx_level(0, eff);
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_set_speaker_gain(float level) {
    ensure_pj_thread();

    if (!g_initialized) {
        return -1;
    }
    if (level < 0.0f) {
        level = 0.0f;
    } else if (level > 2.0f) {
        level = 2.0f;
    }
    g_speaker_gain = level;
    float eff = map_perceptual_gain(g_speaker_gain);
    pj_status_t status = pjsua_conf_adjust_tx_level(0, eff);
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_set_aec_enabled(bool enabled) {
    ensure_pj_thread();

    if (!g_initialized) {
        return -1;
    }
    unsigned ec_tail = enabled ? 200 : 0;
    pj_status_t status = pjsua_set_ec(ec_tail, PJMEDIA_ECHO_SPEEX);
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

int32_t pj_bridge_set_codec_priorities(const char **codec_prefixes, const uint8_t *priorities, int32_t count) {
    ensure_pj_thread();

    if (!g_initialized || codec_prefixes == NULL || priorities == NULL || count < 0) {
        return -1;
    }

    pjsua_codec_info codecs[64];
    unsigned codec_count = 64;
    pj_status_t status = pjsua_enum_codecs(codecs, &codec_count);
    if (status != PJ_SUCCESS) {
        return -(int32_t)status;
    }

    for (unsigned i = 0; i < codec_count; ++i) {
        char codec_id[128];
        copy_pj_str(&codecs[i].codec_id, codec_id, sizeof(codec_id));

        for (int32_t j = 0; j < count; ++j) {
            const char *prefix = codec_prefixes[j];
            if (prefix == NULL || prefix[0] == '\0') {
                continue;
            }
            size_t plen = strlen(prefix);
            if (strncasecmp(codec_id, prefix, plen) == 0 &&
                (codec_id[plen] == '\0' || codec_id[plen] == '/')) {
                pjsua_codec_set_priority(&codecs[i].codec_id, (pj_uint8_t)priorities[j]);
                break;
            }
        }
    }

    return 0;
}

int32_t pj_bridge_handle_ip_change(void) {
    ensure_pj_thread();

    if (!g_initialized) {
        return -1;
    }
    pjsua_ip_change_param param;
    pjsua_ip_change_param_default(&param);
    pj_status_t status = pjsua_handle_ip_change(&param);
    return (status == PJ_SUCCESS) ? 0 : -(int32_t)status;
}

#else /* Stub implementation when MASIP_REAL_PJSIP is not defined */

static bool g_stub_initialized = false;
static PjBridgeCallbacks g_stub_callbacks;
static int32_t g_stub_next_acc_id = 1;
static int32_t g_stub_next_call_id = 1;
static int32_t g_stub_next_rec_id = 1;

static void ensure_pj_thread(void) {
    /* No-op in stub mode */
}

int32_t pj_bridge_init(const PjBridgeCallbacks *callbacks, const char *stun_server, bool aec_enabled) {
    ensure_pj_thread();
    (void)stun_server;
    (void)aec_enabled;

    memset(&g_stub_callbacks, 0, sizeof(g_stub_callbacks));
    if (callbacks != NULL) {
        g_stub_callbacks = *callbacks;
    }
    g_stub_initialized = true;
    g_stub_next_acc_id = 1;
    g_stub_next_call_id = 1;
    g_stub_next_rec_id = 1;
    return 0;
}

void pj_bridge_destroy(void) {
    ensure_pj_thread();
    g_stub_initialized = false;
    memset(&g_stub_callbacks, 0, sizeof(g_stub_callbacks));
}

int32_t pj_bridge_add_account(const PjBridgeAccountConfig *config) {
    ensure_pj_thread();
    if (!g_stub_initialized || config == NULL || config->sip_server == NULL || config->username == NULL) {
        return -1;
    }
    if (config->sip_server[0] == '\0' || config->username[0] == '\0') {
        return -1;
    }
    return g_stub_next_acc_id++;
}

int32_t pj_bridge_remove_account(int32_t acc_id) {
    ensure_pj_thread();
    if (!g_stub_initialized || acc_id < 0) {
        return -1;
    }
    return 0;
}

int32_t pj_bridge_reregister_account(int32_t acc_id) {
    ensure_pj_thread();
    if (!g_stub_initialized || acc_id < 0) {
        return -1;
    }
    return 0;
}

int32_t pj_bridge_make_call(int32_t acc_id, const char *target_uri) {
    ensure_pj_thread();
    if (!g_stub_initialized || acc_id < 0 || target_uri == NULL || target_uri[0] == '\0') {
        return -1;
    }
    return g_stub_next_call_id++;
}

int32_t pj_bridge_answer_call(int32_t call_id, int32_t status_code) {
    ensure_pj_thread();
    (void)status_code;
    if (!g_stub_initialized || call_id < 0) {
        return -1;
    }
    return 0;
}

int32_t pj_bridge_hangup_call(int32_t call_id, int32_t status_code) {
    ensure_pj_thread();
    (void)status_code;
    if (!g_stub_initialized || call_id < 0) {
        return -1;
    }
    return 0;
}

int32_t pj_bridge_set_hold(int32_t call_id, bool on_hold) {
    ensure_pj_thread();
    (void)on_hold;
    if (!g_stub_initialized || call_id < 0) {
        return -1;
    }
    return 0;
}

int32_t pj_bridge_set_mute(int32_t call_id, bool muted) {
    ensure_pj_thread();
    (void)muted;
    if (!g_stub_initialized || call_id < 0) {
        return -1;
    }
    return 0;
}

int32_t pj_bridge_set_global_mute(bool muted) {
    ensure_pj_thread();
    (void)muted;
    return g_stub_initialized ? 0 : -1;
}

int32_t pj_bridge_send_dtmf(int32_t call_id, const char *digits, int32_t mode) {
    ensure_pj_thread();
    (void)mode;
    if (!g_stub_initialized || call_id < 0 || digits == NULL || digits[0] == '\0') {
        return -1;
    }
    return 0;
}

int32_t pj_bridge_transfer_call(int32_t call_id, const char *target_uri) {
    ensure_pj_thread();
    if (!g_stub_initialized || call_id < 0 || target_uri == NULL || target_uri[0] == '\0') {
        return -1;
    }
    return 0;
}

int32_t pj_bridge_transfer_replaces(int32_t call_id, int32_t dest_call_id) {
    ensure_pj_thread();
    if (!g_stub_initialized || call_id < 0 || dest_call_id < 0) {
        return -1;
    }
    return 0;
}

int32_t pj_bridge_conf_connect(int32_t source_port, int32_t sink_port) {
    ensure_pj_thread();
    if (!g_stub_initialized || source_port < 0 || sink_port < 0) {
        return -1;
    }
    return 0;
}

int32_t pj_bridge_conf_disconnect(int32_t source_port, int32_t sink_port) {
    ensure_pj_thread();
    if (!g_stub_initialized || source_port < 0 || sink_port < 0) {
        return -1;
    }
    return 0;
}

int32_t pj_bridge_start_recording(int32_t call_id, const char *file_path) {
    ensure_pj_thread();
    if (!g_stub_initialized || call_id < 0 || file_path == NULL || file_path[0] == '\0') {
        return -1;
    }
    return g_stub_next_rec_id++;
}

int32_t pj_bridge_stop_recording(int32_t recorder_id, int32_t call_id) {
    ensure_pj_thread();
    (void)call_id;
    if (!g_stub_initialized || recorder_id < 0) {
        return -1;
    }
    return 0;
}

int32_t pj_bridge_set_sound_devices(int32_t capture_dev, int32_t playback_dev) {
    ensure_pj_thread();
    (void)capture_dev;
    (void)playback_dev;
    return g_stub_initialized ? 0 : -1;
}

int32_t pj_bridge_set_sound_devices_by_name(const char *capture_name, const char *playback_name) {
    ensure_pj_thread();
    (void)capture_name;
    (void)playback_name;
    return g_stub_initialized ? 0 : -1;
}

int32_t pj_bridge_set_mic_gain(float level) {
    ensure_pj_thread();
    (void)level;
    return g_stub_initialized ? 0 : -1;
}

int32_t pj_bridge_set_speaker_gain(float level) {
    ensure_pj_thread();
    (void)level;
    return g_stub_initialized ? 0 : -1;
}

int32_t pj_bridge_set_aec_enabled(bool enabled) {
    ensure_pj_thread();
    (void)enabled;
    return g_stub_initialized ? 0 : -1;
}

int32_t pj_bridge_set_codec_priorities(const char **codec_prefixes, const uint8_t *priorities, int32_t count) {
    ensure_pj_thread();
    if (!g_stub_initialized || codec_prefixes == NULL || priorities == NULL || count < 0) {
        return -1;
    }
    return 0;
}

int32_t pj_bridge_handle_ip_change(void) {
    ensure_pj_thread();
    return g_stub_initialized ? 0 : -1;
}

#endif
