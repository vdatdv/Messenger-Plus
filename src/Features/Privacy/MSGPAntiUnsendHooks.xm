// Experimental local text retention for Messenger 582.0.0.
// The exact original SQL and exported SQLite symbol were observed in the
// supplied LightSpeedEngine binary. The meaning of reason 1 is inferred,
// not a documented API. Never intercept generic attachment DELETE queries.
#import "MSGPlus.h"
#import "MSGPPrefs.h"
#import "MSGPTrace.h"
#import <substrate.h>
#import <dlfcn.h>
#import <string.h>
#import <sqlite3.h>

static const char kOriginal[] = "UPDATE client_messages SET is_hidden = 1, is_tombstoned = 1, message_expire_authoritative_ts_ms = NULL, message_delete_authoritative_ts_ms = CAST((julianday('now') - 2440587.5) * 86400000 AS LONG_INT) + CASE WHEN ? = 0 THEN 21600000 WHEN ? = 1 THEN 1209600000 WHEN ? = 3 THEN 1209600000 WHEN ? = 2 THEN 21600000 WHEN ? = 4 THEN 21600000 ELSE 21600000 END, text = NULL WHERE pk = ?";
static const char kReplacement[] = "UPDATE client_messages SET is_hidden = CASE WHEN (?1 = 1 AND COALESCE(message_ephemerality_type, 0) = 0 AND message_expire_authoritative_ts_ms IS NULL AND text IS NOT NULL AND length(text) > 0 AND is_hidden = 0 AND is_tombstoned = 0) THEN 0 ELSE 1 END, is_tombstoned = CASE WHEN (?1 = 1 AND COALESCE(message_ephemerality_type, 0) = 0 AND message_expire_authoritative_ts_ms IS NULL AND text IS NOT NULL AND length(text) > 0 AND is_hidden = 0 AND is_tombstoned = 0) THEN 0 ELSE 1 END, message_expire_authoritative_ts_ms = NULL, message_delete_authoritative_ts_ms = CAST((julianday('now') - 2440587.5) * 86400000 AS LONG_INT) + CASE WHEN ?1 = 0 THEN 21600000 WHEN ?2 = 1 THEN 1209600000 WHEN ?3 = 3 THEN 1209600000 WHEN ?4 = 2 THEN 21600000 WHEN ?5 = 4 THEN 21600000 ELSE 21600000 END, text = CASE WHEN (?1 = 1 AND COALESCE(message_ephemerality_type, 0) = 0 AND message_expire_authoritative_ts_ms IS NULL AND text IS NOT NULL AND length(text) > 0 AND is_hidden = 0 AND is_tombstoned = 0) THEN CASE WHEN instr(text, '[Deleted message]') > 0 THEN text ELSE text || char(10) || '[Deleted message]' END ELSE NULL END WHERE pk = ?6";
typedef int (*MSGPPrepareFn)(sqlite3 *, const char *, int, sqlite3_stmt **, const char **);
static MSGPPrepareFn MSGPOriginalPrepare = NULL;

static int MSGPPrepare(sqlite3 *db, const char *sql, int nByte,
                       sqlite3_stmt **stmt, const char **tail) {
    if (!sql || !stmt || nByte == 0) {
        return MSGPOriginalPrepare(db, sql, nByte, stmt, tail);
    }
    size_t len = nByte < 0 ? strlen(sql) : strnlen(sql, (size_t)nByte);
    if (len != sizeof(kOriginal) - 1 || memcmp(sql, kOriginal, len) != 0) {
        return MSGPOriginalPrepare(db, sql, nByte, stmt, tail);
    }
    // Numbered placeholders preserve the six original bind slots.
    int rc = MSGPOriginalPrepare(db, kReplacement, -1, stmt, NULL);
    if (rc != SQLITE_OK && !*stmt) {
        return MSGPOriginalPrepare(db, sql, nByte, stmt, tail);
    }
    if (tail) *tail = sql + len;
    return rc;
}

void MSGPInitAntiUnsendHooks(void) {
    // Prepared statements can be cached: changes take effect on restart.
    static BOOL enabledAtLaunch;
    static dispatch_once_t prefsOnce;
    dispatch_once(&prefsOnce, ^{
        enabledAtLaunch = MSGPEnabled(MSGPKeyAntiUnsend);
    });
    if (!enabledAtLaunch) return;
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    if (![version isEqualToString:@"582.0.0"]) return;
    void *target = dlsym(RTLD_DEFAULT, "sqlite3_prepare_v2");
    Dl_info info = {};
    if (!target || !dladdr(target, &info) || !info.dli_fname ||
        !strstr(info.dli_fname, "/LightSpeedEngine.framework/LightSpeedEngine")) return;
    MSGP_ONCE(gAntiUnsend) {
        MSHookFunction(target, (void *)MSGPPrepare, (void **)&MSGPOriginalPrepare);
        MSGPDiag(@"unsend", @"experimental local text retention hook installed");
    }
}
