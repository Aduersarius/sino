#define VPND_TESTING 1
#include "../Sources/vpnd.c"
#include <stdio.h>
#include <string.h>

static int g_failures = 0;

static void check(int cond, const char *label) {
    if (!cond) {
        fprintf(stderr, "FAIL: %s\n", label);
        g_failures++;
    }
}

int main(void) {
    /* Service allowlist */
    check(vpnd_is_valid_service("Wi-Fi") == 1, "service Wi-Fi");
    check(vpnd_is_valid_service("Thunderbolt Bridge") == 1, "service Thunderbolt Bridge");
    check(vpnd_is_valid_service("USB Ethernet (1)") == 1, "service parens");
    check(vpnd_is_valid_service("-setdnsservers") == 0, "service leading dash");
    check(vpnd_is_valid_service("") == 0, "service empty");
    check(vpnd_is_valid_service("   ") == 0, "service whitespace only");
    check(vpnd_is_valid_service("Wi-Fi;id") == 0, "service semicolon");
    check(vpnd_is_valid_service("Wi-Fi\"bad") == 0, "service quote");
    check(vpnd_is_valid_service("Wi-Fi\n") == 0, "service newline");
    check(vpnd_is_valid_service("USB 10/100/1000 LAN") == 0, "service slash rejected");
    char long_svc[70];
    memset(long_svc, 'a', 65);
    long_svc[65] = '\0';
    check(vpnd_is_valid_service(long_svc) == 0, "service >64 chars");

    /* Interface allowlist */
    check(vpnd_is_valid_iface("en0") == 1, "iface en0");
    check(vpnd_is_valid_iface("bridge_0") == 1, "iface bridge_0");
    check(vpnd_is_valid_iface("") == 0, "iface empty");
    check(vpnd_is_valid_iface("en0;rm") == 0, "iface semicolon");
    check(vpnd_is_valid_iface("en-0") == 0, "iface dash");
    check(vpnd_is_valid_iface("0123456789abcdef") == 0, "iface >15 chars");

    /* START header parser */
    char iface[MAX_IFACE_LEN + 1];
    char service[MAX_SERVICE_LEN + 1];
    int port = 0;
    size_t cfg_len = 0;

    check(vpnd_parse_start_header("START en0 20809 1234 Thunderbolt Bridge", iface, sizeof(iface), &port, &cfg_len, service, sizeof(service)) == 0, "start valid spaces");
    check(strcmp(iface, "en0") == 0 && port == 20809 && cfg_len == 1234 && strcmp(service, "Thunderbolt Bridge") == 0, "start fields parsed");

    check(vpnd_parse_start_header("START en0 20809 262144 Wi-Fi", iface, sizeof(iface), &port, &cfg_len, service, sizeof(service)) == 0, "start max len 256KB");
    check(vpnd_parse_start_header("START en0 20809 262145 Wi-Fi", iface, sizeof(iface), &port, &cfg_len, service, sizeof(service)) == -1, "start >256KB rejected");
    check(vpnd_parse_start_header("START en0 20809 0 Wi-Fi", iface, sizeof(iface), &port, &cfg_len, service, sizeof(service)) == -1, "start 0 len rejected");
    check(vpnd_parse_start_header("START en0 80 100 Wi-Fi", iface, sizeof(iface), &port, &cfg_len, service, sizeof(service)) == -1, "start port <1024 rejected");
    check(vpnd_parse_start_header("START en0 65536 100 Wi-Fi", iface, sizeof(iface), &port, &cfg_len, service, sizeof(service)) == -1, "start port >65535 rejected");
    check(vpnd_parse_start_header("START en0 +20809 100 Wi-Fi", iface, sizeof(iface), &port, &cfg_len, service, sizeof(service)) == -1, "start signed port rejected");
    check(vpnd_parse_start_header("START en0 20809 100 -bad", iface, sizeof(iface), &port, &cfg_len, service, sizeof(service)) == -1, "start dash service rejected");
    check(vpnd_parse_start_header("START en0  20809 100 Wi-Fi", iface, sizeof(iface), &port, &cfg_len, service, sizeof(service)) == -1, "start double space rejected");
    check(vpnd_parse_start_header("START en0 20809 100 Wi-Fi\r", iface, sizeof(iface), &port, &cfg_len, service, sizeof(service)) == -1, "start CR rejected");

    /* IP validation (non-loopback) */
    check(vpnd_is_valid_ip_nonloopback("192.0.2.53") == 1, "ip rfc5737 v4");
    check(vpnd_is_valid_ip_nonloopback("2001:db8::53") == 1, "ip rfc3849 v6");
    check(vpnd_is_valid_ip_nonloopback("127.0.0.1") == 0, "ip 127.0.0.1 rejected");
    check(vpnd_is_valid_ip_nonloopback("127.0.0.53") == 0, "ip 127.0.0.53 rejected");
    check(vpnd_is_valid_ip_nonloopback("0.0.0.0") == 0, "ip 0.0.0.0 rejected");
    check(vpnd_is_valid_ip_nonloopback("::1") == 0, "ip ::1 rejected");
    check(vpnd_is_valid_ip_nonloopback("::") == 0, "ip :: rejected");
    check(vpnd_is_valid_ip_nonloopback("::ffff:127.0.0.1") == 0, "ip v4-mapped loopback rejected");
    check(vpnd_is_valid_ip_nonloopback("localhost") == 0, "ip localhost rejected");

    /* networksetup -getdnsservers parser */
    int is_empty = 0;
    int count = 0;
    char servers[MAX_DNS_SERVERS][MAX_IP_LEN];

    check(vpnd_parse_dns_output("There aren't any DNS Servers set on Wi-Fi.\n", &is_empty, servers, &count) == 0 && is_empty == 1 && count == 0, "dns empty output");
    check(vpnd_parse_dns_output("192.0.2.53\n2001:db8::53\n", &is_empty, servers, &count) == 0 && is_empty == 0 && count == 2 && strcmp(servers[0], "192.0.2.53") == 0 && strcmp(servers[1], "2001:db8::53") == 0, "dns servers output");
    check(vpnd_parse_dns_output("127.0.0.1\n", &is_empty, servers, &count) == -1, "dns loopback rejected");
    check(vpnd_parse_dns_output("::1\n", &is_empty, servers, &count) == -1, "dns v6 loopback rejected");
    check(vpnd_parse_dns_output("Wi-Fi is not a recognized network service.\n", &is_empty, servers, &count) == -1, "dns error text rejected");
    check(vpnd_parse_dns_output("   \n\n", &is_empty, servers, &count) == -1, "dns blank rejected");

    /* dns-backup.json round-trip */
    VpnDnsBackup in, out;
    char json[512];
    memset(&in, 0, sizeof(in));
    strcpy(in.service, "Wi-Fi");
    in.is_empty = 1;
    in.count = 0;
    check(vpnd_format_dns_backup(json, sizeof(json), &in) > 0, "backup format empty");
    check(strcmp(json, "{\"service\":\"Wi-Fi\",\"mode\":\"empty\",\"servers\":[]}\n") == 0, "backup empty exact schema");
    check(vpnd_parse_dns_backup(json, &out) == 0 && out.is_empty == 1 && out.count == 0 && strcmp(out.service, "Wi-Fi") == 0, "backup parse empty");

    memset(&in, 0, sizeof(in));
    strcpy(in.service, "Thunderbolt Bridge");
    in.is_empty = 0;
    in.count = 2;
    strcpy(in.servers[0], "192.0.2.53");
    strcpy(in.servers[1], "198.51.100.53");
    check(vpnd_format_dns_backup(json, sizeof(json), &in) > 0, "backup format servers");
    check(vpnd_parse_dns_backup(json, &out) == 0 && out.is_empty == 0 && out.count == 2 && strcmp(out.servers[1], "198.51.100.53") == 0, "backup parse servers");

    check(vpnd_parse_dns_backup("{\"service\":\"Wi-Fi\",\"mode\":\"servers\",\"servers\":[\"127.0.0.1\"]}", &out) == -1, "backup loopback rejected");
    check(vpnd_parse_dns_backup("{\"service\":\"Wi-Fi\",\"mode\":\"empty\",\"servers\":[\"192.0.2.53\"]}", &out) == -1, "backup empty with servers rejected");
    check(vpnd_parse_dns_backup("{\"service\":\"Wi-Fi\",\"mode\":\"servers\",\"servers\":[]}", &out) == -1, "backup servers empty list rejected");
    check(vpnd_parse_dns_backup("{\"service\":\"Wi-Fi\",\"mode\":\"empty\",\"servers\":[],\"extra\":1}", &out) == -1, "backup extra key rejected");
    check(vpnd_parse_dns_backup("{\"service\":\"Wi-Fi\",\"mode\":\"empty\",\"servers\":[]} trailing", &out) == -1, "backup trailing garbage rejected");
    check(vpnd_parse_dns_backup("{\"service\":\"-bad\",\"mode\":\"empty\",\"servers\":[]}", &out) == -1, "backup bad service rejected");

    /* Error sanitization */
    char clean[64];
    vpnd_sanitize_error_line("  foo\r\n\tbar   baz  ", clean, sizeof(clean));
    check(strcmp(clean, "foo bar baz") == 0, "sanitize collapses control/ws");
    vpnd_last_nonempty_line("line1\n  line2 \r\n\n  \n", clean, sizeof(clean));
    check(strcmp(clean, "line2") == 0, "last nonempty line");

    if (g_failures == 0) {
        printf("vpnd helpers: all checks passed\n");
        return 0;
    }
    fprintf(stderr, "vpnd helpers: %d failure(s)\n", g_failures);
    return 1;
}
