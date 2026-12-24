#ifndef DELIGHT_MAIL_CURL_H
#define DELIGHT_MAIL_CURL_H

#include <stddef.h>
#include <stdbool.h>

typedef enum {
    MailSMTPAccepted,
    MailSMTPAuthentication,
    MailSMTPRefused,
    MailSMTPOffline,
    MailSMTPUncertain
} MailSMTPResult;

MailSMTPResult MailClassifySubmission(long response, bool complete, bool loginDenied, size_t bytesRead);

MailSMTPResult MailSubmitICloud(const char *username, const char *password, const char *sender,
    const char *recipients, const void *message, size_t size);

bool MailImageAllowsHost(const char *host);

typedef bool (^MailImageReceiver)(const unsigned char *bytes, size_t size);
long MailFetchImage(const char *url, size_t limit, long timeoutMS, MailImageReceiver receive);

#endif
