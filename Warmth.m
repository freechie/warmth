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
#import "WarmthLogic.h"
#import <Security/Security.h>
#import <objc/runtime.h>
#import <stdlib.h>
#import <string.h>
#import <errno.h>
#import <fcntl.h>
#import <math.h>
#import <sys/stat.h>
#import <time.h>
#import <unistd.h>

extern const CFStringRef kSecAttrKeyTypeEd25519;
extern const SecKeyAlgorithm kSecKeyAlgorithmEdDSASignatureMessageCurve25519SHA512;

#if !defined(__arm64__)
#error "Warmth CoreBrightness ObjC type encodings require arm64"
#endif

static BOOL methodMatches(id client, SEL sel, const char *expected) {
  Method method = class_getInstanceMethod([client class], sel);
  const char *encoding = method ? method_getTypeEncoding(method) : NULL;
  return encoding != NULL && strcmp(encoding, expected) == 0;
}

static NSString *const kSupportEmail = @"jrm90@me.com";

NSString *warmthSupportDir(void) {
  return [NSHomeDirectory()
      stringByAppendingPathComponent:@"Library/Application Support/warmth"];
}

CBBlueLightClient *makeClient(void) {
  if ([CBBlueLightClient respondsToSelector:@selector(supportsBlueLightReduction)] &&
      ![CBBlueLightClient supportsBlueLightReduction]) {
    return nil;
  }
  CBBlueLightClient *client = [[CBBlueLightClient alloc] init];
  if (client == nil ||
      !methodMatches(client, @selector(setStrength:commit:), kCBSetStrengthEncoding) ||
      !methodMatches(client, @selector(setEnabled:), kCBSetEnabledEncoding) ||
      !methodMatches(client, @selector(getStrength:), kCBGetStrengthEncoding)) {
    return nil;
  }
  return client;
}

BOOL readStrength(CBBlueLightClient *client, long *stored) {
  if (client == nil || stored == NULL) {
    return NO;
  }
  float actual = 0;
  if (![client getStrength:&actual]) {
    return NO;
  }
  *stored = lroundf(actual * 100.0f);
  return YES;
}

BOOL applyStrength(CBBlueLightClient *client, long value, long *stored) {
  if (client == nil || stored == NULL || value < 0 || value > 100) {
    return NO;
  }
  if (value == 0) {
    if (![client setStrength:0 commit:YES] || ![client setEnabled:NO]) {
      return NO;
    }
    *stored = 0;
    return YES;
  }
  float strength = (float)value / 100.0f;
  if (![client setStrength:strength commit:YES] || ![client setEnabled:YES]) {
    return NO;
  }
  return readStrength(client, stored);
}

// Strength only, no setEnabled and no readback: the cheap live-drag path.
BOOL stageStrength(CBBlueLightClient *client, long value) {
  if (value < 0 || value > 100) {
    return NO;
  }
  return [client setStrength:(float)value / 100.0f commit:YES];
}

// Uncommitted strength: the screen follows it while a mouse button is held,
// which a committed write does not. A later applyStrength saves the value.
BOOL previewStrength(CBBlueLightClient *client, long value) {
  if (value < 0 || value > 100) {
    return NO;
  }
  return [client setStrength:(float)value / 100.0f commit:NO];
}

BOOL readStatus(CBBlueLightClient *client, BLStatus *status) {
  if (client == nil || status == NULL) {
    return NO;
  }
  if (!methodMatches(client, @selector(getBlueLightStatus:),
                     kCBGetStatusEncoding)) {
    return NO;
  }
  memset(status, 0, sizeof(*status));
  return [client getBlueLightStatus:status];
}

static BOOL onlyChars(NSString *text, NSString *allowed, NSUInteger maxLen) {
  if (text == nil || text.length == 0 || text.length > maxLen) {
    return NO;
  }
  NSCharacterSet *ok =
      [NSCharacterSet characterSetWithCharactersInString:allowed];
  return [text rangeOfCharacterFromSet:ok.invertedSet].location == NSNotFound;
}

BOOL parseNumber(const char *s, long min, long max, long *out) {
  if (s == NULL || out == NULL || s[0] == '\0' ||
      isspace((unsigned char)s[0]) || s[0] == '+') {
    return NO;
  }
  char *end = NULL;
  errno = 0;
  long value = strtol(s, &end, 10);
  if (end == s || *end != '\0' || errno == ERANGE || value < min || value > max) {
    return NO;
  }
  *out = value;
  return YES;
}

BOOL parseClockText(NSString *text, int *out) {
  if (out == NULL ||
      !onlyChars(text, @"0123456789:apmAPM. \u00a0\u202f\u2007\u2009", 32)) {
    return NO;
  }
  NSCharacterSet *spaces = [NSCharacterSet whitespaceAndNewlineCharacterSet];
  NSMutableString *raw = [NSMutableString stringWithString:text];
  for (NSString *mark in @[ @"\u00a0", @"\u202f", @"\u2007", @"\u2009" ]) {
    [raw replaceOccurrencesOfString:mark
                          withString:@" "
                             options:0
                               range:NSMakeRange(0, raw.length)];
  }
  NSString *flat = [[raw stringByTrimmingCharactersInSet:spaces] lowercaseString];
  if (flat.length == 0) {
    return NO;
  }
  int ampm = 0;
  NSArray<NSString *> *amSuffixes = @[ @"a.m.", @"a.m", @"am" ];
  NSArray<NSString *> *pmSuffixes = @[ @"p.m.", @"p.m", @"pm" ];
  for (NSString *suffix in amSuffixes) {
    if ([flat hasSuffix:suffix]) {
      ampm = 1;
      flat = [flat substringToIndex:flat.length - suffix.length];
      break;
    }
  }
  if (ampm == 0) {
    for (NSString *suffix in pmSuffixes) {
      if ([flat hasSuffix:suffix]) {
        ampm = 2;
        flat = [flat substringToIndex:flat.length - suffix.length];
        break;
      }
    }
  }
  flat = [flat stringByTrimmingCharactersInSet:spaces];
  if (flat.length == 0 || !onlyChars(flat, @"0123456789:", 5)) {
    return NO;
  }
  NSArray<NSString *> *parts = [flat componentsSeparatedByString:@":"];
  if (parts.count < 1 || parts.count > 2 || (ampm == 0 && parts.count == 1)) {
    return NO;
  }
  long hour = 0;
  long minute = 0;
  if (!parseNumber(parts[0].UTF8String, 0, 23, &hour)) {
    return NO;
  }
  if (parts.count == 2 && !parseNumber(parts[1].UTF8String, 0, 59, &minute)) {
    return NO;
  }
  if (ampm != 0) {
    if (hour < 1 || hour > 12) {
      return NO;
    }
    if (hour == 12) {
      hour = 0;
    }
    if (ampm == 2) {
      hour += 12;
    }
  } else if (hour >= 1 && hour <= 12 && !hourCycleIs24()) {
    return NO;
  }
  *out = (int)(hour * 60 + minute);
  return YES;
}

int minutesBetween(int from, int to) {
  int diff = (to - from) % 1440;
  return diff < 0 ? diff + 1440 : diff;
}

BOOL insideWindow(int start, int end, int now) {
  int length = minutesBetween(start, end);
  if (length == 0) {
    return NO;
  }
  return minutesBetween(start, now) < length;
}

long glideWarmth(int fromMinute, int toMinute, long fromValue, long maxv,
                 int now) {
  if (fromMinute < 0 || fromMinute >= 1440 || toMinute < 0 || toMinute >= 1440 ||
      now < 0 || now >= 1440) {
    return -1;
  }
  int span = minutesBetween(fromMinute, toMinute);
  int elapsed = minutesBetween(fromMinute, now);
  if (span == 0 || elapsed >= span) {
    return maxv;
  }
  long value = fromValue + (maxv - fromValue) * elapsed / span;
  if (value < 1) {
    return 1;
  }
  if (value > 100) {
    return 100;
  }
  return value;
}

static id tokenLock(void);
static int gHourCycle = 0;

static NSString *clockPath(void) {
  return [warmthSupportDir() stringByAppendingPathComponent:@"clock"];
}

static BOOL macUses24Hour(void) {
  NSString *format =
      [NSDateFormatter dateFormatFromTemplate:@"j"
                                      options:0
                                       locale:[NSLocale autoupdatingCurrentLocale]];
  return [format rangeOfString:@"a"].location == NSNotFound;
}

#if defined(WARMTH_TEST_KEYS) || defined(WARMTH_UNIT_TESTS)
void useHourCycleForTests(int cycle) {
  if (cycle == 0 || cycle == 12 || cycle == 24) {
    @synchronized(tokenLock()) {
      gHourCycle = cycle;
    }
  }
}
#endif

BOOL hourCycleIs24(void) {
  int cycle;
  @synchronized(tokenLock()) {
    cycle = gHourCycle;
  }
  if (cycle == 24) {
    return YES;
  }
  if (cycle == 12) {
    return NO;
  }
  return macUses24Hour();
}

void readHourCycle(void) {
  NSString *text = [NSString stringWithContentsOfFile:clockPath()
                                              encoding:NSUTF8StringEncoding
                                                 error:NULL];
  @synchronized(tokenLock()) {
    if ([text hasPrefix:@"24"]) {
      gHourCycle = 24;
    } else if ([text hasPrefix:@"12"]) {
      gHourCycle = 12;
    } else {
      gHourCycle = 0;
    }
  }
}

static BOOL ensureSupportDir(void);

static BOOL writeSupportFileAtomic(NSString *path, NSString *text);

BOOL writeHourCycle(int cycle) {
  if (cycle != 12 && cycle != 24) {
    return NO;
  }
  if (!ensureSupportDir()) {
    return NO;
  }
  NSString *text = [NSString stringWithFormat:@"%d\n", cycle];
  if (!writeSupportFileAtomic(clockPath(), text)) {
    return NO;
  }
  @synchronized(tokenLock()) {
    gHourCycle = cycle;
  }
  return YES;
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

static NSString *supportDir(void) {
  return warmthSupportDir();
}

static NSString *licensePath(void) {
  return [supportDir() stringByAppendingPathComponent:@"license"];
}

static BOOL ensureSupportDir(void) {
  if (![[NSFileManager defaultManager] createDirectoryAtPath:supportDir()
                                 withIntermediateDirectories:YES
                                                  attributes:@{NSFilePosixPermissions : @(S_IRWXU)}
                                                       error:NULL]) {
    return NO;
  }
  return chmod(supportDir().fileSystemRepresentation, S_IRWXU) == 0;
}

static BOOL parseUTCDay(NSString *day, time_t *out) {
  if (day.length != 10) {
    return NO;
  }
  for (NSUInteger i = 0; i < 10; i++) {
    unichar c = [day characterAtIndex:i];
    if (i == 4 || i == 7) {
      if (c != '-') {
        return NO;
      }
    } else if (c < '0' || c > '9') {
      return NO;
    }
  }
  const char *s = day.UTF8String;
  int y = (s[0] - '0') * 1000 + (s[1] - '0') * 100 + (s[2] - '0') * 10 + (s[3] - '0');
  int m = (s[5] - '0') * 10 + (s[6] - '0');
  int d = (s[8] - '0') * 10 + (s[9] - '0');
  if (m < 1 || m > 12 || d < 1 || d > 31) {
    return NO;
  }
  struct tm tm;
  memset(&tm, 0, sizeof(tm));
  tm.tm_year = y - 1900;
  tm.tm_mon = m - 1;
  tm.tm_mday = d;
  time_t t = timegm(&tm);
  struct tm check;
  if (gmtime_r(&t, &check) == NULL ||
      check.tm_year != y - 1900 || check.tm_mon != m - 1 || check.tm_mday != d) {
    return NO;
  }
  if (out != NULL) {
    *out = t;
  }
  return YES;
}

static NSString *formatUTCDay(time_t t) {
  struct tm utc;
  if (gmtime_r(&t, &utc) == NULL) {
    return nil;
  }
  int year = utc.tm_year + 1900;
  if (year < 0 || year > 9999) {
    return nil;
  }
  return [NSString stringWithFormat:@"%04d-%02d-%02d",
                                    year, utc.tm_mon + 1, utc.tm_mday];
}

static BOOL rampDayValid(NSString *day) {
  return parseUTCDay(day, NULL);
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
  return formatUTCDay(now);
}

static BOOL rampDayCurrent(NSString *day) {
  time_t dayStart = 0;
  time_t todayStart = 0;
  return parseUTCDay(day, &dayStart) && rampTodayUTCStart(&todayStart) && dayStart >= todayStart;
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
  NSString *path = [supportDir() stringByAppendingPathComponent:name];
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
  if (!ensureSupportDir()) {
    return NO;
  }
  if (!writeSupportFileAtomic(licensePath(), [trimmed stringByAppendingString:@"\n"])) {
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
  if (until == nil || !parseUTCDay(until, &end) || !parseUTCDay(rampToday(), &today)) {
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
      NSString *serverDay = server > 0 ? formatUTCDay((time_t)server) : nil;
      NSString *localDay = formatUTCDay((time_t)[NSDate date].timeIntervalSince1970);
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

static NSString *readSupportFile(NSString *name) {
  return [[NSString stringWithContentsOfFile:[supportDir()
                                                 stringByAppendingPathComponent:name]
                                     encoding:NSUTF8StringEncoding
                                        error:NULL]
      stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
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
  if (next < 0 || next <= rampSavedServerTime() || !ensureSupportDir()) {
    return NO;
  }
  NSString *path = [supportDir() stringByAppendingPathComponent:@"server-time"];
  if (!writeSupportFileAtomic(path, [trimmed stringByAppendingString:@"\n"])) {
    return NO;
  }
  invalidateHotFileCache();
  return YES;
}

// N3: the install ID and secret are created once and never replaced. A
// license is bound to the ID, so a file that exists but can't be read (a
// permissions problem, a truncated or garbled file) is left alone and
// reported, never overwritten with a new ID. Creation goes through link(2),
// so two processes (the app and the CLI) can't each create a different one.
static BOOL writeAll(int fd, const void *buf, size_t len) {
  const uint8_t *p = (const uint8_t *)buf;
  size_t done = 0;
  while (done < len) {
    ssize_t n = write(fd, p + done, len - done);
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      return NO;
    }
    if (n == 0) {
      return NO;
    }
    done += (size_t)n;
  }
  return YES;
}

static BOOL fsyncRetry(int fd) {
  while (fsync(fd) != 0) {
    if (errno == EINTR) {
      continue;
    }
    return NO;
  }
  return YES;
}

static void fsyncParentDir(NSString *path) {
  NSString *dir = path.stringByDeletingLastPathComponent;
  if (dir.length == 0) {
    return;
  }
  int dfd = open(dir.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (dfd >= 0) {
    (void)fsyncRetry(dfd);
    close(dfd);
  }
}

static BOOL writeSupportFileAtomic(NSString *path, NSString *text) {
  if (path == nil || text == nil) {
    return NO;
  }
  NSData *bytes = [text dataUsingEncoding:NSUTF8StringEncoding];
  if (bytes == nil) {
    return NO;
  }
  NSString *tmp = [path stringByAppendingFormat:@".%d.%@.new", (int)getpid(),
                                                [NSUUID UUID].UUIDString];
  int fd = open(tmp.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC,
                S_IRUSR | S_IWUSR);
  if (fd < 0) {
    return NO;
  }
  BOOL wrote = writeAll(fd, bytes.bytes, bytes.length) && fsyncRetry(fd);
  close(fd);
  if (!wrote) {
    unlink(tmp.fileSystemRepresentation);
    return NO;
  }
  if (rename(tmp.fileSystemRepresentation, path.fileSystemRepresentation) != 0) {
    unlink(tmp.fileSystemRepresentation);
    return NO;
  }
  fsyncParentDir(path);
  return YES;
}

static BOOL createSupportFileOnce(NSString *name, NSString *text, BOOL *exists) {
  *exists = NO;
  if (text == nil || !ensureSupportDir()) {
    return NO;
  }
  NSString *path = [supportDir() stringByAppendingPathComponent:name];
  NSString *tmp = [path stringByAppendingFormat:@".%d.%@.new", (int)getpid(),
                                                [NSUUID UUID].UUIDString];
  int fd = open(tmp.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC,
                S_IRUSR | S_IWUSR);
  if (fd < 0) {
    return NO;
  }
  NSData *bytes = [[text stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
  if (bytes == nil || bytes.length == 0) {
    close(fd);
    unlink(tmp.fileSystemRepresentation);
    return NO;
  }
  BOOL wrote = writeAll(fd, bytes.bytes, bytes.length) && fsyncRetry(fd);
  close(fd);
  int linked = wrote ? link(tmp.fileSystemRepresentation, path.fileSystemRepresentation) : -1;
  int linkError = errno;
  unlink(tmp.fileSystemRepresentation);
  if (linked != 0 && wrote && linkError == EEXIST) {
    *exists = YES;
  }
  if (linked == 0) {
    fsyncParentDir(path);
  }
  return linked == 0;
}

// The trimmed text of a support file that must not be replaced: the file's
// text when valid, make()'s when there was no file (created now), else nil.
static NSString *readOrCreateOnce(NSString *name, BOOL (^valid)(NSString *),
                                  NSString * (^make)(void)) {
  NSString *path = [supportDir() stringByAppendingPathComponent:name];
  for (int attempt = 0; attempt < 2; attempt++) {
    NSString *text = readSupportFile(name);
    if (text != nil) {
      return valid(text) ? text : nil;
    }
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) == 0 || errno != ENOENT) {
      return nil;
    }
    NSString *created = make();
    if (created == nil) {
      return nil;
    }
    BOOL exists = NO;
    if (createSupportFileOnce(name, created, &exists)) {
      return created;
    }
    if (!exists) {
      return nil;
    }
    // Another process created it first: read theirs.
  }
  return nil;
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
    day = readOrCreateOnce(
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
  if (!parseUTCDay(startDay, &start) || !parseUTCDay(trialToday(), &today)) {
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
  if (!parseUTCDay(startDay, &start)) {
    return nil;
  }
  NSString *until = formatUTCDay(start + (time_t)(kRampTrialDays - 1) * 86400);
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
  return [supportDir() stringByAppendingPathComponent:@"install-id"];
}

// Reads an existing valid install-id without creating one on disk, so
// read-only checks (doctor, server-time, token checks) never fabricate an ID.
static NSString *existingInstallID(void) {
  @synchronized(identityLock()) {
    if (gInstallID != nil) {
      return gInstallID;
    }
    NSString *text = readSupportFile(@"install-id");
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
      NSString *text = readOrCreateOnce(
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
    return readOrCreateOnce(@"install-secret", ^BOOL(NSString *existing) {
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
      if (createSupportFileOnce(@"install-secret", secret, &exists)) {
        return YES;
      }
      if (exists && [readSupportFile(@"install-secret") isEqualToString:secret]) {
        return YES;
      }
      if (error) {
        *error = exists ? @"this Mac already has an install secret; to replace it, "
                          @"run again with --replace"
                        : @"couldn't save the install secret";
      }
      return NO;
    }
    NSString *path = [supportDir() stringByAppendingPathComponent:@"install-secret"];
    BOOL saved = ensureSupportDir() &&
                 writeSupportFileAtomic(path, [secret stringByAppendingString:@"\n"]);
    if (!saved && error) {
      *error = @"couldn't save the install secret";
    }
    return saved;
  }
}

// Review finding 2: the license server is an https origin compiled in
// (make LICENSE_SERVER=https://...), optionally replaced by a "server" file
// in the support folder that passes the same check. Plain http is accepted
// only for 127.0.0.1 and localhost, and only in test-key builds. A build
// without a valid origin has no license server: buying and renewing report
// that it can't be reached.
#ifndef WARMTH_LICENSE_SERVER
#ifdef WARMTH_TEST_KEYS
#define WARMTH_LICENSE_SERVER "http://127.0.0.1:8787"
#else
#define WARMTH_LICENSE_SERVER ""
#endif
#endif
#ifdef WARMTH_TEST_KEYS
static const bool kLoopbackLicenseServer = true;
#else
static const bool kLoopbackLicenseServer = false;
#endif

// Review v2: the C check and NSURL must judge the same text. NSURL
// percent-encodes a NUL ("https://checkout.stripe.com\0@evil.com/" parses
// with host evil.com) while a C string stops at it, so any control character
// (Unicode Cc or Cf, NUL included) is refused before either looks; the C
// check then reads every UTF-8 byte, length given; and the NSURL used must
// print back exactly as the text that was checked.
static NSData *plainURLBytes(NSString *text) {
  if (![text isKindOfClass:[NSString class]] || text.length == 0 ||
      [text rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) {
    return nil;
  }
  return [text dataUsingEncoding:NSUTF8StringEncoding];
}

static NSURL *unchangedURL(NSString *text) {
  NSURL *url = [NSURL URLWithString:text];
  return url != nil && [url.absoluteString isEqualToString:text] ? url : nil;
}

static NSString *checkedOrigin(NSString *origin) {
  NSData *bytes = plainURLBytes(origin);
  if (bytes == nil ||
      !nsLicenseOriginAllowed(bytes.bytes, bytes.length, kLoopbackLicenseServer) ||
      unchangedURL(origin) == nil) {
    return nil;
  }
  return [origin hasSuffix:@"/"] ? [origin substringToIndex:origin.length - 1] : origin;
}

NSString *rampServerOrigin(void) {
#if defined(WARMTH_TEST_KEYS) || defined(WARMTH_UNIT_TESTS)
  NSString *saved = checkedOrigin(readSupportFile(@"server"));
  if (saved != nil) {
    return saved;
  }
#endif
  return checkedOrigin(@WARMTH_LICENSE_SERVER);
}

NSURL *rampPurchasePage(NSString *url) {
  NSData *bytes = plainURLBytes(url);
  if (bytes == nil || !nsPurchaseURLAllowed(bytes.bytes, bytes.length)) {
    return nil;
  }
  return unchangedURL(url);
}

NSURL *rampWorkspaceURL(NSString *text) {
  NSData *bytes = plainURLBytes(text);
  if (bytes == nil ||
      !nsWorkspaceOpenAllowed(bytes.bytes, bytes.length, kLoopbackLicenseServer)) {
    return nil;
  }
  NSURL *url = unchangedURL(text);
  if (url != nil) {
    return url;
  }
  // A purchase page must print back as the text that was checked. A Settings
  // or project link is an exact allowlisted string; URLWithString is how
  // those links were opened, including when a custom scheme does not
  // round-trip.
  if (nsPurchaseURLAllowed(bytes.bytes, bytes.length)) {
    return nil;
  }
  return [NSURL URLWithString:text];
}

BOOL rampPurchaseURLAllowed(NSString *url) {
  return rampPurchasePage(url) != nil;
}

// Review v2: license-server requests never follow a redirect, so the
// X-Warmth-Secret header only ever goes to the checked origin. The 3xx
// itself comes back as the answer, which every caller treats as a failure.
static const NSUInteger kMaxLicenseResponseBytes = 65536;

@interface RampTaskState : NSObject
@property(nonatomic, strong) NSMutableData *data;
@property(nonatomic, strong) NSHTTPURLResponse *response;
@property(nonatomic, strong) NSError *error;
@property(nonatomic, assign) BOOL tooLarge;
@property(nonatomic, strong) dispatch_semaphore_t gate;
@end

@implementation RampTaskState
@end

@interface RampNoRedirects : NSObject <NSURLSessionDataDelegate>
- (void)registerState:(RampTaskState *)state forTask:(NSURLSessionTask *)task;
@end

@implementation RampNoRedirects {
  NSMutableDictionary<NSNumber *, RampTaskState *> *_states;
}

- (instancetype)init {
  self = [super init];
  if (self) {
    _states = [NSMutableDictionary dictionary];
  }
  return self;
}

- (void)registerState:(RampTaskState *)state forTask:(NSURLSessionTask *)task {
  @synchronized(_states) {
    _states[@(task.taskIdentifier)] = state;
  }
}

- (RampTaskState *)stateForTask:(NSURLSessionTask *)task {
  @synchronized(_states) {
    return _states[@(task.taskIdentifier)];
  }
}

- (RampTaskState *)takeStateForTask:(NSURLSessionTask *)task {
  @synchronized(_states) {
    NSNumber *key = @(task.taskIdentifier);
    RampTaskState *state = _states[key];
    [_states removeObjectForKey:key];
    return state;
  }
}

- (void)URLSession:(NSURLSession *)session
                          task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                    newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))completionHandler {
  (void)session;
  (void)task;
  (void)response;
  (void)request;
  completionHandler(nil);
}

- (void)URLSession:(NSURLSession *)session
              dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveResponse:(NSURLResponse *)response
     completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
  (void)session;
  RampTaskState *state = [self stateForTask:dataTask];
  if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
    state.response = (NSHTTPURLResponse *)response;
  }
  if (response.expectedContentLength > (long long)kMaxLicenseResponseBytes) {
    state.tooLarge = YES;
    completionHandler(NSURLSessionResponseCancel);
    return;
  }
  completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveData:(NSData *)data {
  (void)session;
  RampTaskState *state = [self stateForTask:dataTask];
  if (state == nil || state.tooLarge) {
    return;
  }
  if (data.length > kMaxLicenseResponseBytes - state.data.length) {
    state.tooLarge = YES;
    state.data = nil;
    [dataTask cancel];
    return;
  }
  [state.data appendData:data];
}

- (void)URLSession:(NSURLSession *)session
                    task:(NSURLSessionTask *)task
    didCompleteWithError:(NSError *)error {
  (void)session;
  RampTaskState *state = [self takeStateForTask:task];
  if (state == nil) {
    return;
  }
  state.error = error;
  dispatch_semaphore_signal(state.gate);
}
@end

static RampNoRedirects *licenseDelegate(void) {
  static RampNoRedirects *delegate = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    delegate = [[RampNoRedirects alloc] init];
  });
  return delegate;
}

static NSURLSession *licenseSession(void) {
  static NSURLSession *session = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    session = [NSURLSession
        sessionWithConfiguration:[NSURLSessionConfiguration ephemeralSessionConfiguration]
                        delegate:licenseDelegate()
                   delegateQueue:nil];
  });
  return session;
}

static NSData *httpJSON(NSString *method, NSString *urlString, NSData *body,
                        NSString *secret, NSInteger *status, NSString **serverTime) {
  NSURL *url = urlString != nil ? [NSURL URLWithString:urlString] : nil;
  if (url == nil) {
    if (status != NULL) {
      *status = -1;
    }
    return nil;
  }
  NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
  request.HTTPMethod = method;
  request.timeoutInterval = 15;
  if (body != nil) {
    request.HTTPBody = body;
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
  }
  if (secret != nil) {
    [request setValue:secret forHTTPHeaderField:@"X-Warmth-Secret"];
  }
  RampTaskState *state = [[RampTaskState alloc] init];
  state.data = [NSMutableData data];
  state.gate = dispatch_semaphore_create(0);
  NSURLSessionDataTask *task = [licenseSession() dataTaskWithRequest:request];
  [licenseDelegate() registerState:state forTask:task];
  [task resume];
  BOOL timedOut =
      dispatch_semaphore_wait(state.gate, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)) != 0;
  if (timedOut) {
    [task cancel];
  }
  if (timedOut || state.tooLarge || state.error != nil) {
    if (status != NULL) {
      *status = -1;
    }
    return nil;
  }
  if (status != NULL) {
    *status = state.response != nil ? state.response.statusCode : 0;
  }
  if (serverTime != NULL) {
    *serverTime = [state.response valueForHTTPHeaderField:@"X-Warmth-Time"];
  }
  return state.data;
}

static NSString *unlockedLine(void) {
  NSString *until = rampLicenseUntil();
  if (until != nil) {
    return [NSString stringWithFormat:@"Ramp is unlocked through %@", until];
  }
  return @"Ramp is unlocked";
}

static BOOL tokenOlderThanSaved(NSString *token) {
  NSString *have = rampLicenseUntil();
  NSString *next = token == nil ? nil : rampLicenseUntilToken(token);
  return have != nil && next != nil && [next compare:have] == NSOrderedAscending;
}

// The server's answer to a Mac whose purchase was held (it paid with a
// secret that doesn't own this install ID): pending until the purchase is
// cancelled and refunded, then refunded (v8). The text shown is fixed
// here, never taken from the server.
NSString *rampHeldPurchaseMessage(NSInteger status, NSData *body) {
  if (status != 409 || body == nil) {
    return nil;
  }
  id parsed = [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL];
  if (![parsed isKindOfClass:[NSDictionary class]]) {
    return nil;
  }
  id error = ((NSDictionary *)parsed)[@"error"];
  if ([error isEqual:@"refunded"]) {
    return @"This purchase was refunded; contact support";
  }
  if ([error isEqual:@"pending"]) {
    return @"This purchase is being reversed; contact support";
  }
  return nil;
}

static NSInteger fetchLicense(NSString **tokenOut, NSString **heldOut) {
  if (tokenOut != NULL) {
    *tokenOut = nil;
  }
  if (heldOut != NULL) {
    *heldOut = nil;
  }
  NSString *installID = rampInstallID();
  if (installID == nil) {
    return -1;
  }
  // POST, so the install ID stays out of URLs and server logs (finding 10).
  NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"install_id" : installID}
                                                 options:0
                                                   error:NULL];
  NSInteger status = 0;
  NSString *serverTime = nil;
  NSString *origin = rampServerOrigin();
  NSString *secret = rampInstallSecret();
  if (origin == nil || secret == nil) {
    return -1;
  }
  NSData *received = httpJSON(@"POST", [origin stringByAppendingString:@"/license"],
                              json, secret, &status, &serverTime);
  // Any reply, lapsed (204, 410) included, may carry the signed server
  // time; it is verified and saved before the status is looked at. An old
  // server sends none, and nothing changes.
  if (serverTime != nil) {
    rampSaveServerTime(serverTime);
  }
  if (status < 0 || status == 0) {
    return -1;
  }
  if (status != 200 || received == nil) {
    if (heldOut != NULL) {
      *heldOut = rampHeldPurchaseMessage(status, received);
    }
    return status;
  }
  id parsed = [NSJSONSerialization JSONObjectWithData:received options:0 error:NULL];
  if (![parsed isKindOfClass:[NSDictionary class]]) {
    return -1;
  }
  NSString *token = ((NSDictionary *)parsed)[@"token"];
  if (![token isKindOfClass:[NSString class]]) {
    return -1;
  }
  if (tokenOut != NULL) {
    *tokenOut = token;
  }
  return 200;
}

static NSString *createCheckout(NSInteger *statusOut, NSString **errorOut) {
  if (errorOut != NULL) {
    *errorOut = nil;
  }
  if (statusOut != NULL) {
    *statusOut = -1;
  }
  NSString *installID = rampInstallID();
  if (installID == nil) {
    return nil;
  }
  NSDictionary *body = @{@"install_id" : installID};
  NSData *json = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
  NSInteger status = 0;
  NSString *origin = rampServerOrigin();
  NSString *secret = rampInstallSecret();
  if (origin == nil || secret == nil) {
    return nil;
  }
  NSData *received = httpJSON(@"POST", [origin stringByAppendingString:@"/checkout"],
                              json, secret, &status, NULL);
  if (statusOut != NULL) {
    *statusOut = status;
  }
  if (status != 200 || received == nil) {
    if (errorOut != NULL && received != nil) {
      id errParsed = [NSJSONSerialization JSONObjectWithData:received options:0 error:NULL];
      if ([errParsed isKindOfClass:[NSDictionary class]]) {
        id errValue = ((NSDictionary *)errParsed)[@"error"];
        if ([errValue isKindOfClass:[NSString class]]) {
          *errorOut = errValue;
        }
      }
    }
    return nil;
  }
  id parsed = [NSJSONSerialization JSONObjectWithData:received options:0 error:NULL];
  if (![parsed isKindOfClass:[NSDictionary class]]) {
    return nil;
  }
  NSString *url = ((NSDictionary *)parsed)[@"url"];
  if (![url isKindOfClass:[NSString class]] || url.length == 0) {
    return nil;
  }
  // Review finding 2: only Stripe Checkout is opened, whatever the server
  // says. Anything else counts as a failed request.
  if (!rampPurchaseURLAllowed(url)) {
    if (statusOut != NULL) {
      *statusOut = -1;
    }
    return nil;
  }
  return url;
}

int rampInstallReported(NSString *token, NSString **stdoutLine, NSString **stderrLine) {
  if (stdoutLine != NULL) {
    *stdoutLine = nil;
  }
  if (stderrLine != NULL) {
    *stderrLine = nil;
  }
  NSString *trimmed = [token stringByTrimmingCharactersInSet:
                                [NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (!rampLicenseAllows(trimmed)) {
    if (stderrLine != NULL) {
      *stderrLine = @"that license was rejected";
    }
    return 1;
  }
  if (tokenOlderThanSaved(trimmed)) {
    if (stderrLine != NULL) {
      *stderrLine =
          [NSString stringWithFormat:@"kept the license through %@", rampLicenseUntil()];
    }
    return 1;
  }
  if (!rampSaveNewerLicense(trimmed)) {
    if (stderrLine != NULL) {
      *stderrLine = @"could not save the license";
    }
    return 1;
  }
  if (stdoutLine != NULL) {
    *stdoutLine = unlockedLine();
  }
  return 0;
}

int rampTakeLicenseUpdate(NSString **stdoutLine, NSString **stderrLine) {
  if (stdoutLine != NULL) {
    *stdoutLine = nil;
  }
  if (stderrLine != NULL) {
    *stderrLine = nil;
  }
  NSString *token = nil;
  NSString *held = nil;
  NSInteger status = fetchLicense(&token, &held);
  // v5 L3, v8: this Mac's purchase was held (being reversed, or refunded);
  // say so, and keep any saved
  // license (an unsigned answer never removes one).
  if (held != nil) {
    if (stderrLine != NULL) {
      *stderrLine = held;
    }
    return 2;
  }
  // N4: an unsigned answer never removes a saved license. A 410 (revoked)
  // only means there is nothing newer; the saved token runs to its day.
  if (status < 0 || status == 503 || status == 204 || status == 410) {
    return 1;
  }
  if (status != 200 || token == nil) {
    return 1;
  }
  if (tokenOlderThanSaved(token)) {
    if (stderrLine != NULL) {
      *stderrLine =
          [NSString stringWithFormat:@"kept the license through %@", rampLicenseUntil()];
    }
    return 2;
  }
  if (!rampLicenseAllows(token)) {
    return 1;
  }
  if (!rampSaveNewerLicense(token)) {
    if (stderrLine != NULL) {
      *stderrLine = @"could not save the license";
    }
    return 2;
  }
  if (stdoutLine != NULL) {
    *stdoutLine = unlockedLine();
  }
  return 0;
}

int rampBeginPurchase(NSString **openURL, NSString **stdoutLine,
                      NSString **stderrLine) {
  if (openURL != NULL) {
    *openURL = nil;
  }
  if (stdoutLine != NULL) {
    *stdoutLine = nil;
  }
  if (stderrLine != NULL) {
    *stderrLine = nil;
  }
  NSString *token = nil;
  NSString *held = nil;
  NSInteger status = fetchLicense(&token, &held);
  if (held != nil) {
    if (stderrLine != NULL) {
      *stderrLine = held;
    }
    return 2;
  }
  if (status < 0 || status == 503) {
    if (stderrLine != NULL) {
      *stderrLine = @"could not reach the license server";
    }
    return 2;
  }
  if (status == 200 && token != nil) {
    if (tokenOlderThanSaved(token)) {
      if (stderrLine != NULL) {
        *stderrLine =
            [NSString stringWithFormat:@"kept the license through %@", rampLicenseUntil()];
      }
      return 2;
    }
    if (rampLicenseAllows(token)) {
      if (rampSaveNewerLicense(token)) {
        if (stdoutLine != NULL) {
          *stdoutLine = unlockedLine();
        }
        return 0;
      }
      if (stderrLine != NULL) {
        *stderrLine = @"could not save the license";
      }
      return 2;
    }
  } else if (status != 204 && status != 200 && status != 410) {
    if (stderrLine != NULL) {
      *stderrLine = @"could not reach the license server";
    }
    return 2;
  }
  NSInteger checkoutStatus = 0;
  NSString *checkoutError = nil;
  NSString *url = createCheckout(&checkoutStatus, &checkoutError);
  if (checkoutStatus == 409) {
    if ([checkoutError isEqual:@"already licensed"]) {
      if (!rampPaidLicensed()) {
        NSString *refetched = nil;
        NSString *refetchHeld = nil;
        NSInteger refetchStatus = fetchLicense(&refetched, &refetchHeld);
        if (refetchStatus == 200 && refetched != nil && rampLicenseAllows(refetched) &&
            rampSaveNewerLicense(refetched)) {
          if (stdoutLine != NULL) {
            *stdoutLine = unlockedLine();
          }
          return 0;
        }
      }
      if (rampPaidLicensed()) {
        if (stdoutLine != NULL) {
          *stdoutLine = unlockedLine();
        }
        return 0;
      }
    }
    if (status == 410 && [checkoutError isEqual:@"contact support"]) {
      if (stderrLine != NULL) {
        *stderrLine = [NSString
            stringWithFormat:@"this license was revoked; contact %@ with warmth license id",
                             kSupportEmail];
      }
      return 2;
    }
    // The install ID is in use under another install secret, so the server
    // won't sell it from this Mac (patch review v5).
    if (stderrLine != NULL) {
      *stderrLine = [NSString
          stringWithFormat:@"this install ID already has a license under another install secret; "
                           @"contact %@ with warmth license id",
                           kSupportEmail];
    }
    return 2;
  }
  if (url == nil) {
    if (stderrLine != NULL) {
      *stderrLine = @"could not open checkout";
    }
    return 2;
  }
  if (openURL != NULL) {
    *openURL = url;
  }
  return 1;
}

static NSString *seatError(NSInteger status, NSData *body, NSString *fallback) {
  id parsed = body != nil ? [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL] : nil;
  NSString *error = nil;
  if ([parsed isKindOfClass:[NSDictionary class]]) {
    id value = ((NSDictionary *)parsed)[@"error"];
    if ([value isKindOfClass:[NSString class]]) {
      error = value;
    }
  }
  if ([error isEqual:@"full"]) {
    return @"This purchase covers 3 Macs.";
  }
  if ([error isEqual:@"grant"]) {
    return @"This license can't add a Mac.";
  }
  if ([error isEqual:@"code"]) {
    return @"That code was not accepted.";
  }
  if ([error isEqual:@"claimed"]) {
    return [NSString stringWithFormat:@"This Mac already has a license. Contact %@.", kSupportEmail];
  }
  if ([error isEqual:@"licensed"]) {
    return @"This Mac already has a license.";
  }
  if ([error isEqual:@"unlicensed"]) {
    return @"This Mac has no active purchase.";
  }
  if (status == 429 || [error isEqual:@"rate limited"]) {
    return @"Too many requests. Try again in a minute.";
  }
  if (status < 0 || status == 0 || status == 503) {
    return @"could not reach the license server";
  }
  return fallback;
}

int rampMintSeatCode(NSString **codeOut, NSString **stderrLine) {
  if (codeOut != NULL) {
    *codeOut = nil;
  }
  if (stderrLine != NULL) {
    *stderrLine = nil;
  }
  NSString *installID = rampInstallID();
  NSString *origin = rampServerOrigin();
  NSString *secret = rampInstallSecret();
  if (installID == nil || origin == nil || secret == nil) {
    if (stderrLine != NULL) {
      *stderrLine = @"could not reach the license server";
    }
    return 2;
  }
  NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"install_id" : installID}
                                                 options:0
                                                   error:NULL];
  NSInteger status = 0;
  NSData *received = httpJSON(@"POST", [origin stringByAppendingString:@"/seats/code"], json,
                              secret, &status, NULL);
  if (status == 200 && received != nil) {
    id parsed = [NSJSONSerialization JSONObjectWithData:received options:0 error:NULL];
    NSString *code = [parsed isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)parsed)[@"code"] : nil;
    NSString *normalized = [code isKindOfClass:[NSString class]] ? code.lowercaseString : nil;
    if (rampSeatCodeWellFormed(normalized)) {
      if (codeOut != NULL) {
        *codeOut = normalized;
      }
      return 0;
    }
  }
  if (stderrLine != NULL) {
    *stderrLine = seatError(status, received, @"could not add a Mac");
  }
  return 2;
}

int rampRedeemSeatCode(NSString *code, NSString **stdoutLine, NSString **stderrLine) {
  if (stdoutLine != NULL) {
    *stdoutLine = nil;
  }
  if (stderrLine != NULL) {
    *stderrLine = nil;
  }
  NSString *trimmed = [[code stringByTrimmingCharactersInSet:
                                 [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
  if (!rampSeatCodeWellFormed(trimmed)) {
    if (stderrLine != NULL) {
      *stderrLine = @"That code was not accepted.";
    }
    return 2;
  }
  NSString *installID = rampInstallID();
  NSString *origin = rampServerOrigin();
  NSString *secret = rampInstallSecret();
  if (installID == nil || origin == nil || secret == nil) {
    if (stderrLine != NULL) {
      *stderrLine = @"could not reach the license server";
    }
    return 2;
  }
  NSData *json = [NSJSONSerialization dataWithJSONObject:@{
    @"install_id" : installID,
    @"code" : trimmed,
  }
                                                 options:0
                                                   error:NULL];
  NSInteger status = 0;
  NSData *received = httpJSON(@"POST", [origin stringByAppendingString:@"/seats"], json,
                              secret, &status, NULL);
  if (status != 200 || received == nil) {
    if (stderrLine != NULL) {
      *stderrLine = seatError(status, received, @"That code was not accepted.");
    }
    return 2;
  }
  id parsed = [NSJSONSerialization JSONObjectWithData:received options:0 error:NULL];
  NSString *token = [parsed isKindOfClass:[NSDictionary class]] ? ((NSDictionary *)parsed)[@"token"] : nil;
  if (![token isKindOfClass:[NSString class]] || !rampLicenseAllows(token)) {
    if (stderrLine != NULL) {
      *stderrLine = @"that license was rejected";
    }
    return 2;
  }
  if (tokenOlderThanSaved(token)) {
    if (stderrLine != NULL) {
      *stderrLine = [NSString stringWithFormat:@"kept the license through %@", rampLicenseUntil()];
    }
    return 2;
  }
  if (!rampSaveNewerLicense(token)) {
    if (stderrLine != NULL) {
      *stderrLine = @"could not save the license";
    }
    return 2;
  }
  if (stdoutLine != NULL) {
    *stdoutLine = unlockedLine();
  }
  return 0;
}

NSString *clockString(int minute) {
  if (minute < 0 || minute >= 1440) {
    return @"";
  }
  static NSDateFormatter *sFmt24 = nil;
  static NSDateFormatter *sFmt12 = nil;
  static NSDateFormatter *sFmtSystem = nil;
  static NSString *sLocaleID = nil;
  static NSCalendar *sCalendar = nil;
  @synchronized(tokenLock()) {
    NSTimeZone *gmt = [NSTimeZone timeZoneForSecondsFromGMT:0];
    NSLocale *current = [NSLocale currentLocale];
    NSString *localeID = current.localeIdentifier;
    if (sCalendar == nil) {
      sCalendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
      sCalendar.timeZone = gmt;
    }
    if (sFmt24 == nil) {
      sFmt24 = [[NSDateFormatter alloc] init];
      sFmt24.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
      sFmt24.timeZone = gmt;
      sFmt24.dateFormat = @"HH:mm";
    }
    if (sLocaleID == nil || ![sLocaleID isEqualToString:localeID]) {
      sLocaleID = [localeID copy];
      sFmt12 = [[NSDateFormatter alloc] init];
      sFmt12.locale = current;
      sFmt12.timeZone = gmt;
      sFmt12.dateFormat = @"h:mm a";
      sFmtSystem = [[NSDateFormatter alloc] init];
      sFmtSystem.locale = [NSLocale autoupdatingCurrentLocale];
      sFmtSystem.timeZone = gmt;
      sFmtSystem.timeStyle = NSDateFormatterShortStyle;
      sFmtSystem.dateStyle = NSDateFormatterNoStyle;
    }
    int cycle = gHourCycle;
    NSDateFormatter *fmt =
        cycle == 24 ? sFmt24 : (cycle == 12 ? sFmt12 : sFmtSystem);
    NSDateComponents *parts = [[NSDateComponents alloc] init];
    parts.year = 2026;
    parts.month = 1;
    parts.day = 1;
    parts.hour = minute / 60;
    parts.minute = minute % 60;
    NSDate *date = [sCalendar dateFromComponents:parts];
    if (date == nil) {
      return @"";
    }
    return [fmt stringFromDate:date];
  }
}

NSString *warmthSentence(long now, long maxv, const char *state, int full) {
  if (maxv < 0) {
    if (state != NULL && strcmp(state, "off") == 0) {
      return @"off, no max set";
    }
    return [NSString stringWithFormat:@"%ld, no max set", now];
  }
  if (state != NULL && strcmp(state, "off") == 0) {
    return [NSString stringWithFormat:@"off, max %ld", maxv];
  }
  if (full >= 0 && state != NULL && strcmp(state, "ramping") == 0) {
    return [NSString
        stringWithFormat:@"Warmth is at %ld%%, reaching %ld%% at %@", now,
                         maxv, clockString(full)];
  }
  if (full >= 0 && state != NULL && strcmp(state, "holding") == 0) {
    return [NSString stringWithFormat:@"Warmth is at %ld%%, holding the max at %@", now,
                                      clockString(full)];
  }
  if (now == maxv) {
    return [NSString stringWithFormat:@"Warmth is at %ld%%", now];
  }
  if (full >= 0 && state != NULL && strcmp(state, "idle") == 0) {
    return [NSString stringWithFormat:@"Warmth is at %ld%%, max %ld%%, Full at %@", now,
                                      maxv, clockString(full)];
  }
  return [NSString stringWithFormat:@"Warmth is at %ld%%, max %ld%%", now,
                                    maxv];
}
