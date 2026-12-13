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

#endif
