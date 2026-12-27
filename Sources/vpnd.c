/* sino-vpnd — root LaunchDaemon for Sino native Xray TUN + DNS management. */
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <arpa/inet.h>
#include <bsm/libbsm.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <limits.h>
#include <net/if.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <unistd.h>

#define SINO_VPND_VERSION 1
#define DEST "/Library/PrivilegedHelperTools/com.lov3u.sino.vpnd"
#define PLIST "/Library/LaunchDaemons/com.lov3u.sino.vpnd.plist"
#define SOCK "/var/run/com.lov3u.sino.vpnd.sock"
#define LABEL "com.lov3u.sino.vpnd"
#define ALLOWED_APP_DIR "/Applications/Sino.app"
#define ALLOWED_EXE_PATH "/Applications/Sino.app/Contents/MacOS/Sino"
#define ALLOWED_BUNDLE_ID "com.lov3u.sino"

#define RUNTIME_DIR "/Library/Application Support/SinoVPN"
#define BIN_DIR RUNTIME_DIR "/bin"
#define XRAY_BIN BIN_DIR "/xray"
#define GEOIP_PATH BIN_DIR "/geoip.dat"
#define GEOSITE_PATH BIN_DIR "/geosite.dat"
#define CONFIG_PATH RUNTIME_DIR "/config.json"
#define CONFIG_TMP RUNTIME_DIR "/config.json.tmp"
#define DNS_BACKUP_PATH RUNTIME_DIR "/dns-backup.json"
#define DNS_BACKUP_TMP RUNTIME_DIR "/dns-backup.json.tmp"
#define XRAY_LOG_PATH RUNTIME_DIR "/xray.log"

#define NETWORKSETUP_BIN "/usr/sbin/networksetup"
#define LAUNCHCTL_BIN "/bin/launchctl"

#define MAX_HEADER_LEN 256
#define MAX_CONFIG_LEN 262144
#define MAX_LOG_TAIL 8192
#define MAX_SERVICE_LEN 64
#define MAX_IFACE_LEN 15
#define MAX_DNS_SERVERS 16
#define MAX_IP_LEN 64
#define MAX_ASSET_BYTES (200UL * 1024UL * 1024UL)

typedef struct {
    char service[MAX_SERVICE_LEN + 1];
    int is_empty;
    int count;
    char servers[MAX_DNS_SERVERS][MAX_IP_LEN];
} VpnDnsBackup;

/* ---------- Pure validation & parsing helpers (unit-tested in Tests/vpndTests.c) ---------- */

static int vpnd_is_valid_service(const char *s) {
    if (!s) return 0;
    size_t len = strlen(s);
    if (len < 1 || len > MAX_SERVICE_LEN) return 0;
    if (s[0] == '-') return 0;
    int has_alnum = 0;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)s[i];
        int ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                 (c >= '0' && c <= '9') || c == ' ' || c == '_' ||
                 c == '(' || c == ')' || c == '-';
        if (!ok) return 0;
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) {
            has_alnum = 1;
        }
    }
    return has_alnum;
}

static int vpnd_is_valid_iface(const char *s) {
    if (!s) return 0;
    size_t len = strlen(s);
    if (len < 1 || len > MAX_IFACE_LEN) return 0;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)s[i];
        int ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                 (c >= '0' && c <= '9') || c == '_';
        if (!ok) return 0;
    }
    return 1;
}

static int vpnd_parse_uint(const char *s, size_t len, unsigned long *out) {
    if (len == 0) return -1;
    unsigned long val = 0;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)s[i];
        if (c < '0' || c > '9') return -1;
        unsigned long digit = (unsigned long)(c - '0');
        if (val > (ULONG_MAX - digit) / 10UL) return -1;
        val = val * 10UL + digit;
    }
    *out = val;
    return 0;
}

static int vpnd_parse_start_header(
    const char *line,
    char *iface_out, size_t iface_sz,
    int *port_out,
    size_t *len_out,
    char *service_out, size_t service_sz
) {
    if (!line || !iface_out || !port_out || !len_out || !service_out) return -1;
    if (strncmp(line, "START ", 6) != 0) return -1;

    const char *p = line + 6;
    const char *sp1 = strchr(p, ' ');
    if (!sp1 || sp1 == p) return -1;
    size_t ilen = (size_t)(sp1 - p);
    if (ilen >= iface_sz || ilen > MAX_IFACE_LEN) return -1;
    memcpy(iface_out, p, ilen);
    iface_out[ilen] = '\0';
    if (!vpnd_is_valid_iface(iface_out)) return -1;

    const char *p2 = sp1 + 1;
    const char *sp2 = strchr(p2, ' ');
    if (!sp2 || sp2 == p2) return -1;
    unsigned long port = 0;
    if (vpnd_parse_uint(p2, (size_t)(sp2 - p2), &port) != 0) return -1;
    if (port < 1024UL || port > 65535UL) return -1;

    const char *p3 = sp2 + 1;
    const char *sp3 = strchr(p3, ' ');
    if (!sp3 || sp3 == p3) return -1;
    unsigned long cfg_len = 0;
    if (vpnd_parse_uint(p3, (size_t)(sp3 - p3), &cfg_len) != 0) return -1;
    if (cfg_len < 1UL || cfg_len > (unsigned long)MAX_CONFIG_LEN) return -1;

    const char *svc = sp3 + 1;
    size_t slen = strlen(svc);
    if (slen == 0 || slen >= service_sz || !vpnd_is_valid_service(svc)) return -1;

    memcpy(service_out, svc, slen + 1);
    *port_out = (int)port;
    *len_out = (size_t)cfg_len;
    return 0;
}

static int vpnd_is_valid_ip_nonloopback(const char *s) {
    if (!s || s[0] == '\0' || strlen(s) >= MAX_IP_LEN) return 0;
    struct in_addr v4;
    if (inet_pton(AF_INET, s, &v4) == 1) {
        uint32_t h = ntohl(v4.s_addr);
        if ((h & 0xFF000000U) == 0x7F000000U) return 0; /* 127.0.0.0/8 */
        if ((h & 0xFF000000U) == 0x00000000U) return 0; /* 0.0.0.0/8 */
        return 1;
    }
    struct in6_addr v6;
    if (inet_pton(AF_INET6, s, &v6) == 1) {
        if (IN6_IS_ADDR_LOOPBACK(&v6) || IN6_IS_ADDR_UNSPECIFIED(&v6)) return 0;
        if (IN6_IS_ADDR_V4MAPPED(&v6)) {
            uint8_t first = v6.s6_addr[12];
            if (first == 127 || first == 0) return 0;
        }
        return 1;
    }
    return 0;
}

static int vpnd_parse_dns_output(const char *output, int *is_empty_out,
                                 char servers[MAX_DNS_SERVERS][MAX_IP_LEN],
                                 int *count_out) {
    if (!output || !is_empty_out || !count_out) return -1;
    const char *p = output;
    while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n') p++;
    if (strncmp(p, "There aren't any DNS Servers set", 32) == 0) {
        *is_empty_out = 1;
        *count_out = 0;
        return 0;
    }
    int count = 0;
    while (*p != '\0') {
        const char *nl = strchr(p, '\n');
        size_t line_len = nl ? (size_t)(nl - p) : strlen(p);
        size_t start = 0;
        while (start < line_len && (p[start] == ' ' || p[start] == '\t' || p[start] == '\r')) start++;
        size_t end = line_len;
        while (end > start && (p[end - 1] == ' ' || p[end - 1] == '\t' || p[end - 1] == '\r')) end--;
        if (end > start) {
            size_t tok_len = end - start;
            if (tok_len >= MAX_IP_LEN || count >= MAX_DNS_SERVERS) return -1;
            memcpy(servers[count], p + start, tok_len);
            servers[count][tok_len] = '\0';
            if (!vpnd_is_valid_ip_nonloopback(servers[count])) return -1;
            count++;
        }
        if (!nl) break;
        p = nl + 1;
    }
    if (count == 0) return -1;
    *is_empty_out = 0;
    *count_out = count;
    return 0;
}

static int vpnd_format_dns_backup(char *buf, size_t buf_sz, const VpnDnsBackup *b) {
    if (!buf || buf_sz == 0 || !b) return -1;
    if (!vpnd_is_valid_service(b->service)) return -1;
    if (b->is_empty) {
        if (b->count != 0) return -1;
        int n = snprintf(buf, buf_sz, "{\"service\":\"%s\",\"mode\":\"empty\",\"servers\":[]}\n", b->service);
        return (n > 0 && (size_t)n < buf_sz) ? n : -1;
    }
    if (b->count < 1 || b->count > MAX_DNS_SERVERS) return -1;
    size_t off = 0;
    int n = snprintf(buf, buf_sz, "{\"service\":\"%s\",\"mode\":\"servers\",\"servers\":[", b->service);
    if (n <= 0 || (size_t)n >= buf_sz) return -1;
    off = (size_t)n;
    for (int i = 0; i < b->count; i++) {
        if (!vpnd_is_valid_ip_nonloopback(b->servers[i])) return -1;
        n = snprintf(buf + off, buf_sz - off, "%s\"%s\"", i == 0 ? "" : ",", b->servers[i]);
        if (n <= 0 || (size_t)n >= buf_sz - off) return -1;
        off += (size_t)n;
    }
    n = snprintf(buf + off, buf_sz - off, "]}\n");
    if (n <= 0 || (size_t)n >= buf_sz - off) return -1;
    off += (size_t)n;
    return (int)off;
}

static void vpnd_skip_ws(const char **p) {
    while (**p == ' ' || **p == '\t' || **p == '\r' || **p == '\n') (*p)++;
}

static int vpnd_parse_json_str(const char **p, char *out, size_t out_sz) {
    vpnd_skip_ws(p);
    if (**p != '"') return -1;
    (*p)++;
    size_t len = 0;
    while (**p != '\0' && **p != '"') {
        unsigned char c = (unsigned char)**p;
        if (c < 0x20 || c == '\\') return -1;
        if (len + 1 >= out_sz) return -1;
        out[len++] = (char)c;
        (*p)++;
    }
    if (**p != '"') return -1;
    (*p)++;
    out[len] = '\0';
    return 0;
}

static int vpnd_parse_dns_backup(const char *json, VpnDnsBackup *out) {
    if (!json || !out) return -1;
    memset(out, 0, sizeof(*out));
    const char *p = json;
    int got_service = 0, got_mode = 0, got_servers = 0;
    char mode[16];
    mode[0] = '\0';

    vpnd_skip_ws(&p);
    if (*p != '{') return -1;
    p++;
    vpnd_skip_ws(&p);
    if (*p == '}') return -1;

    while (1) {
        char key[32];
        if (vpnd_parse_json_str(&p, key, sizeof(key)) != 0) return -1;
        vpnd_skip_ws(&p);
        if (*p != ':') return -1;
        p++;
        if (strcmp(key, "service") == 0) {
            if (got_service) return -1;
            if (vpnd_parse_json_str(&p, out->service, sizeof(out->service)) != 0) return -1;
            got_service = 1;
        } else if (strcmp(key, "mode") == 0) {
            if (got_mode) return -1;
            if (vpnd_parse_json_str(&p, mode, sizeof(mode)) != 0) return -1;
            got_mode = 1;
        } else if (strcmp(key, "servers") == 0) {
            if (got_servers) return -1;
            vpnd_skip_ws(&p);
            if (*p != '[') return -1;
            p++;
            vpnd_skip_ws(&p);
            if (*p != ']') {
                while (1) {
                    if (out->count >= MAX_DNS_SERVERS) return -1;
                    if (vpnd_parse_json_str(&p, out->servers[out->count], MAX_IP_LEN) != 0) return -1;
                    out->count++;
                    vpnd_skip_ws(&p);
                    if (*p == ',') {
                        p++;
                        continue;
                    }
                    if (*p == ']') break;
                    return -1;
                }
            }
            p++;
            got_servers = 1;
        } else {
            return -1;
        }
        vpnd_skip_ws(&p);
        if (*p == ',') {
            p++;
            continue;
        }
        if (*p == '}') {
            p++;
            break;
        }
        return -1;
    }
    vpnd_skip_ws(&p);
    if (*p != '\0') return -1;
    if (!got_service || !got_mode || !got_servers) return -1;
    if (!vpnd_is_valid_service(out->service)) return -1;
    if (strcmp(mode, "empty") == 0) {
        if (out->count != 0) return -1;
        out->is_empty = 1;
        return 0;
    }
    if (strcmp(mode, "servers") == 0) {
        if (out->count < 1) return -1;
        for (int i = 0; i < out->count; i++) {
            if (!vpnd_is_valid_ip_nonloopback(out->servers[i])) return -1;
        }
        out->is_empty = 0;
        return 0;
    }
    return -1;
}

static void vpnd_sanitize_error_line(const char *src, char *dst, size_t dst_sz) {
    if (!dst || dst_sz == 0) return;
    dst[0] = '\0';
    if (!src) return;
    size_t out = 0;
    int prev_space = 1;
    for (size_t i = 0; src[i] != '\0' && out + 1 < dst_sz; i++) {
        unsigned char c = (unsigned char)src[i];
        if (c < 0x20 || c == 0x7F || c == ' ') {
            if (!prev_space) {
                dst[out++] = ' ';
                prev_space = 1;
            }
        } else {
            dst[out++] = (char)c;
            prev_space = 0;
        }
    }
    while (out > 0 && dst[out - 1] == ' ') out--;
    dst[out] = '\0';
}

static void vpnd_last_nonempty_line(const char *src, char *dst, size_t dst_sz) {
    if (!dst || dst_sz == 0) return;
    dst[0] = '\0';
    if (!src) return;
    const char *p = src;
    char cand[256];
    while (*p != '\0') {
        const char *nl = strchr(p, '\n');
        size_t len = nl ? (size_t)(nl - p) : strlen(p);
        if (len >= sizeof(cand)) len = sizeof(cand) - 1;
        memcpy(cand, p, len);
        cand[len] = '\0';
        char clean[256];
        vpnd_sanitize_error_line(cand, clean, sizeof(clean));
        if (clean[0] != '\0') {
            vpnd_sanitize_error_line(clean, dst, dst_sz);
        }
        if (!nl) break;
        p = nl + 1;
    }
}

#ifndef VPND_TESTING

extern char **environ;

static int g_listen = -1;
static int g_sig_pipe[2] = { -1, -1 };
static volatile sig_atomic_t g_term_requested = 0;
static volatile sig_atomic_t g_chld_pending = 0;

static pid_t g_child_pid = -1;
static int g_http_port = 0;
static char g_iface[MAX_IFACE_LEN + 1];
static char g_service[MAX_SERVICE_LEN + 1];

static int write_all(int fd, const void *buf, size_t len) {
    const unsigned char *p = (const unsigned char *)buf;
    size_t sent = 0;
    while (sent < len) {
        ssize_t n = write(fd, p + sent, len - sent);
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (n == 0) return -1;
        sent += (size_t)n;
    }
    return 0;
}

static int reply_str(int fd, const char *s) {
    return write_all(fd, s, strlen(s));
}

static int reply_err(int fd, const char *msg) {
    char clean[220];
    vpnd_sanitize_error_line(msg && msg[0] ? msg : "error", clean, sizeof(clean));
    if (clean[0] == '\0') strcpy(clean, "error");
    char line[256];
    int n = snprintf(line, sizeof(line), "ERR %s\n", clean);
    if (n <= 0 || (size_t)n >= sizeof(line)) return reply_str(fd, "ERR error\n");
    return write_all(fd, line, (size_t)n);
}

static void drain_fd_into(int fd, char *buf, size_t buf_sz, size_t *used, int *open_flag) {
    char tmp[1024];
    while (1) {
        ssize_t n = read(fd, tmp, sizeof(tmp));
        if (n > 0) {
            if (buf && buf_sz > 1 && *used < buf_sz - 1) {
                size_t room = buf_sz - 1 - *used;
                size_t copy = (size_t)n < room ? (size_t)n : room;
                memcpy(buf + *used, tmp, copy);
                *used += copy;
                buf[*used] = '\0';
            }
            continue;
        }
        if (n == 0) {
            *open_flag = 0;
            return;
        }
        if (errno == EINTR) continue;
        if (errno == EAGAIN || errno == EWOULDBLOCK) return;
        *open_flag = 0;
        return;
    }
}

static int run_cmd_capture(
    char *const argv[],
    char *const envp[],
    char *out_buf, size_t out_sz,
    char *err_buf, size_t err_sz
) {
    if (out_buf && out_sz > 0) out_buf[0] = '\0';
    if (err_buf && err_sz > 0) err_buf[0] = '\0';

    int out_p[2] = { -1, -1 };
    int err_p[2] = { -1, -1 };
    if (pipe(out_p) != 0) return -1;
    if (pipe(err_p) != 0) {
        close(out_p[0]);
        close(out_p[1]);
        return -1;
    }

    posix_spawn_file_actions_t fa;
    if (posix_spawn_file_actions_init(&fa) != 0) {
        close(out_p[0]); close(out_p[1]);
        close(err_p[0]); close(err_p[1]);
        return -1;
    }
    int rc = -1;
    int devnull_ok = (posix_spawn_file_actions_addopen(&fa, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0);
    if (devnull_ok &&
        posix_spawn_file_actions_adddup2(&fa, out_p[1], STDOUT_FILENO) == 0 &&
        posix_spawn_file_actions_adddup2(&fa, err_p[1], STDERR_FILENO) == 0 &&
        posix_spawn_file_actions_addclose(&fa, out_p[0]) == 0 &&
        posix_spawn_file_actions_addclose(&fa, out_p[1]) == 0 &&
        posix_spawn_file_actions_addclose(&fa, err_p[0]) == 0 &&
        posix_spawn_file_actions_addclose(&fa, err_p[1]) == 0) {
        pid_t pid = -1;
        if (posix_spawn(&pid, argv[0], &fa, NULL, argv, envp) == 0) {
            close(out_p[1]); out_p[1] = -1;
            close(err_p[1]); err_p[1] = -1;
            (void)fcntl(out_p[0], F_SETFL, O_NONBLOCK);
            (void)fcntl(err_p[0], F_SETFL, O_NONBLOCK);

            int out_open = 1, err_open = 1;
            size_t out_used = 0, err_used = 0;
            while (out_open || err_open) {
                struct pollfd pfds[2];
                nfds_t nfds = 0;
                int out_idx = -1, err_idx = -1;
                if (out_open) {
                    out_idx = (int)nfds;
                    pfds[nfds].fd = out_p[0];
                    pfds[nfds].events = POLLIN | POLLHUP;
                    pfds[nfds].revents = 0;
                    nfds++;
                }
                if (err_open) {
                    err_idx = (int)nfds;
                    pfds[nfds].fd = err_p[0];
                    pfds[nfds].events = POLLIN | POLLHUP;
                    pfds[nfds].revents = 0;
                    nfds++;
                }
                int pr = poll(pfds, nfds, 1000);
                if (pr < 0) {
                    if (errno == EINTR) continue;
                    break;
                }
                if (out_idx >= 0 && pfds[out_idx].revents != 0) {
                    drain_fd_into(out_p[0], out_buf, out_sz, &out_used, &out_open);
                }
                if (err_idx >= 0 && pfds[err_idx].revents != 0) {
                    drain_fd_into(err_p[0], err_buf, err_sz, &err_used, &err_open);
                }
            }
            int st = 0;
            while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
            if (WIFEXITED(st)) rc = WEXITSTATUS(st);
        }
    }
    posix_spawn_file_actions_destroy(&fa);
    if (out_p[0] >= 0) close(out_p[0]);
    if (out_p[1] >= 0) close(out_p[1]);
    if (err_p[0] >= 0) close(err_p[0]);
    if (err_p[1] >= 0) close(err_p[1]);
    return rc;
}

static char *const kCleanEnv[] = {
    "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
    NULL
};

static char *const kXrayEnv[] = {
    "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
    "GODEBUG=multipathtcp=0",
    "XRAY_LOCATION_ASSET=" BIN_DIR,
    NULL
};

static int ensure_root_dir(const char *path, mode_t mode) {
    if (mkdir(path, mode) != 0 && errno != EEXIST) return -1;
    struct stat st;
    if (lstat(path, &st) != 0) return -1;
    if (!S_ISDIR(st.st_mode)) return -1;
    if (chown(path, 0, 0) != 0) return -1;
    if (chmod(path, mode) != 0) return -1;
    return 0;
}

static int ensure_runtime_dirs(void) {
    if (ensure_root_dir(RUNTIME_DIR, 0700) != 0) return -1;
    if (ensure_root_dir(BIN_DIR, 0755) != 0) return -1;
    return 0;
}

static int verify_root_exec(const char *path) {
    struct stat st;
    if (lstat(RUNTIME_DIR, &st) != 0 || !S_ISDIR(st.st_mode) || st.st_uid != 0 || (st.st_mode & 0022) != 0) return -1;
    if (lstat(BIN_DIR, &st) != 0 || !S_ISDIR(st.st_mode) || st.st_uid != 0 || (st.st_mode & 0022) != 0) return -1;
    if (lstat(path, &st) != 0 || !S_ISREG(st.st_mode) || st.st_uid != 0 || (st.st_mode & 0022) != 0) return -1;
    if ((st.st_mode & 0111) == 0) return -1;
    return 0;
}

static int write_file_atomic(const char *dst, const char *tmp, const void *data, size_t len, mode_t mode) {
    (void)unlink(tmp);
    int fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    if (fd < 0) return -1;
    int ok = 0;
    if (fchown(fd, 0, 0) == 0 && fchmod(fd, mode) == 0 &&
        write_all(fd, data, len) == 0 && fsync(fd) == 0) {
        ok = 1;
    }
    if (close(fd) != 0) ok = 0;
    if (!ok) {
        (void)unlink(tmp);
        return -1;
    }
    if (rename(tmp, dst) != 0) {
        (void)unlink(tmp);
        return -1;
    }
    return 0;
}

static int copy_fd_atomic(int src_fd, const char *dst, mode_t mode, int require_nonempty) {
    struct stat st;
    if (fstat(src_fd, &st) != 0 || !S_ISREG(st.st_mode)) return -1;
    if (require_nonempty && st.st_size <= 0) return -1;
    if (st.st_size < 0 || (unsigned long)st.st_size > MAX_ASSET_BYTES) return -1;

    char tmp[PATH_MAX];
    int n = snprintf(tmp, sizeof(tmp), "%s.tmp", dst);
    if (n <= 0 || (size_t)n >= sizeof(tmp)) return -1;
    (void)unlink(tmp);

    int dst_fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    if (dst_fd < 0) return -1;
    int ok = 1;
    if (fchown(dst_fd, 0, 0) != 0 || fchmod(dst_fd, mode) != 0) ok = 0;

    char buf[32768];
    unsigned long total = 0;
    while (ok) {
        ssize_t r = read(src_fd, buf, sizeof(buf));
        if (r == 0) break;
        if (r < 0) {
            if (errno == EINTR) continue;
            ok = 0;
            break;
        }
        total += (unsigned long)r;
        if (total > MAX_ASSET_BYTES || write_all(dst_fd, buf, (size_t)r) != 0) {
            ok = 0;
            break;
        }
    }
    if (ok && fsync(dst_fd) != 0) ok = 0;
    if (close(dst_fd) != 0) ok = 0;
    if (!ok || rename(tmp, dst) != 0) {
        (void)unlink(tmp);
        return -1;
    }
    return 0;
}

static int copy_core_assets(const char *src_bin_dir) {
    if (!src_bin_dir || src_bin_dir[0] != '/') {
        fprintf(stderr, "src_bin_dir must be an absolute path\n");
        return -1;
    }
    struct stat dst_st;
    if (lstat(src_bin_dir, &dst_st) != 0 || !S_ISDIR(dst_st.st_mode)) {
        fprintf(stderr, "src_bin_dir missing or not a directory\n");
        return -1;
    }
    int dir_fd = open(src_bin_dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    if (dir_fd < 0) {
        perror("open src_bin_dir");
        return -1;
    }
    if (ensure_runtime_dirs() != 0) {
        close(dir_fd);
        fprintf(stderr, "failed to prepare %s\n", RUNTIME_DIR);
        return -1;
    }

    int xray_fd = openat(dir_fd, "xray", O_RDONLY | O_NOFOLLOW);
    if (xray_fd < 0) {
        perror("open xray");
        close(dir_fd);
        return -1;
    }
    int rc = copy_fd_atomic(xray_fd, XRAY_BIN, 0755, 1);
    close(xray_fd);
    if (rc != 0) {
        close(dir_fd);
        fprintf(stderr, "failed to install xray binary\n");
        return -1;
    }

    const char *opt_names[2] = { "geoip.dat", "geosite.dat" };
    const char *opt_dsts[2] = { GEOIP_PATH, GEOSITE_PATH };
    for (int i = 0; i < 2; i++) {
        int fd = openat(dir_fd, opt_names[i], O_RDONLY | O_NOFOLLOW);
        if (fd < 0) {
            if (errno == ENOENT) continue;
            close(dir_fd);
            fprintf(stderr, "failed to open %s\n", opt_names[i]);
            return -1;
        }
        int ok = copy_fd_atomic(fd, opt_dsts[i], 0644, 0);
        close(fd);
        if (ok != 0) {
            close(dir_fd);
            fprintf(stderr, "failed to copy %s\n", opt_names[i]);
            return -1;
        }
    }
    close(dir_fd);
    return 0;
}

static int backup_dns_if_absent(const char *service, char *err_out, size_t err_sz) {
    struct stat st;
    if (lstat(DNS_BACKUP_PATH, &st) == 0) {
        return 0; /* Never overwrite an existing backup. */
    }
    if (errno != ENOENT) {
        snprintf(err_out, err_sz, "cannot stat DNS backup");
        return -1;
    }

    char *argv[] = { NETWORKSETUP_BIN, "-getdnsservers", (char *)service, NULL };
    char out_buf[2048];
    char err_buf[512];
    int rc = run_cmd_capture(argv, kCleanEnv, out_buf, sizeof(out_buf), err_buf, sizeof(err_buf));
    if (rc != 0) {
        vpnd_last_nonempty_line(err_buf[0] ? err_buf : out_buf, err_out, err_sz);
        if (!err_out[0]) snprintf(err_out, err_sz, "networksetup -getdnsservers failed (%d)", rc);
        return -1;
    }

    VpnDnsBackup b;
    memset(&b, 0, sizeof(b));
    strncpy(b.service, service, MAX_SERVICE_LEN);
    if (vpnd_parse_dns_output(out_buf, &b.is_empty, b.servers, &b.count) != 0) {
        snprintf(err_out, err_sz, "refusing invalid or loopback DNS baseline");
        return -1;
    }

    char json[2048];
    int jlen = vpnd_format_dns_backup(json, sizeof(json), &b);
    if (jlen <= 0) {
        snprintf(err_out, err_sz, "failed to serialize DNS backup");
        return -1;
    }
    if (write_file_atomic(DNS_BACKUP_PATH, DNS_BACKUP_TMP, json, (size_t)jlen, 0600) != 0) {
        snprintf(err_out, err_sz, "failed to write DNS backup");
        return -1;
    }
    return 0;
}

static int apply_dns_hijack(const char *service, char *err_out, size_t err_sz) {
    char *argv[] = { NETWORKSETUP_BIN, "-setdnsservers", (char *)service, "127.0.0.1", NULL };
    char out_buf[512];
    char err_buf[512];
    int rc = run_cmd_capture(argv, kCleanEnv, out_buf, sizeof(out_buf), err_buf, sizeof(err_buf));
    if (rc != 0) {
        vpnd_last_nonempty_line(err_buf[0] ? err_buf : out_buf, err_out, err_sz);
        if (!err_out[0]) snprintf(err_out, err_sz, "networksetup -setdnsservers failed (%d)", rc);
        return -1;
    }
    return 0;
}

static int restore_dns_if_needed(char *err_out, size_t err_sz) {
    if (err_out && err_sz > 0) err_out[0] = '\0';
    int fd = open(DNS_BACKUP_PATH, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) {
        if (errno == ENOENT) return 0;
        if (err_out && err_sz > 0) snprintf(err_out, err_sz, "cannot open DNS backup");
        return -1;
    }
    struct stat bst;
    if (fstat(fd, &bst) != 0 || !S_ISREG(bst.st_mode) || bst.st_uid != 0) {
        close(fd);
        if (err_out && err_sz > 0) snprintf(err_out, err_sz, "unsafe DNS backup file");
        return -1;
    }
    char json[4096];
    ssize_t total = 0;
    while (total < (ssize_t)sizeof(json) - 1) {
        ssize_t r = read(fd, json + total, sizeof(json) - 1 - (size_t)total);
        if (r == 0) break;
        if (r < 0) {
            if (errno == EINTR) continue;
            close(fd);
            if (err_out && err_sz > 0) snprintf(err_out, err_sz, "cannot read DNS backup");
            return -1;
        }
        total += r;
    }
    close(fd);
    json[total] = '\0';

    VpnDnsBackup b;
    if (vpnd_parse_dns_backup(json, &b) != 0) {
        if (err_out && err_sz > 0) snprintf(err_out, err_sz, "corrupt DNS backup kept on disk");
        return -1;
    }

    char *argv[MAX_DNS_SERVERS + 5];
    int argc = 0;
    argv[argc++] = NETWORKSETUP_BIN;
    argv[argc++] = "-setdnsservers";
    argv[argc++] = b.service;
    if (b.is_empty) {
        argv[argc++] = "Empty";
    } else {
        for (int i = 0; i < b.count; i++) {
            argv[argc++] = b.servers[i];
        }
    }
    argv[argc] = NULL;

    char out_buf[512];
    char err_buf[512];
    int rc = run_cmd_capture(argv, kCleanEnv, out_buf, sizeof(out_buf), err_buf, sizeof(err_buf));
    if (rc != 0) {
        if (err_out && err_sz > 0) {
            vpnd_last_nonempty_line(err_buf[0] ? err_buf : out_buf, err_out, err_sz);
            if (!err_out[0]) snprintf(err_out, err_sz, "networksetup restore failed (%d)", rc);
        }
        return -1; /* Keep dns-backup.json intact for retry. */
    }
    if (unlink(DNS_BACKUP_PATH) != 0 && errno != ENOENT) {
        if (err_out && err_sz > 0) snprintf(err_out, err_sz, "DNS restored but backup unlink failed");
        return -1;
    }
    return 0;
}

static int peer_signer_matches_self(CFDictionaryRef peer_info) {
    SecCodeRef self_code = NULL;
    CFDictionaryRef self_info = NULL;
    int ok = 0;

    if (SecCodeCopySelf(kSecCSDefaultFlags, &self_code) == errSecSuccess && self_code) {
        if (SecCodeCopySigningInformation(self_code, kSecCSSigningInformation, &self_info) == errSecSuccess && self_info) {
            CFArrayRef self_certs = CFDictionaryGetValue(self_info, kSecCodeInfoCertificates);
            CFArrayRef peer_certs = CFDictionaryGetValue(peer_info, kSecCodeInfoCertificates);
            if (self_certs && CFGetTypeID(self_certs) == CFArrayGetTypeID() && CFArrayGetCount(self_certs) > 0 &&
                peer_certs && CFGetTypeID(peer_certs) == CFArrayGetTypeID() && CFArrayGetCount(peer_certs) > 0 &&
                CFEqual(CFArrayGetValueAtIndex(self_certs, 0), CFArrayGetValueAtIndex(peer_certs, 0))) {
                ok = 1;
            }
            CFRelease(self_info);
        }
        CFRelease(self_code);
    }
    return ok;
}

static int peer_ok(int fd) {
    audit_token_t tok;
    socklen_t len = sizeof(tok);
    if (getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &tok, &len) != 0) return 0;
    pid_t pid = audit_token_to_pid(tok);
    if (pid <= 0) return 0;

    char raw_path[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(pid, raw_path, sizeof(raw_path)) <= 0) return 0;

    char resolved[PATH_MAX];
    if (!realpath(raw_path, resolved)) return 0;
    if (strcmp(resolved, ALLOWED_EXE_PATH) != 0) return 0;

    struct stat st_app, st_exe;
    if (stat(ALLOWED_APP_DIR, &st_app) != 0 || !S_ISDIR(st_app.st_mode)) return 0;
    if ((st_app.st_mode & S_IWOTH) != 0) return 0;
    if (stat(resolved, &st_exe) != 0 || !S_ISREG(st_exe.st_mode)) return 0;
    if ((st_exe.st_mode & S_IWOTH) != 0) return 0;

    int authorized = 0;
    CFDataRef tok_data = CFDataCreate(kCFAllocatorDefault, (const UInt8 *)&tok, sizeof(tok));
    if (!tok_data) return 0;
    const void *keys[] = { kSecGuestAttributeAudit };
    const void *vals[] = { tok_data };
    CFDictionaryRef attrs = CFDictionaryCreate(
        kCFAllocatorDefault, keys, vals, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks
    );
    CFRelease(tok_data);
    if (!attrs) return 0;

    SecCodeRef guest = NULL;
    if (SecCodeCopyGuestWithAttributes(NULL, attrs, kSecCSDefaultFlags, &guest) == errSecSuccess && guest) {
        if (SecCodeCheckValidity(guest, kSecCSDefaultFlags, NULL) == errSecSuccess) {
            CFURLRef code_url = NULL;
            char code_path[PATH_MAX];
            if (SecCodeCopyPath(guest, kSecCSDefaultFlags, &code_url) == errSecSuccess && code_url) {
                if (CFURLGetFileSystemRepresentation(code_url, true, (UInt8 *)code_path, sizeof(code_path))) {
                    char code_real[PATH_MAX];
                    if (realpath(code_path, code_real) &&
                        (strcmp(code_real, ALLOWED_APP_DIR) == 0 || strcmp(code_real, ALLOWED_EXE_PATH) == 0)) {
                        CFDictionaryRef info = NULL;
                        if (SecCodeCopySigningInformation(guest, kSecCSSigningInformation, &info) == errSecSuccess && info) {
                            CFStringRef ident = CFDictionaryGetValue(info, kSecCodeInfoIdentifier);
                            if (ident && CFGetTypeID(ident) == CFStringGetTypeID() &&
                                CFStringCompare(ident, CFSTR(ALLOWED_BUNDLE_ID), 0) == kCFCompareEqualTo) {
                                if (peer_signer_matches_self(info)) {
                                    authorized = 1;
                                }
                            }
                            CFRelease(info);
                        }
                    }
                }
                CFRelease(code_url);
            }
        }
        CFRelease(guest);
    }
    CFRelease(attrs);
    return authorized;
}

static void clear_child_state(void) {
    g_child_pid = -1;
    g_http_port = 0;
    g_iface[0] = '\0';
    g_service[0] = '\0';
}

static void reap_child_if_exited(int restore_on_exit) {
    if (g_child_pid <= 0) return;
    int st = 0;
    pid_t r = waitpid(g_child_pid, &st, WNOHANG);
    if (r == g_child_pid || (r < 0 && errno == ECHILD)) {
        clear_child_state();
        if (restore_on_exit) {
            char err[220];
            if (restore_dns_if_needed(err, sizeof(err)) != 0) {
                fprintf(stderr, "sino-vpnd: DNS restore after child exit failed: %s\n", err);
            }
        }
    }
}

static void stop_child(void) {
    if (g_child_pid <= 0) return;
    pid_t pid = g_child_pid;
    (void)kill(pid, SIGTERM);
    for (int i = 0; i < 30; i++) {
        int st = 0;
        pid_t r = waitpid(pid, &st, WNOHANG);
        if (r == pid || (r < 0 && errno == ECHILD)) {
            clear_child_state();
            return;
        }
        usleep(50000);
    }
    (void)kill(pid, SIGKILL);
    int st = 0;
    while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
    clear_child_state();
}

static int is_port_open(int port) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return 0;
    int fl = fcntl(fd, F_GETFL, 0);
    if (fl >= 0) (void)fcntl(fd, F_SETFL, fl | O_NONBLOCK);
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_len = (uint8_t)sizeof(addr);
    addr.sin_family = AF_INET;
    addr.sin_port = htons((uint16_t)port);
    (void)inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr);

    int ok = 0;
    int rc = connect(fd, (struct sockaddr *)&addr, sizeof(addr));
    if (rc == 0) {
        ok = 1;
    } else if (errno == EINPROGRESS) {
        struct pollfd pfd = { .fd = fd, .events = POLLOUT, .revents = 0 };
        if (poll(&pfd, 1, 150) > 0 && (pfd.revents & POLLOUT) != 0) {
            int so_err = 0;
            socklen_t slen = sizeof(so_err);
            if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &so_err, &slen) == 0 && so_err == 0) {
                ok = 1;
            }
        }
    }
    close(fd);
    return ok;
}

static int read_more(int fd, char *buf, size_t cap, size_t *used) {
    while (1) {
        ssize_t n = read(fd, buf + *used, cap - *used);
        if (n > 0) {
            *used += (size_t)n;
            return 1;
        }
        if (n == 0) return 0;
        if (errno == EINTR) continue;
        return -1;
    }
}

static int read_payload(int fd, char *buf, size_t *buf_used, size_t buf_cap, unsigned char *dst, size_t need) {
    size_t got = 0;
    if (*buf_used > 0) {
        size_t take = *buf_used < need ? *buf_used : need;
        memcpy(dst, buf, take);
        got = take;
        if (take < *buf_used) {
            memmove(buf, buf + take, *buf_used - take);
        }
        *buf_used -= take;
    }
    while (got < need) {
        ssize_t n = read(fd, dst + got, need - got);
        if (n > 0) {
            got += (size_t)n;
            continue;
        }
        if (n < 0 && errno == EINTR) continue;
        return -1;
    }
    (void)buf_cap;
    return 0;
}

static int spawn_xray(pid_t *pid_out) {
    (void)unlink(XRAY_LOG_PATH);
    int log_fd = open(XRAY_LOG_PATH, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    if (log_fd < 0) return -1;
    if (fchown(log_fd, 0, 0) != 0 || fchmod(log_fd, 0600) != 0) {
        close(log_fd);
        return -1;
    }

    posix_spawn_file_actions_t fa;
    if (posix_spawn_file_actions_init(&fa) != 0) {
        close(log_fd);
        return -1;
    }
    pid_t pid = -1;
    int ok = 0;
    if (posix_spawn_file_actions_addopen(&fa, STDIN_FILENO, "/dev/null", O_RDONLY, 0) == 0 &&
        posix_spawn_file_actions_adddup2(&fa, log_fd, STDOUT_FILENO) == 0 &&
        posix_spawn_file_actions_adddup2(&fa, log_fd, STDERR_FILENO) == 0 &&
        posix_spawn_file_actions_addclose(&fa, log_fd) == 0) {
        char *argv[] = { XRAY_BIN, "run", "-c", CONFIG_PATH, NULL };
        if (posix_spawn(&pid, XRAY_BIN, &fa, NULL, argv, kXrayEnv) == 0 && pid > 1) {
            ok = 1;
        }
    }
    posix_spawn_file_actions_destroy(&fa);
    close(log_fd);
    if (!ok) return -1;
    *pid_out = pid;
    return 0;
}

static void handle_status(int fd) {
    reap_child_if_exited(1);
    struct stat st;
    int has_backup = (lstat(DNS_BACKUP_PATH, &st) == 0) ? 1 : 0;
    int running = (g_child_pid > 0) ? 1 : 0;
    char out[512];
    int n = snprintf(
        out, sizeof(out),
        "OK {\"ver\":%d,\"running\":%s,\"pid\":%d,\"port\":%d,\"iface\":\"%s\",\"service\":\"%s\",\"dnsBackup\":%s}\n",
        SINO_VPND_VERSION,
        running ? "true" : "false",
        running ? (int)g_child_pid : 0,
        running ? g_http_port : 0,
        running ? g_iface : "",
        running ? g_service : "",
        has_backup ? "true" : "false"
    );
    if (n > 0 && (size_t)n < sizeof(out)) {
        (void)write_all(fd, out, (size_t)n);
    } else {
        (void)reply_err(fd, "status format error");
    }
}

static void handle_log(int fd) {
    int log_fd = open(XRAY_LOG_PATH, O_RDONLY | O_NOFOLLOW);
    if (log_fd < 0) {
        (void)reply_str(fd, "OK 0\n");
        return;
    }
    struct stat st;
    if (fstat(log_fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0) {
        close(log_fd);
        (void)reply_str(fd, "OK 0\n");
        return;
    }
    off_t start = st.st_size > MAX_LOG_TAIL ? st.st_size - MAX_LOG_TAIL : 0;
    size_t want = (size_t)(st.st_size - start);
    if (want > MAX_LOG_TAIL) want = MAX_LOG_TAIL;
    if (lseek(log_fd, start, SEEK_SET) < 0) {
        close(log_fd);
        (void)reply_str(fd, "OK 0\n");
        return;
    }
    unsigned char buf[MAX_LOG_TAIL];
    size_t got = 0;
    while (got < want) {
        ssize_t r = read(log_fd, buf + got, want - got);
        if (r == 0) break;
        if (r < 0) {
            if (errno == EINTR) continue;
            break;
        }
        got += (size_t)r;
    }
    close(log_fd);
    char hdr[32];
    int hn = snprintf(hdr, sizeof(hdr), "OK %zu\n", got);
    if (hn > 0 && write_all(fd, hdr, (size_t)hn) == 0 && got > 0) {
        (void)write_all(fd, buf, got);
    }
}

static void handle_stop(int fd) {
    reap_child_if_exited(0);
    stop_child();
    char err[220];
    if (restore_dns_if_needed(err, sizeof(err)) != 0) {
        (void)reply_err(fd, err);
        return;
    }
    (void)reply_str(fd, "OK\n");
}

static int handle_start(int fd, const char *hdr_line, char *buf, size_t *buf_used, size_t buf_cap) {
    char iface[MAX_IFACE_LEN + 1];
    char service[MAX_SERVICE_LEN + 1];
    int http_port = 0;
    size_t cfg_len = 0;

    if (vpnd_parse_start_header(hdr_line, iface, sizeof(iface), &http_port, &cfg_len, service, sizeof(service)) != 0) {
        (void)reply_err(fd, "invalid START arguments");
        return -1; /* Stream framing unknown if caller follows with payload. */
    }

    unsigned char *payload = (unsigned char *)malloc(cfg_len);
    if (!payload) {
        (void)reply_err(fd, "out of memory");
        return -1;
    }
    if (read_payload(fd, buf, buf_used, buf_cap, payload, cfg_len) != 0) {
        free(payload);
        (void)reply_err(fd, "incomplete config payload");
        return -1;
    }

    char err[220];
    reap_child_if_exited(0);
    stop_child();
    if (restore_dns_if_needed(err, sizeof(err)) != 0) {
        free(payload);
        (void)reply_err(fd, err);
        return 0;
    }
    if (verify_root_exec(XRAY_BIN) != 0) {
        free(payload);
        (void)reply_err(fd, "root xray binary missing or unsafe");
        return 0;
    }
    if (if_nametoindex(iface) == 0) {
        free(payload);
        (void)reply_err(fd, "interface does not exist");
        return 0;
    }
    if (write_file_atomic(CONFIG_PATH, CONFIG_TMP, payload, cfg_len, 0600) != 0) {
        free(payload);
        (void)reply_err(fd, "failed to write config.json");
        return 0;
    }
    free(payload);

    char *test_argv[] = { XRAY_BIN, "run", "-test", "-c", CONFIG_PATH, NULL };
    char test_out[4096];
    char test_err[4096];
    int trc = run_cmd_capture(test_argv, kXrayEnv, test_out, sizeof(test_out), test_err, sizeof(test_err));
    if (trc != 0) {
        const char *msg_src = test_err[0] ? test_err : test_out;
        (void)write_file_atomic(XRAY_LOG_PATH, RUNTIME_DIR "/xray.log.tmp", msg_src, strlen(msg_src), 0600);
        vpnd_last_nonempty_line(msg_src, err, sizeof(err));
        if (!err[0]) snprintf(err, sizeof(err), "xray config test failed (%d)", trc);
        (void)reply_err(fd, err);
        return 0;
    }

    if (backup_dns_if_absent(service, err, sizeof(err)) != 0) {
        (void)reply_err(fd, err);
        return 0;
    }
    if (apply_dns_hijack(service, err, sizeof(err)) != 0) {
        char rerr[220];
        (void)restore_dns_if_needed(rerr, sizeof(rerr));
        (void)reply_err(fd, err);
        return 0;
    }

    pid_t pid = -1;
    if (spawn_xray(&pid) != 0) {
        char rerr[220];
        (void)restore_dns_if_needed(rerr, sizeof(rerr));
        (void)reply_err(fd, "failed to spawn xray");
        return 0;
    }

    g_child_pid = pid;
    g_http_port = http_port;
    strncpy(g_iface, iface, MAX_IFACE_LEN);
    g_iface[MAX_IFACE_LEN] = '\0';
    strncpy(g_service, service, MAX_SERVICE_LEN);
    g_service[MAX_SERVICE_LEN] = '\0';

    int ready = 0;
    for (int i = 0; i < 50; i++) {
        if (g_term_requested) break;
        int st = 0;
        pid_t w = waitpid(g_child_pid, &st, WNOHANG);
        if (w == g_child_pid || (w < 0 && errno == ECHILD)) {
            clear_child_state();
            break;
        }
        if (is_port_open(http_port)) {
            ready = 1;
            break;
        }
        usleep(100000);
    }

    if (!ready) {
        stop_child();
        char rerr[220];
        (void)restore_dns_if_needed(rerr, sizeof(rerr));
        (void)reply_err(fd, "xray failed to open local port");
        return 0;
    }

    char ok_line[64];
    int on = snprintf(ok_line, sizeof(ok_line), "OK %d\n", (int)g_child_pid);
    if (on > 0) (void)write_all(fd, ok_line, (size_t)on);
    return 0;
}

static void handle_client(int fd) {
    int one = 1;
    (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
    struct timeval rcv_tv = { .tv_sec = 10, .tv_usec = 0 };
    struct timeval snd_tv = { .tv_sec = 5, .tv_usec = 0 };
    (void)setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &rcv_tv, sizeof(rcv_tv));
    (void)setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &snd_tv, sizeof(snd_tv));

    char buf[MAX_HEADER_LEN + 2];
    size_t used = 0;
    while (1) {
        char *nl = (used > 0) ? memchr(buf, '\n', used) : NULL;
        if (!nl) {
            if (used >= MAX_HEADER_LEN) {
                (void)reply_err(fd, "header too long");
                return;
            }
            if (read_more(fd, buf, MAX_HEADER_LEN + 1, &used) <= 0) return;
            continue;
        }
        size_t line_len = (size_t)(nl - buf);
        char line[MAX_HEADER_LEN + 1];
        memcpy(line, buf, line_len);
        line[line_len] = '\0';
        size_t rest = used - (line_len + 1);
        if (rest > 0) memmove(buf, nl + 1, rest);
        used = rest;

        if (strcmp(line, "VER") == 0) {
            char ver[32];
            int vn = snprintf(ver, sizeof(ver), "VER %d\n", SINO_VPND_VERSION);
            if (vn > 0) (void)write_all(fd, ver, (size_t)vn);
        } else if (strcmp(line, "STATUS") == 0) {
            handle_status(fd);
        } else if (strcmp(line, "STOP") == 0) {
            handle_stop(fd);
        } else if (strcmp(line, "LOG") == 0) {
            handle_log(fd);
        } else if (strncmp(line, "START ", 6) == 0) {
            if (handle_start(fd, line, buf, &used, sizeof(buf)) != 0) return;
        } else {
            (void)reply_err(fd, "unknown");
        }
    }
}

static void on_signal(int sig) {
    int saved = errno;
    if (sig == SIGCHLD) {
        g_chld_pending = 1;
    } else {
        g_term_requested = 1;
    }
    if (g_sig_pipe[1] >= 0) {
        unsigned char b = 1;
        ssize_t n = write(g_sig_pipe[1], &b, 1);
        (void)n;
    }
    errno = saved;
}

static void install_signal_handlers(void) {
    (void)signal(SIGPIPE, SIG_IGN);
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = on_signal;
    sigemptyset(&sa.sa_mask);
    sa.sa_flags = 0;
    (void)sigaction(SIGTERM, &sa, NULL);
    (void)sigaction(SIGINT, &sa, NULL);
    (void)sigaction(SIGCHLD, &sa, NULL);
}

static void drain_sig_pipe(void) {
    if (g_sig_pipe[0] < 0) return;
    unsigned char buf[64];
    while (read(g_sig_pipe[0], buf, sizeof(buf)) > 0) {}
}

static const char *kPlistBody =
    "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
    "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
    "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
    "<plist version=\"1.0\"><dict>\n"
    "<key>Label</key><string>" LABEL "</string>\n"
    "<key>ProgramArguments</key><array><string>" DEST "</string></array>\n"
    "<key>RunAtLoad</key><true/>\n"
    "<key>KeepAlive</key><true/>\n"
    "<key>ExitTimeOut</key><integer>10</integer>\n"
    "</dict></plist>\n";

static int run_launchctl(char *const argv[]) {
    char out_buf[512];
    char err_buf[512];
    return run_cmd_capture(argv, kCleanEnv, out_buf, sizeof(out_buf), err_buf, sizeof(err_buf));
}

static int do_sync_core(const char *src_bin_dir) {
    if (geteuid() != 0) {
        fprintf(stderr, "root required\n");
        return 1;
    }
    return copy_core_assets(src_bin_dir) == 0 ? 0 : 1;
}

static int do_install(const char *argv0, const char *src_bin_dir) {
    if (geteuid() != 0) {
        fprintf(stderr, "root required\n");
        return 1;
    }
    if (copy_core_assets(src_bin_dir) != 0) return 1;

    char self_path[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(getpid(), self_path, sizeof(self_path)) <= 0) {
        if (!argv0) {
            fprintf(stderr, "cannot resolve helper path\n");
            return 1;
        }
        strncpy(self_path, argv0, sizeof(self_path) - 1);
        self_path[sizeof(self_path) - 1] = '\0';
    }

    char *bootout[] = { LAUNCHCTL_BIN, "bootout", "system/" LABEL, NULL };
    (void)run_launchctl(bootout);
    (void)unlink(SOCK);

    if (ensure_root_dir("/Library/PrivilegedHelperTools", 0755) != 0) {
        fprintf(stderr, "failed to prepare /Library/PrivilegedHelperTools\n");
        return 1;
    }
    int self_fd = open(self_path, O_RDONLY | O_NOFOLLOW);
    if (self_fd < 0) {
        perror("open self");
        return 1;
    }
    int copied = copy_fd_atomic(self_fd, DEST, 0755, 1);
    close(self_fd);
    if (copied != 0) {
        fprintf(stderr, "failed to install %s\n", DEST);
        return 1;
    }
    if (write_file_atomic(PLIST, PLIST ".tmp", kPlistBody, strlen(kPlistBody), 0644) != 0) {
        fprintf(stderr, "failed to write %s\n", PLIST);
        return 1;
    }

    char *boot[] = { LAUNCHCTL_BIN, "bootstrap", "system", PLIST, NULL };
    if (run_launchctl(boot) != 0) {
        char *load[] = { LAUNCHCTL_BIN, "load", "-w", PLIST, NULL };
        if (run_launchctl(load) != 0) {
            fprintf(stderr, "launchctl bootstrap/load failed\n");
            return 1;
        }
    }
    for (int i = 0; i < 60; i++) {
        if (access(SOCK, F_OK) == 0) return 0;
        usleep(50000);
    }
    fprintf(stderr, "socket did not appear\n");
    return 1;
}

static int do_uninstall(void) {
    if (geteuid() != 0) {
        fprintf(stderr, "root required\n");
        return 1;
    }
    char *bootout[] = { LAUNCHCTL_BIN, "bootout", "system/" LABEL, NULL };
    (void)run_launchctl(bootout);
    for (int i = 0; i < 60; i++) {
        if (access(SOCK, F_OK) != 0) break;
        usleep(50000);
    }
    char err[220];
    int dns_rc = restore_dns_if_needed(err, sizeof(err));
    (void)unlink(PLIST);
    (void)unlink(DEST);
    (void)unlink(SOCK);
    (void)unlink(XRAY_BIN);
    (void)unlink(GEOIP_PATH);
    (void)unlink(GEOSITE_PATH);
    (void)unlink(CONFIG_PATH);
    (void)unlink(CONFIG_TMP);
    (void)unlink(DNS_BACKUP_TMP);
    (void)unlink(XRAY_LOG_PATH);
    (void)rmdir(BIN_DIR);
    if (dns_rc != 0) {
        fprintf(stderr, "DNS restore failed; keeping %s: %s\n", DNS_BACKUP_PATH, err);
        return 1;
    }
    (void)rmdir(RUNTIME_DIR);
    return 0;
}

int main(int argc, char **argv) {
    if (argc >= 2 && strcmp(argv[1], "--install") == 0) {
        if (argc < 3) {
            fprintf(stderr, "usage: %s --install <src_bin_dir>\n", argv[0]);
            return 1;
        }
        return do_install(argv[0], argv[2]);
    }
    if (argc >= 2 && strcmp(argv[1], "--sync-core") == 0) {
        if (argc < 3) {
            fprintf(stderr, "usage: %s --sync-core <src_bin_dir>\n", argv[0]);
            return 1;
        }
        return do_sync_core(argv[2]);
    }
    if (argc >= 2 && strcmp(argv[1], "--uninstall") == 0) {
        return do_uninstall();
    }

    if (ensure_runtime_dirs() != 0) {
        fprintf(stderr, "sino-vpnd: failed to prepare runtime dir\n");
        return 1;
    }
    char startup_err[220];
    if (restore_dns_if_needed(startup_err, sizeof(startup_err)) != 0) {
        fprintf(stderr, "sino-vpnd: startup DNS recovery deferred: %s\n", startup_err);
    }

    if (pipe(g_sig_pipe) != 0) return 1;
    (void)fcntl(g_sig_pipe[0], F_SETFL, O_NONBLOCK);
    (void)fcntl(g_sig_pipe[1], F_SETFL, O_NONBLOCK);
    install_signal_handlers();

    (void)unlink(SOCK);
    g_listen = socket(AF_UNIX, SOCK_STREAM, 0);
    if (g_listen < 0) return 1;
    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    strncpy(addr.sun_path, SOCK, sizeof(addr.sun_path) - 1);
    if (bind(g_listen, (struct sockaddr *)&addr, sizeof(addr)) != 0) return 1;
    if (chmod(SOCK, 0666) != 0) return 1;
    if (listen(g_listen, 4) != 0) return 1;

    while (!g_term_requested) {
        if (g_chld_pending) {
            g_chld_pending = 0;
            reap_child_if_exited(1);
        }
        struct pollfd pfds[2] = {
            { .fd = g_sig_pipe[0], .events = POLLIN, .revents = 0 },
            { .fd = g_listen, .events = POLLIN, .revents = 0 }
        };
        int pr = poll(pfds, 2, -1);
        if (pr < 0) {
            if (errno == EINTR) continue;
            break;
        }
        if (pfds[0].revents & POLLIN) {
            drain_sig_pipe();
            if (g_chld_pending) {
                g_chld_pending = 0;
                reap_child_if_exited(1);
            }
            if (g_term_requested) break;
        }
        if (pfds[1].revents & POLLIN) {
            int fd = accept(g_listen, NULL, NULL);
            if (fd < 0) continue;
            if (!peer_ok(fd)) {
                close(fd);
                continue;
            }
            handle_client(fd);
            close(fd);
        }
    }

    stop_child();
    char exit_err[220];
    if (restore_dns_if_needed(exit_err, sizeof(exit_err)) != 0) {
        fprintf(stderr, "sino-vpnd: exit DNS restore failed: %s\n", exit_err);
    }
    if (g_listen >= 0) close(g_listen);
    (void)unlink(SOCK);
    if (g_sig_pipe[0] >= 0) close(g_sig_pipe[0]);
    if (g_sig_pipe[1] >= 0) close(g_sig_pipe[1]);
    return 0;
}

#endif /* !VPND_TESTING */
