/* Ordinary installed static libcurl consumer. Only local file URLs are used. */
#include <stdio.h>
#include <string.h>
#include <curl/curl.h>

struct output {
    unsigned char data[32];
    size_t used;
};

static size_t receive(char *ptr, size_t size, size_t nmemb, void *userdata)
{
    struct output *out = userdata;
    size_t n;
    if (size != 0 && nmemb > (sizeof(out->data) - out->used) / size)
        return 0;
    n = size * nmemb;
    memcpy(out->data + out->used, ptr, n);
    out->used += n;
    return n;
}

int main(int argc, char **argv)
{
    static const unsigned char expected[] = {'M','I','N','I','X',0,0x80,0xff,'\n'};
    const curl_version_info_data *version;
    CURLU *url = NULL;
    CURL *easy = NULL;
    struct output out;
    int ok = 0;
    if (argc != 2 || argv[1][0] != '/')
        return 2;
    if (curl_global_init(CURL_GLOBAL_DEFAULT) != CURLE_OK)
        return 3;
    version = curl_version_info(CURLVERSION_NOW);
    if (version == NULL || strcmp(version->version, "8.24.0") != 0 ||
        (version->features & CURL_VERSION_SSL) ||
        !(version->features & CURL_VERSION_LIBZ) ||
        version->libz_version == NULL || strcmp(version->libz_version, "1.3.1") != 0)
        goto done;
    url = curl_url();
    easy = curl_easy_init();
    if (url == NULL || easy == NULL ||
        curl_url_set(url, CURLUPART_URL, "file:///", 0) != CURLUE_OK ||
        curl_url_set(url, CURLUPART_PATH, argv[1], CURLU_URLENCODE) != CURLUE_OK ||
        curl_easy_setopt(easy, CURLOPT_CURLU, url) != CURLE_OK ||
        curl_easy_setopt(easy, CURLOPT_PROTOCOLS_STR, "file") != CURLE_OK ||
        curl_easy_setopt(easy, CURLOPT_REDIR_PROTOCOLS_STR, "file") != CURLE_OK ||
        curl_easy_setopt(easy, CURLOPT_WRITEFUNCTION, receive) != CURLE_OK ||
        curl_easy_setopt(easy, CURLOPT_WRITEDATA, &out) != CURLE_OK)
        goto done;
    out.used = 0;
    if (curl_easy_perform(easy) != CURLE_OK || out.used != sizeof(expected) ||
        memcmp(out.data, expected, sizeof(expected)) != 0)
        goto done;
    out.used = 0;
    if (curl_easy_setopt(easy, CURLOPT_RANGE, "2-6") != CURLE_OK ||
        curl_easy_perform(easy) != CURLE_OK || out.used != 5 ||
        memcmp(out.data, expected + 2, 5) != 0)
        goto done;
    out.used = 0;
    if (curl_easy_setopt(easy, CURLOPT_RANGE, NULL) != CURLE_OK ||
        curl_easy_perform(easy) != CURLE_OK || out.used != sizeof(expected) ||
        memcmp(out.data, expected, sizeof(expected)) != 0)
        goto done;
    ok = 1;
done:
    if (easy != NULL)
        curl_easy_cleanup(easy);
    if (url != NULL)
        curl_url_cleanup(url);
    curl_global_cleanup();
    if (ok)
        puts("CURL_CORE_SDK_OK 8.24.0 local full/range/full, zlib 1.3.1, no TLS");
    else
        fputs("curl core SDK smoke failed\n", stderr);
    return ok ? 0 : 1;
}
