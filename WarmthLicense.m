// Copyright 2026 John Richard Molina
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or
// implied.
// See the License for the specific language governing permissions and
// limitations under the License.

#import "Warmth.h"
#import "WarmthInternal.h"
#import <Security/Security.h>
#import <stdlib.h>
#import <string.h>
#import <sys/stat.h>
#import <time.h>

extern const CFStringRef kSecAttrKeyTypeEd25519;
extern const SecKeyAlgorithm kSecKeyAlgorithmEdDSASignatureMessageCurve25519SHA512;

static id tokenLock(void) {
  static NSObject *lock = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    lock = [[NSObject alloc] init];
  });
  return lock;
}

static id identityLock(void) {
  static NSObject *lock = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    lock = [[NSObject alloc] init];
  });
  return lock;
}

static const uint8_t kRampPublicKey[32] = {
    0xbf, 0x67, 0x43, 0x9c, 0x59, 0xed, 0xb0, 0x66, 0x5b, 0xa3, 0xd8, 0x4b,
    0xed, 0xb8, 0x5f, 0xa1, 0xa9, 0x16, 0xf3, 0x36, 0x46, 0x68, 0xc4, 0x57,
    0xb1, 0xef, 0x9b, 0x61, 0xf3, 0x14, 0xa5, 0x5b};

#if defined(WARMTH_TEST_KEYS) || defined(WARMTH_UNIT_TESTS)
static uint8_t gTestRampKey[32];
static BOOL gUseTestRampKey = NO;

static void forgetVerifiedTokens(void);

void useRampPublicKeyForTests(const uint8_t *key) {
  forgetVerifiedTokens();
  @synchronized(tokenLock()) {
    if (key == NULL) {
      gUseTestRampKey = NO;
      return;
    }
    memcpy(gTestRampKey, key, sizeof(gTestRampKey));
    gUseTestRampKey = YES;
  }
}
#endif

#ifdef WARMTH_TEST_KEYS
// Test builds only (make warmth-testkey, used by server/prove.js): the
// public key comes from WARMTH_TEST_PUBLIC_KEY (64 hex digits), so the
// proof can sign with a throwaway key. Release builds never read it.
static void useTestKeyFromEnvironment(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    const char *hex = getenv("WARMTH_TEST_PUBLIC_KEY");
    if (hex == NULL || strlen(hex) != 64) {
      return;
    }
    uint8_t key[32];
    for (int i = 0; i < 32; i++) {
      unsigned byte = 0;
      if (sscanf(hex + i * 2, "%2x", &byte) != 1) {
        return;
      }
      key[i] = (uint8_t)byte;
    }
    useRampPublicKeyForTests(key);
  });
}
#endif

NSString *rampOffer(void) {
  return @"The ramp is a paid feature. Unlock it with warmth buy (or warmth license <code>).";
}

static NSString *licensePath(void) {
  return [warmthSupportDir() stringByAppendingPathComponent:@"license"];
}

static BOOL rampDayValid(NSString *day) {
  return warmthParseUTCDay(day, NULL);
}

static BOOL rampTodayUTCStart(time_t *out) {
  time_t now = (time_t)[NSDate date].timeIntervalSince1970;
  long long server = rampSavedServerTime();
  if (server > (long long)now) {
    now = (time_t)server;
  }
  struct tm utc;
  if (gmtime_r(&now, &utc) == NULL) {
    return NO;
  }
  int year = utc.tm_year + 1900;
  if (year < 0 || year > 9999) {
    return NO;
  }
  utc.tm_hour = 0;
  utc.tm_min = 0;
  utc.tm_sec = 0;
  if (out != NULL) {
    *out = timegm(&utc);
  }
  return YES;
}

// Today is the later of this Mac's clock and the newest server time the
// hourly refresh saved, so setting the clock back can't keep an expired
// license alive. A server time can only make today later, never earlier.
static NSString *rampToday(void) {
  time_t now = (time_t)[NSDate date].timeIntervalSince1970;
  long long server = rampSavedServerTime();
  if (server > (long long)now) {
    now = (time_t)server;
  }
  return warmthFormatUTCDay(now);
}

static BOOL rampDayCurrent(NSString *day) {
  time_t dayStart = 0;
  time_t todayStart = 0;
  return warmthParseUTCDay(day, &dayStart) && rampTodayUTCStart(&todayStart) && dayStart >= todayStart;
}

// Finding 6 / patch review N2: a token names the install it unlocks and
// its last day, "ramp:<install-id>:<YYYY-MM-DD>". The old unbound tokens,
// "ramp" and "ramp:<day>", were only ever test tokens and are refused.
NSString *rampPayloadDay(NSString *payload, NSString *installID) {
  if (![payload hasPrefix:@"ramp:"]) {
    return nil;
  }
  NSString *rest = [payload substringFromIndex:5];
  NSString *day = nil;
  if (rest.length != 47 || [rest characterAtIndex:36] != ':' || installID.length != 36) {
    return nil;
  }
  NSString *bound = [rest substringToIndex:36];
  day = [rest substringFromIndex:37];
  if (![bound isEqualToString:installID.lowercaseString] || !rampDayValid(day)) {
    return nil;
  }
  return day;
}

static NSString *existingInstallID(void);

static BOOL rampPayloadCurrent(NSData *payload) {
  NSString *text = [[NSString alloc] initWithData:payload
                                         encoding:NSUTF8StringEncoding];
  NSString *day = rampPayloadDay(text, existingInstallID());
  return day != nil && rampDayCurrent(day);
}

static const uint8_t *rampPublicKey(void) {
#ifdef WARMTH_TEST_KEYS
  useTestKeyFromEnvironment();
#endif
#if defined(WARMTH_TEST_KEYS) || defined(WARMTH_UNIT_TESTS)
  @synchronized(tokenLock()) {
    if (gUseTestRampKey) {
      return gTestRampKey;
    }
  }
#endif
  return kRampPublicKey;
}

// Tokens whose signature already checked out, so the ramp tick, the menu
// and the hourly refresh don't run Ed25519 on every call. Dates and the
// install binding are still checked each time. Any thread.
static NSMutableSet<NSString *> *gVerifiedTokens;

typedef struct {
  BOOL valid;
  dev_t dev;
  ino_t ino;
  mode_t mode;
  off_t size;
  time_t mtimeSec;
  long mtimeNsec;
  time_t ctimeSec;
  long ctimeNsec;
} CachedFile;

static NSString *gCachedLicenseText;
static CachedFile gCachedLicenseMeta;
static NSString *gCachedServerTimeText;
static CachedFile gCachedServerTimeMeta;
static NSString *gCachedTrialStartText;
static CachedFile gCachedTrialStartMeta;

static id fileCacheLock(void) {
  static NSObject *lock = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    lock = [[NSObject alloc] init];
  });
  return lock;
}

static void invalidateHotFileCache(void) {
  @synchronized(fileCacheLock()) {
    gCachedLicenseMeta.valid = NO;
    gCachedLicenseText = nil;
    gCachedServerTimeMeta.valid = NO;
    gCachedServerTimeText = nil;
    gCachedTrialStartMeta.valid = NO;
    gCachedTrialStartText = nil;
  }
}

static NSString *readCachedSupportFile(NSString *name, NSString * __strong *slot,
                                       CachedFile *meta) {
  NSString *path = [warmthSupportDir() stringByAppendingPathComponent:name];
  @synchronized(fileCacheLock()) {
    struct stat st;
    if (stat(path.fileSystemRepresentation, &st) != 0) {
      meta->valid = NO;
      *slot = nil;
      return nil;
    }
    if (meta->valid && meta->dev == st.st_dev && meta->ino == st.st_ino &&
        meta->mode == st.st_mode && meta->size == st.st_size &&
        meta->mtimeSec == st.st_mtimespec.tv_sec &&
        meta->mtimeNsec == st.st_mtimespec.tv_nsec &&
        meta->ctimeSec == st.st_ctimespec.tv_sec &&
        meta->ctimeNsec == st.st_ctimespec.tv_nsec) {
      return *slot;
    }
    NSString *text = [[NSString stringWithContentsOfFile:path
                                                encoding:NSUTF8StringEncoding
                                                   error:NULL]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (text == nil) {
      meta->valid = NO;
      *slot = nil;
      return nil;
    }
    meta->valid = YES;
    meta->dev = st.st_dev;
    meta->ino = st.st_ino;
    meta->mode = st.st_mode;
    meta->size = st.st_size;
    meta->mtimeSec = st.st_mtimespec.tv_sec;
    meta->mtimeNsec = st.st_mtimespec.tv_nsec;
    meta->ctimeSec = st.st_ctimespec.tv_sec;
    meta->ctimeNsec = st.st_ctimespec.tv_nsec;
    *slot = text;
    return text;
  }
}

#if defined(WARMTH_TEST_KEYS) || defined(WARMTH_UNIT_TESTS)
static void forgetVerifiedTokens(void) {
  @synchronized(tokenLock()) {
    gVerifiedTokens = nil;
  }
  invalidateHotFileCache();
}
#endif

static BOOL tokenVerifiedBefore(NSString *token) {
  @synchronized(tokenLock()) {
    return [gVerifiedTokens containsObject:token];
  }
}

static void rememberVerifiedToken(NSString *token) {
  @synchronized(tokenLock()) {
    if (gVerifiedTokens == nil || gVerifiedTokens.count > 16) {
      gVerifiedTokens = [NSMutableSet set];
    }
    [gVerifiedTokens addObject:[token copy]];
  }
}

// "<base64 payload>.<base64 signature>", split and decoded, or NO.
static BOOL splitToken(NSString *token, NSData **payload, NSData **signature) {
  if (token.length == 0) {
    return NO;
  }
  NSRange dot = [token rangeOfString:@"."];
  if (dot.location == NSNotFound || dot.location == 0 ||
      dot.location + 1 >= token.length ||
      [token rangeOfString:@"." options:0
                     range:NSMakeRange(dot.location + 1,
                                       token.length - dot.location - 1)]
              .location != NSNotFound) {
    return NO;
  }
  *payload = [[NSData alloc]
      initWithBase64EncodedString:[token substringToIndex:dot.location]
                          options:0];
  *signature = [[NSData alloc]
      initWithBase64EncodedString:[token substringFromIndex:dot.location + 1]
                          options:0];
  return (*payload).length > 0 && (*signature).length == 64;
}

// Ed25519 over payload with the license key, cached by token.
static BOOL signatureValid(NSString *token, NSData *payload, NSData *signature) {
  if (tokenVerifiedBefore(token)) {
    return YES;
  }
  NSData *keyData = [NSData dataWithBytes:rampPublicKey() length:32];
  NSDictionary *attrs = @{
    (__bridge id)kSecAttrKeyType : (__bridge id)kSecAttrKeyTypeEd25519,
    (__bridge id)kSecAttrKeyClass : (__bridge id)kSecAttrKeyClassPublic,
  };
  CFErrorRef error = NULL;
  SecKeyRef key = SecKeyCreateWithData((__bridge CFDataRef)keyData,
                                       (__bridge CFDictionaryRef)attrs, &error);
  if (key == NULL) {
    if (error != NULL) {
      CFRelease(error);
    }
    return NO;
  }
  BOOL ok = SecKeyVerifySignature(
      key, kSecKeyAlgorithmEdDSASignatureMessageCurve25519SHA512,
      (__bridge CFDataRef)payload, (__bridge CFDataRef)signature, &error);
  CFRelease(key);
  if (error != NULL) {
    CFRelease(error);
  }
  if (ok) {
    rememberVerifiedToken(token);
  }
  return ok;
}

BOOL rampLicenseAllows(NSString *token) {
  NSData *payload = nil;
  NSData *signature = nil;
  if (!splitToken(token, &payload, &signature)) {
    return NO;
  }
  if (!rampPayloadCurrent(payload)) {
    return NO;
  }
  return signatureValid(token, payload, signature);
}

static NSString *cachedLicenseText(void) {
  return readCachedSupportFile(@"license", &gCachedLicenseText, &gCachedLicenseMeta);
}

BOOL rampPaidLicensed(void) {
  return rampLicenseAllows(cachedLicenseText());
}

BOOL rampLicensed(void) {
  return rampPaidLicensed() || rampTrialActive();
}

BOOL installRampLicense(NSString *token) {
  NSString *trimmed = [token stringByTrimmingCharactersInSet:
                                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (!rampLicenseAllows(trimmed)) {
    return NO;
  }
  if (!warmthEnsureSupportDir()) {
    return NO;
  }
  if (!warmthWriteSupportFileAtomic(licensePath(), [trimmed stringByAppendingString:@"\n"])) {
    return NO;
  }
  invalidateHotFileCache();
  return YES;
}

static NSString *tokenPayload(NSString *token) {
  NSRange dot = [token rangeOfString:@"."];
  if (dot.location == NSNotFound || dot.location == 0) {
    return nil;
  }
  NSData *payload = [[NSData alloc]
      initWithBase64EncodedString:[token substringToIndex:dot.location]
                          options:0];
  if (payload == nil) {
    return nil;
  }
  return [[NSString alloc] initWithData:payload encoding:NSUTF8StringEncoding];
}

NSString *rampLicenseUntilToken(NSString *token) {
  NSString *trimmed = [token stringByTrimmingCharactersInSet:
                                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (!rampLicenseAllows(trimmed)) {
    return nil;
  }
  return rampPayloadDay(tokenPayload(trimmed), rampInstallID());
}

NSString *rampLicenseUntil(void) {
  return rampLicenseUntilToken(cachedLicenseText());
}

BOOL rampLicenseRenewingSoon(void) {
  NSString *until = rampLicenseUntil();
  time_t end = 0;
  time_t today = 0;
  if (until == nil || !warmthParseUTCDay(until, &end) || !warmthParseUTCDay(rampToday(), &today)) {
    return NO;
  }
  long long gap = (long long)end - (long long)today;
  return gap >= 0 && gap <= 14LL * 24 * 60 * 60;
}

BOOL rampLicenseNeedsRefresh(void) {
  if (rampLicenseRenewingSoon()) {
    return YES;
  }
  NSString *token = [cachedLicenseText()
      stringByTrimmingCharactersInSet:
          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  NSData *payloadData = nil;
  NSData *signature = nil;
  NSString *day = nil;
  if (token != nil && splitToken(token, &payloadData, &signature) &&
      signatureValid(token, payloadData, signature)) {
    NSString *payload = [[NSString alloc] initWithData:payloadData
                                              encoding:NSUTF8StringEncoding];
    day = payload != nil ? rampPayloadDay(payload, rampInstallID()) : nil;
  }
  if (day == nil) {
    if (rampTrialDaysLeft() > 0) {
      long long server = rampSavedServerTime();
      NSString *serverDay = server > 0 ? warmthFormatUTCDay((time_t)server) : nil;
      NSString *localDay = warmthFormatUTCDay((time_t)[NSDate date].timeIntervalSince1970);
      if (serverDay == nil || ![serverDay isEqualToString:localDay]) {
        return YES;
      }
    }
    return NO;
  }
  return !rampDayCurrent(day);
}

BOOL rampSaveNewerLicense(NSString *token) {
  NSString *trimmed = [token stringByTrimmingCharactersInSet:
                                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (!rampLicenseAllows(trimmed)) {
    return NO;
  }
  NSString *have = rampLicenseUntil();
  NSString *next = rampLicenseUntilToken(trimmed);
  if (have != nil && next != nil &&
      [next compare:have] == NSOrderedAscending) {
    return NO;
  }
  return installRampLicense(trimmed);
}

// The clock-rollback fix: the hourly refresh carries a server time signed
// with the license key, "warmth-time:<install-id>:<unix seconds>", in
// the same "<payload>.<signature>" form as a license. Bound to the install,
// so one Mac's time can't be replayed on another.
long long rampServerTimeFromToken(NSString *token, NSString *installID) {
  NSData *payload = nil;
  NSData *signature = nil;
  if (installID.length != 36 || !splitToken(token, &payload, &signature)) {
    return -1;
  }
  NSString *text = [[NSString alloc] initWithData:payload encoding:NSUTF8StringEncoding];
  NSString *prefix =
      [NSString stringWithFormat:@"warmth-time:%@:", installID.lowercaseString];
  if (![text hasPrefix:prefix]) {
    return -1;
  }
  NSString *digits = [text substringFromIndex:prefix.length];
  if (digits.length == 0 || digits.length > 12) {
    return -1;
  }
  long long seconds = 0;
  for (NSUInteger i = 0; i < digits.length; i++) {
    unichar c = [digits characterAtIndex:i];
    if (c < '0' || c > '9') {
      return -1;
    }
    seconds = seconds * 10 + (c - '0');
  }
  if (seconds > 253402300799LL) {
    return -1;
  }
  return signatureValid(token, payload, signature) ? seconds : -1;
}

// The saved server time, or -1 when the file is missing, garbled or fails
// verification; then expiry falls back to the local clock.
long long rampSavedServerTime(void) {
  NSString *text = readCachedSupportFile(@"server-time", &gCachedServerTimeText, &gCachedServerTimeMeta);
  if (text == nil) {
    return -1;
  }
  return rampServerTimeFromToken(text, existingInstallID());
}

// Saves a verified server time beside the license, only when it is newer
// than the one saved.
BOOL rampSaveServerTime(NSString *token) {
  NSString *trimmed = [token stringByTrimmingCharactersInSet:
                                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  long long next = rampServerTimeFromToken(trimmed, rampInstallID());
  if (next < 0 || next <= rampSavedServerTime() || !warmthEnsureSupportDir()) {
    return NO;
  }
  NSString *path = [warmthSupportDir() stringByAppendingPathComponent:@"server-time"];
  if (!warmthWriteSupportFileAtomic(path, [trimmed stringByAppendingString:@"\n"])) {
    return NO;
  }
  invalidateHotFileCache();
  return YES;
}

static const NSInteger kRampTrialDays = 14;
#if defined(WARMTH_TEST_KEYS) || defined(WARMTH_UNIT_TESTS)
static NSString *gTestTrialToday;

void useTrialTodayForTests(NSString *day) {
  @synchronized(tokenLock()) {
    gTestTrialToday = [day copy];
  }
}
#endif

static NSString *trialToday(void) {
#if defined(WARMTH_TEST_KEYS) || defined(WARMTH_UNIT_TESTS)
  @synchronized(tokenLock()) {
    if (gTestTrialToday != nil) {
      return gTestTrialToday;
    }
  }
#endif
  return rampToday();
}

static NSString *trialStartDay(void) {
  NSString *text = readCachedSupportFile(@"trial-start", &gCachedTrialStartText,
                                         &gCachedTrialStartMeta);
  return rampDayValid(text) ? text : nil;
}

BOOL rampStartTrialIfNeeded(void) {
  NSString *day = nil;
  @synchronized(identityLock()) {
    day = warmthReadOrCreateOnce(
        @"trial-start",
        ^BOOL(NSString *text) {
          return rampDayValid(text);
        },
        ^NSString *(void) {
          return trialToday();
        });
  }
  if (day != nil) {
    invalidateHotFileCache();
  }
  return day != nil;
}

BOOL rampTrialStarted(void) {
  return trialStartDay() != nil;
}

static int trialDaysLeftFromStart(NSString *startDay) {
  time_t start = 0;
  time_t today = 0;
  if (!warmthParseUTCDay(startDay, &start) || !warmthParseUTCDay(trialToday(), &today)) {
    return 0;
  }
  long long elapsed = ((long long)today - (long long)start) / 86400LL;
  if (elapsed < 0) {
    elapsed = 0;
  }
  long long left = (long long)kRampTrialDays - elapsed;
  return left > 0 ? (int)left : 0;
}

int rampTrialDaysLeft(void) {
  return trialDaysLeftFromStart(trialStartDay());
}

BOOL rampTrialActive(void) {
  return rampTrialDaysLeft() > 0;
}

NSString *rampTrialUntil(void) {
  NSString *startDay = trialStartDay();
  if (trialDaysLeftFromStart(startDay) <= 0) {
    return nil;
  }
  time_t start = 0;
  if (!warmthParseUTCDay(startDay, &start)) {
    return nil;
  }
  NSString *until = warmthFormatUTCDay(start + (time_t)(kRampTrialDays - 1) * 86400);
  return rampDayValid(until) ? until : nil;
}

static NSString *gInstallID;

#if defined(WARMTH_TEST_KEYS) || defined(WARMTH_UNIT_TESTS)
void forgetInstallIdentityForTests(void) {
  @synchronized(identityLock()) {
    gInstallID = nil;
  }
}
#endif

NSString *rampInstallIDPath(void) {
  return [warmthSupportDir() stringByAppendingPathComponent:@"install-id"];
}

// Reads an existing valid install-id without creating one on disk, so
// read-only checks (doctor, server-time, token checks) never fabricate an ID.
static NSString *existingInstallID(void) {
  @synchronized(identityLock()) {
    if (gInstallID != nil) {
      return gInstallID;
    }
    NSString *text = warmthReadSupportFile(@"install-id");
    if (text != nil && text.length == 36 && [[NSUUID alloc] initWithUUIDString:text] != nil) {
      gInstallID = text.lowercaseString;
      return gInstallID;
    }
    return nil;
  }
}

// Serialized and cached: license checks run on the main thread and on
// background queues, and the ramp tick asks on every pass.
NSString *rampInstallID(void) {
  @synchronized(identityLock()) {
    if (gInstallID == nil) {
      NSString *text = warmthReadOrCreateOnce(
          @"install-id",
          ^BOOL(NSString *existing) {
            return existing.length == 36 && [[NSUUID alloc] initWithUUIDString:existing] != nil;
          },
          ^NSString * {
            return [NSUUID UUID].UUIDString.lowercaseString;
          });
      gInstallID = text.lowercaseString;
    }
    return gInstallID;
  }
}

BOOL rampSeatCodeWellFormed(NSString *code) {
  if (code.length != 10) {
    return NO;
  }
  for (NSUInteger i = 0; i < code.length; i++) {
    unichar c = [code characterAtIndex:i];
    if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))) {
      return NO;
    }
  }
  return YES;
}

static BOOL validInstallSecret(NSString *text) {
  if (text.length != 64) {
    return NO;
  }
  for (NSUInteger i = 0; i < 64; i++) {
    unichar c = [text characterAtIndex:i];
    if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) {
      return NO;
    }
  }
  return YES;
}

// Finding 10: a per-install secret, sent in a header (never a URL) with
// license and checkout requests. The server keeps only its SHA-256, taken
// at payment; it serves the license and the billing portal only to it.
// Read from the file every time, not cached: `warmth license secret
// --replace` can change it under a running app.
NSString *rampInstallSecret(void) {
  @synchronized(identityLock()) {
    return warmthReadOrCreateOnce(@"install-secret", ^BOOL(NSString *existing) {
      return validInstallSecret(existing);
    }, ^NSString * {
      uint8_t bytes[32];
      if (SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes) != errSecSuccess) {
        return nil;
      }
      NSMutableString *created = [NSMutableString stringWithCapacity:64];
      for (size_t i = 0; i < sizeof(bytes); i++) {
        [created appendFormat:@"%02x", bytes[i]];
      }
      return created;
    });
  }
}

// A secret from support (node admin.js grant or reset-secret), entered with
// `warmth license secret`. Like the install ID, an existing secret is
// never replaced unless asked; a replacement is written to a 0600 temporary
// file and renamed over the old one, so the file is always whole.
BOOL rampSaveInstallSecret(NSString *value, BOOL replace, NSString **error) {
  NSString *secret = [value stringByTrimmingCharactersInSet:
                                [NSCharacterSet whitespaceAndNewlineCharacterSet]]
                         .lowercaseString;
  if (!validInstallSecret(secret)) {
    if (error) {
      *error = @"that isn't an install secret (64 hexadecimal characters)";
    }
    return NO;
  }
  @synchronized(identityLock()) {
    if (!replace) {
      BOOL exists = NO;
      if (warmthCreateSupportFileOnce(@"install-secret", secret, &exists)) {
        return YES;
      }
      if (exists && [warmthReadSupportFile(@"install-secret") isEqualToString:secret]) {
        return YES;
      }
      if (error) {
        *error = exists ? @"this Mac already has an install secret; to replace it, "
                          @"run again with --replace"
                        : @"couldn't save the install secret";
      }
      return NO;
    }
    NSString *path = [warmthSupportDir() stringByAppendingPathComponent:@"install-secret"];
    BOOL saved = warmthEnsureSupportDir() &&
                 warmthWriteSupportFileAtomic(path, [secret stringByAppendingString:@"\n"]);
    if (!saved && error) {
      *error = @"couldn't save the install secret";
    }
    return saved;
  }
}
