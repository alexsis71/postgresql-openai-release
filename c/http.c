/*-------------------------------------------------------------------------
 * ai_fdw HTTP transport: a single controlled libcurl egress path.
 *
 * pgsql-http 1.7.2 force-enables CURLOPT_FOLLOWLOCATION for non-HEAD methods
 * and allows up to five redirects, so a 3xx could reach the Location target
 * before control returns to SQL. This path disables redirects explicitly
 * (CURLOPT_FOLLOWLOCATION=0, CURLOPT_MAXREDIRS=0) and returns the ORIGINAL
 * 3xx status to the caller, which classifies it as a refusal. Exactly one
 * request is made to the requested URL; none to any redirect target.
 *
 * The function returns (status, content). Connection/timeout failures raise
 * SQLSTATE 08006. Response body is capped at p_max_response_bytes.
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include "access/htup_details.h"
#include "fmgr.h"
#include "funcapi.h"
#include "miscadmin.h"
#include "utils/builtins.h"
#include "utils/memutils.h"
#include "lib/stringinfo.h"

#include <curl/curl.h>

/* PG_MODULE_MAGIC lives in ai_fdw.c; both objects link into one ai_fdw.so. */

typedef struct CurlBuffer
{
	StringInfoData data;
	int64		limit;
	bool		overflow;
} CurlBuffer;

static size_t
write_cb(char *ptr, size_t size, size_t nmemb, void *userdata)
{
	CurlBuffer *buf = (CurlBuffer *) userdata;
	size_t		total = size * nmemb;

	if (buf->overflow)
		return 0;
	if (buf->data.len + (int64) total > buf->limit)
	{
		buf->overflow = true;
		return 0;
	}
	appendBinaryStringInfo(&buf->data, ptr, (int) total);
	return total;
}

/* Abort the transfer promptly on PostgreSQL cancel / statement_timeout so the
 * backend does not block inside libcurl until the curl timeout expires. */
static int
xfer_cb(void *clientp, curl_off_t dltotal, curl_off_t dlnow,
		curl_off_t ultotal, curl_off_t ulnow)
{
	if (QueryCancelPending || ProcDiePending)
		return 1;
	return 0;
}

/* setopt that must succeed; a failed security-critical option aborts. */
static void
setopt_checked(CURL *curl, CURLoption opt, long value, const char *name)
{
	CURLcode	rc = curl_easy_setopt(curl, opt, value);

	if (rc != CURLE_OK)
		ereport(ERROR,
				(errcode(ERRCODE_EXTERNAL_ROUTINE_EXCEPTION),
				 errmsg("ai_fdw: cannot set %s: %s", name, curl_easy_strerror(rc))));
}

PG_FUNCTION_INFO_V1(ai_fdw_http);
Datum
ai_fdw_http(PG_FUNCTION_ARGS)
{
	text	   *method_t = PG_GETARG_TEXT_PP(0);
	text	   *url_t = PG_GETARG_TEXT_PP(1);
	char	   *key = PG_ARGISNULL(2) ? NULL : text_to_cstring(PG_GETARG_TEXT_PP(2));
	char	   *body = PG_ARGISNULL(3) ? NULL : text_to_cstring(PG_GETARG_TEXT_PP(3));
	char	   *content_type = PG_ARGISNULL(4) ? NULL : text_to_cstring(PG_GETARG_TEXT_PP(4));
	int			connect_timeout_ms = PG_GETARG_INT32(5);
	int			timeout_ms = PG_GETARG_INT32(6);
	int64		max_response_bytes = PG_GETARG_INT64(7);
	char	   *method = text_to_cstring(method_t);
	char	   *url = text_to_cstring(url_t);
	CURL	   *curl;
	CURLcode	rc;
	struct curl_slist *headers = NULL;
	CurlBuffer	buf;
	long		status = 0;
	char	   *auth_header = NULL;
	char	   *ct_header = NULL;
	TupleDesc	tupdesc;
	Datum		values[2];
	bool		nulls[2] = {false, false};
	HeapTuple	tuple;

	/* Only http(s) egress is permitted; the URL comes from the server base_url. */
	if (strncmp(url, "http://", 7) != 0 && strncmp(url, "https://", 8) != 0)
		ereport(ERROR,
				(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
				 errmsg("ai_fdw: only http(s) URLs are allowed")));

	curl_global_init(CURL_GLOBAL_DEFAULT);
	curl = curl_easy_init();
	if (!curl)
		ereport(ERROR,
				(errcode(ERRCODE_EXTERNAL_ROUTINE_EXCEPTION),
				 errmsg("ai_fdw: curl_easy_init failed")));

	initStringInfo(&buf.data);
	buf.limit = max_response_bytes;
	buf.overflow = false;

	if (curl_easy_setopt(curl, CURLOPT_URL, url) != CURLE_OK)
		ereport(ERROR,
				(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
				 errmsg("ai_fdw: invalid request URL")));
	setopt_checked(curl, CURLOPT_FOLLOWLOCATION, 0L, "CURLOPT_FOLLOWLOCATION");
	setopt_checked(curl, CURLOPT_MAXREDIRS, 0L, "CURLOPT_MAXREDIRS");
	setopt_checked(curl, CURLOPT_CONNECTTIMEOUT_MS, (long) connect_timeout_ms, "CURLOPT_CONNECTTIMEOUT_MS");
	setopt_checked(curl, CURLOPT_TIMEOUT_MS, (long) timeout_ms, "CURLOPT_TIMEOUT_MS");
	setopt_checked(curl, CURLOPT_SSL_VERIFYHOST, 2L, "CURLOPT_SSL_VERIFYHOST");
	setopt_checked(curl, CURLOPT_SSL_VERIFYPEER, 1L, "CURLOPT_SSL_VERIFYPEER");
	setopt_checked(curl, CURLOPT_NOSIGNAL, 1L, "CURLOPT_NOSIGNAL");
	setopt_checked(curl, CURLOPT_NOPROGRESS, 0L, "CURLOPT_NOPROGRESS");
	curl_easy_setopt(curl, CURLOPT_XFERINFOFUNCTION, xfer_cb);
	curl_easy_setopt(curl, CURLOPT_PROXY, "");
	curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, write_cb);
	curl_easy_setopt(curl, CURLOPT_WRITEDATA, &buf);
	curl_easy_setopt(curl, CURLOPT_USERAGENT, "ai_fdw/0.2");

	if (strcmp(method, "POST") == 0)
	{
		curl_easy_setopt(curl, CURLOPT_POST, 1L);
		curl_easy_setopt(curl, CURLOPT_POSTFIELDS, body ? body : "");
		curl_easy_setopt(curl, CURLOPT_POSTFIELDSIZE, body ? (long) strlen(body) : 0L);
	}
	else if (strcmp(method, "HEAD") == 0)
		curl_easy_setopt(curl, CURLOPT_NOBODY, 1L);
	else
		curl_easy_setopt(curl, CURLOPT_HTTPGET, 1L);

	if (key && key[0])
	{
		auth_header = psprintf("Authorization: Bearer %s", key);
		headers = curl_slist_append(headers, auth_header);
	}
	if (content_type && content_type[0])
	{
		ct_header = psprintf("Content-Type: %s", content_type);
		headers = curl_slist_append(headers, ct_header);
	}
	if (headers)
		curl_easy_setopt(curl, CURLOPT_HTTPHEADER, headers);

	rc = curl_easy_perform(curl);
	if (rc == CURLE_OK)
		curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &status);

	if (headers)
		curl_slist_free_all(headers);
	curl_easy_cleanup(curl);
	if (auth_header)
		pfree(auth_header);
	if (ct_header)
		pfree(ct_header);

	if (rc == CURLE_ABORTED_BY_CALLBACK)
		CHECK_FOR_INTERRUPTS();		/* raises query_canceled / proc die */
	if (rc != CURLE_OK)
	{
		pfree(buf.data.data);
		ereport(ERROR,
				(errcode(ERRCODE_CONNECTION_FAILURE),
				 errmsg("ai_fdw: transport connection failed (%s)", curl_easy_strerror(rc))));
	}
	if (buf.overflow)
	{
		pfree(buf.data.data);
		ereport(ERROR,
				(errcode(ERRCODE_PROGRAM_LIMIT_EXCEEDED),
				 errmsg("ai_fdw: response exceeds max_response_bytes (%lld)",
						(long long) max_response_bytes)));
	}

	if (get_call_result_type(fcinfo, NULL, &tupdesc) != TYPEFUNC_COMPOSITE)
		ereport(ERROR,
				(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
				 errmsg("ai_fdw: function returning record called in context that cannot accept type record")));
	tupdesc = BlessTupleDesc(tupdesc);

	values[0] = Int32GetDatum((int32) status);
	values[1] = CStringGetTextDatum(buf.data.data);
	tuple = heap_form_tuple(tupdesc, values, nulls);
	pfree(buf.data.data);
	PG_RETURN_DATUM(HeapTupleGetDatum(tuple));
}
