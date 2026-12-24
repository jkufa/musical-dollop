#include "MailCurl.h"
#include <arpa/inet.h>
#include <curl/curl.h>
#include <ifaddrs.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

static pthread_once_t once = PTHREAD_ONCE_INIT;
static CURLcode initialized = CURLE_FAILED_INIT;

static void initialize(void) {
    initialized = curl_global_init(CURL_GLOBAL_DEFAULT);
}

typedef struct {
    const unsigned char *bytes;
    size_t size;
    size_t sent;
} Upload;

static size_t readBytes(char *dest, size_t size, size_t count, void *context) {
    Upload *upload = context;
    size_t length = upload->size - upload->sent;
    if (length > size * count) length = size * count;
    memcpy(dest, upload->bytes + upload->sent, length);
    upload->sent += length;
    return length;
}

static size_t discard(char *bytes, size_t size, size_t count, void *context) {
    (void)bytes;
    (void)context;
    return size * count;
}

MailSMTPResult MailClassifySubmission(long response, bool complete, bool loginDenied, size_t bytesRead) {
    if (complete && response >= 200 && response < 300) return MailSMTPAccepted;
    if (loginDenied || response == 535) return MailSMTPAuthentication;
    if (response >= 400 && response < 600) return MailSMTPRefused;
    return bytesRead ? MailSMTPUncertain : MailSMTPOffline;
}

MailSMTPResult MailSubmitICloud(const char *username, const char *password, const char *sender,
    const char *recipients, const void *message, size_t size) {
    if (!username || !sender || !password || !recipients || !message || !size ||
        strpbrk(username, "\r\n") || strpbrk(sender, "\r\n") || strchr(recipients, '\r')) return MailSMTPRefused;
    pthread_once(&once, initialize);
    if (initialized != CURLE_OK) return MailSMTPOffline;
    CURL *client = curl_easy_init();
    if (!client) return MailSMTPOffline;
    MailSMTPResult result = MailSMTPOffline;
    Upload upload = { message, size, 0 };
    struct curl_slist *addresses = NULL;
    char *list = strdup(recipients);
    if (!list) goto done;
    char *rest = list;
    char *address;
    while ((address = strsep(&rest, "\n"))) {
        if (!*address) goto done;
        struct curl_slist *updated = curl_slist_append(addresses, address);
        if (!updated) goto done;
        addresses = updated;
    }

#define SET(option, value) if (curl_easy_setopt(client, option, value) != CURLE_OK) goto done
    SET(CURLOPT_URL, "smtp://smtp.mail.me.com:587");
    SET(CURLOPT_PROXY, "");
    SET(CURLOPT_NOSIGNAL, 1L);
    SET(CURLOPT_CONNECTTIMEOUT, 15L);
    SET(CURLOPT_TIMEOUT, 45L);
    SET(CURLOPT_USE_SSL, (long)CURLUSESSL_ALL);
    SET(CURLOPT_SSLVERSION, (long)CURL_SSLVERSION_TLSv1_2);
    SET(CURLOPT_SSL_VERIFYPEER, 1L);
    SET(CURLOPT_SSL_VERIFYHOST, 2L);
    SET(CURLOPT_USERNAME, username);
    SET(CURLOPT_PASSWORD, password);
    SET(CURLOPT_MAIL_FROM, sender);
    SET(CURLOPT_MAIL_RCPT, addresses);
    SET(CURLOPT_UPLOAD, 1L);
    SET(CURLOPT_INFILESIZE_LARGE, (curl_off_t)size);
    SET(CURLOPT_READFUNCTION, readBytes);
    SET(CURLOPT_READDATA, &upload);
    SET(CURLOPT_WRITEFUNCTION, discard);
#undef SET

    CURLcode status = curl_easy_perform(client);
    long code = 0;
    curl_easy_getinfo(client, CURLINFO_RESPONSE_CODE, &code);
    result = MailClassifySubmission(code, status == CURLE_OK, status == CURLE_LOGIN_DENIED, upload.sent);

done:
    curl_easy_cleanup(client);
    curl_slist_free_all(addresses);
    free(list);
    return result;
}

static bool publicIPv4(struct in_addr address) {
    const unsigned char *ip = (const unsigned char *)&address.s_addr;
    switch (ip[0]) {
        case 0: case 10: case 127: return false;
        case 100: return ip[1] < 64 || ip[1] > 127;
        case 169: return ip[1] != 254;
        case 172: return ip[1] < 16 || ip[1] > 31;
        case 192:
            return ip[1] != 168 && !(ip[1] == 0 && (ip[2] == 0 || ip[2] == 2)) &&
                !(ip[1] == 88 && ip[2] == 99);
        case 198: return ip[1] != 18 && ip[1] != 19 && !(ip[1] == 51 && ip[2] == 100);
        case 203: return !(ip[1] == 0 && ip[2] == 113);
        default: return ip[0] < 224;
    }
}

static bool publicIPv6(const struct in6_addr *address) {
    const unsigned char *ip = address->s6_addr;
    if ((ip[0] & 0xe0) != 0x20) return false; // Global unicast only.
    if (ip[0] == 0x20 && ip[1] == 0x01 && ip[2] < 2) return false; // 2001::/23
    if (ip[0] == 0x20 && ip[1] == 0x02) return false; // 6to4
    if (ip[0] == 0x20 && ip[1] == 0x01 && ip[2] == 0x0d && ip[3] == 0xb8) return false;
    return !(ip[0] == 0x3f && ip[1] == 0xff && ip[2] < 0x10);
}

bool MailImageAllowsHost(const char *host) {
    if (!host || !*host) return false;
    struct in_addr v4;
    struct in6_addr v6;
    if (inet_aton(host, &v4)) return publicIPv4(v4);
    if (strchr(host, ':')) return inet_pton(AF_INET6, host, &v6) == 1 && publicIPv6(&v6);
    return strchr(host, '.') != NULL;
}

typedef struct {
    MailImageReceiver receive;
    size_t remaining;
} ImageTransfer;

static bool localAddress(const struct sockaddr *destination) {
    struct ifaddrs *interfaces;
    if (getifaddrs(&interfaces) != 0) return true;
    bool local = false;
    for (const struct ifaddrs *item = interfaces; item && !local; item = item->ifa_next) {
        const struct sockaddr *address = item->ifa_addr;
        if (!address || address->sa_family != destination->sa_family) continue;
        if (address->sa_family == AF_INET) {
            local = ((const struct sockaddr_in *)address)->sin_addr.s_addr ==
                ((const struct sockaddr_in *)destination)->sin_addr.s_addr;
        } else {
            local = IN6_ARE_ADDR_EQUAL(&((const struct sockaddr_in6 *)address)->sin6_addr,
                &((const struct sockaddr_in6 *)destination)->sin6_addr);
        }
    }
    freeifaddrs(interfaces);
    return local;
}

static curl_socket_t imageSocket(void *context, curlsocktype purpose, struct curl_sockaddr *destination) {
    ImageTransfer *transfer = context;
    if (purpose != CURLSOCKTYPE_IPCXN || destination->socktype != SOCK_STREAM ||
        destination->family != destination->addr.sa_family || !transfer->receive(NULL, 0)) return CURL_SOCKET_BAD;
    if (destination->family == AF_INET && destination->addrlen == sizeof(struct sockaddr_in)) {
        const struct sockaddr_in *peer = (const struct sockaddr_in *)&destination->addr;
        if (ntohs(peer->sin_port) != 443 || !publicIPv4(peer->sin_addr)) return CURL_SOCKET_BAD;
    } else if (destination->family == AF_INET6 && destination->addrlen == sizeof(struct sockaddr_in6)) {
        const struct sockaddr_in6 *peer = (const struct sockaddr_in6 *)&destination->addr;
        if (ntohs(peer->sin6_port) != 443 || peer->sin6_scope_id || !publicIPv6(&peer->sin6_addr))
            return CURL_SOCKET_BAD;
    } else {
        return CURL_SOCKET_BAD;
    }
    if (localAddress(&destination->addr)) return CURL_SOCKET_BAD;
    return socket(destination->family, destination->socktype, destination->protocol);
}

static size_t imageBytes(char *bytes, size_t size, size_t count, void *context) {
    ImageTransfer *transfer = context;
    if (!size || count > transfer->remaining / size) return 0;
    size_t length = size * count;
    if (!transfer->receive((const unsigned char *)bytes, length)) return 0;
    transfer->remaining -= length;
    return length;
}

static int imageProgress(void *context, curl_off_t total, curl_off_t received, curl_off_t upload, curl_off_t sent) {
    (void)total;
    (void)received;
    (void)upload;
    (void)sent;
    ImageTransfer *transfer = context;
    return !transfer->receive(NULL, 0);
}

long MailFetchImage(const char *url, size_t limit, long timeoutMS, MailImageReceiver receive) {
    if (!url || !limit || timeoutMS <= 0 || !receive || !receive(NULL, 0)) return 0;
    pthread_once(&once, initialize);
    if (initialized != CURLE_OK) return 0;
    CURL *client = curl_easy_init();
    if (!client) return 0;
    long code = 0;
    ImageTransfer transfer = { receive, limit };

#define SET(option, value) if (curl_easy_setopt(client, option, value) != CURLE_OK) goto done
    SET(CURLOPT_URL, url);
    SET(CURLOPT_PROTOCOLS_STR, "https");
    SET(CURLOPT_DISALLOW_USERNAME_IN_URL, 1L);
    SET(CURLOPT_PROXY, "");
    SET(CURLOPT_FOLLOWLOCATION, 0L);
    SET(CURLOPT_NOSIGNAL, 1L);
    SET(CURLOPT_CONNECTTIMEOUT_MS, 4000L);
    SET(CURLOPT_TIMEOUT_MS, timeoutMS);
    SET(CURLOPT_SSLVERSION, (long)CURL_SSLVERSION_TLSv1_2);
    SET(CURLOPT_SSL_VERIFYPEER, 1L);
    SET(CURLOPT_SSL_VERIFYHOST, 2L);
    SET(CURLOPT_OPENSOCKETFUNCTION, imageSocket);
    SET(CURLOPT_OPENSOCKETDATA, &transfer);
    SET(CURLOPT_MAXFILESIZE_LARGE, (curl_off_t)limit);
    SET(CURLOPT_WRITEFUNCTION, imageBytes);
    SET(CURLOPT_WRITEDATA, &transfer);
    SET(CURLOPT_NOPROGRESS, 0L);
    SET(CURLOPT_XFERINFOFUNCTION, imageProgress);
    SET(CURLOPT_XFERINFODATA, &transfer);
#undef SET

    if (curl_easy_perform(client) == CURLE_OK) curl_easy_getinfo(client, CURLINFO_RESPONSE_CODE, &code);

done:
    curl_easy_cleanup(client);
    return code;
}
