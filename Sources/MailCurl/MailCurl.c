#include "MailCurl.h"
#include <curl/curl.h>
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
