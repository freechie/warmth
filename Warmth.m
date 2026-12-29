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
#import "WarmthLogic.h"
#import <objc/runtime.h>
#import <dlfcn.h>
#import <stdlib.h>
#import <string.h>
#import <errno.h>
#import <fcntl.h>
#import <math.h>
#import <sys/stat.h>
#import <time.h>
#import <unistd.h>

#if !defined(__arm64__)
#error "Warmth CoreBrightness ObjC type encodings require arm64"
#endif

static BOOL methodMatches(id client, SEL sel, const char *expected) {
  Method method = class_getInstanceMethod([client class], sel);
  const char *encoding = method ? method_getTypeEncoding(method) : NULL;
  return encoding != NULL && strcmp(encoding, expected) == 0;
}

static BOOL classMethodMatches(Class cls, SEL sel, const char *expected) {
  Method method = class_getInstanceMethod(cls, sel);
  const char *encoding = method ? method_getTypeEncoding(method) : NULL;
  return encoding != NULL && strcmp(encoding, expected) == 0;
}

NSString *warmthFrameworkDiagnostics(void) {
  NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithCapacity:3];

  Class cb = NSClassFromString(@"CBBlueLightClient");
  if (cb == Nil) {
    [lines addObject:@"CBBlueLightClient: FAIL (class missing)"];
  } else {
    int bad = 0;
    if (!classMethodMatches(cb, @selector(setStrength:commit:), kCBSetStrengthEncoding)) bad++;
    if (!classMethodMatches(cb, @selector(setEnabled:), kCBSetEnabledEncoding)) bad++;
    if (!classMethodMatches(cb, @selector(getStrength:), kCBGetStrengthEncoding)) bad++;
    if (!classMethodMatches(cb, @selector(getBlueLightStatus:), kCBGetStatusEncoding)) bad++;
    if (!classMethodMatches(cb, @selector(setMode:), kCBSetModeEncoding)) bad++;
    if (!classMethodMatches(cb, @selector(setSchedule:), kCBSetScheduleEncoding)) bad++;
    if (bad == 0) {
      [lines addObject:@"CBBlueLightClient: ok"];
    } else {
      [lines addObject:[NSString stringWithFormat:@"CBBlueLightClient: FAIL (%d mismatch%s)",
                                                  bad, bad == 1 ? "" : "es"]];
    }
  }

  Class tt = NSClassFromString(@"CBTrueToneClient");
  if (tt == Nil) {
    [lines addObject:@"CBTrueToneClient: unavailable"];
  } else {
    int bad = 0;
    if (!classMethodMatches(tt, @selector(supported), kCBTrueToneBoolGetterEncoding)) bad++;
    if (!classMethodMatches(tt, @selector(available), kCBTrueToneBoolGetterEncoding)) bad++;
    if (!classMethodMatches(tt, @selector(enabled), kCBTrueToneBoolGetterEncoding)) bad++;
    if (!classMethodMatches(tt, @selector(setEnabled:), kCBTrueToneSetEnabledEncoding)) bad++;
    if (bad == 0) {
      [lines addObject:@"CBTrueToneClient: ok"];
    } else {
      [lines addObject:[NSString stringWithFormat:@"CBTrueToneClient: FAIL (%d mismatch%s)",
                                                  bad, bad == 1 ? "" : "es"]];
    }
  }

  void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
  if (sl == NULL) {
    [lines addObject:@"SkyLight: FAIL (framework unavailable)"];
  } else {
    const char *syms[] = {
      "SLSGetAppearanceThemeLegacy",
      "SLSSetAppearanceThemeLegacy",
      "SLSSetAppearanceThemeSwitchesAutomatically",
    };
    int missing = 0;
    for (size_t i = 0; i < sizeof(syms) / sizeof(syms[0]); i++) {
      if (dlsym(sl, syms[i]) == NULL) {
        missing++;
      }
    }
    dlclose(sl);
    if (missing == 0) {
      [lines addObject:@"SkyLight: ok"];
    } else {
      [lines addObject:[NSString stringWithFormat:@"SkyLight: FAIL (%d missing)", missing]];
    }
  }

  return [lines componentsJoinedByString:@"\n"];
}

NSString *const kWarmthSupportEmail = @"jrm90@me.com";

NSString *warmthSupportDir(void) {
  return [NSHomeDirectory()
      stringByAppendingPathComponent:@"Library/Application Support/warmth"];
}

BOOL warmthEnsureSupportDir(void) {
  if (![[NSFileManager defaultManager] createDirectoryAtPath:warmthSupportDir()
                                 withIntermediateDirectories:YES
                                                  attributes:@{NSFilePosixPermissions : @(S_IRWXU)}
                                                       error:NULL]) {
    return NO;
  }
  return chmod(warmthSupportDir().fileSystemRepresentation, S_IRWXU) == 0;
}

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

BOOL warmthWriteSupportFileAtomic(NSString *path, NSString *text) {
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

BOOL warmthCreateSupportFileOnce(NSString *name, NSString *text, BOOL *exists) {
  *exists = NO;
  if (text == nil || !warmthEnsureSupportDir()) {
    return NO;
  }
  NSString *path = [warmthSupportDir() stringByAppendingPathComponent:name];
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

NSString *warmthReadSupportFile(NSString *name) {
  return [[NSString stringWithContentsOfFile:[warmthSupportDir()
                                                 stringByAppendingPathComponent:name]
                                     encoding:NSUTF8StringEncoding
                                        error:NULL]
      stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

// The trimmed text of a support file that must not be replaced: the file's
// text when valid, make()'s when there was no file (created now), else nil.
NSString *warmthReadOrCreateOnce(NSString *name, BOOL (^valid)(NSString *),
                                 NSString * (^make)(void)) {
  NSString *path = [warmthSupportDir() stringByAppendingPathComponent:name];
  for (int attempt = 0; attempt < 2; attempt++) {
    NSString *text = warmthReadSupportFile(name);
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
    if (warmthCreateSupportFileOnce(name, created, &exists)) {
      return created;
    }
    if (!exists) {
      return nil;
    }
    // Another process created it first: read theirs.
  }
  return nil;
}

BOOL warmthParseUTCDay(NSString *day, time_t *out) {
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

NSString *warmthFormatUTCDay(time_t t) {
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

static id clockLock(void) {
  static NSObject *lock = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    lock = [[NSObject alloc] init];
  });
  return lock;
}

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
    @synchronized(clockLock()) {
      gHourCycle = cycle;
    }
  }
}
#endif

BOOL hourCycleIs24(void) {
  int cycle;
  @synchronized(clockLock()) {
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
  @synchronized(clockLock()) {
    if ([text hasPrefix:@"24"]) {
      gHourCycle = 24;
    } else if ([text hasPrefix:@"12"]) {
      gHourCycle = 12;
    } else {
      gHourCycle = 0;
    }
  }
}

BOOL writeHourCycle(int cycle) {
  if (cycle != 12 && cycle != 24) {
    return NO;
  }
  if (!warmthEnsureSupportDir()) {
    return NO;
  }
  NSString *text = [NSString stringWithFormat:@"%d\n", cycle];
  if (!warmthWriteSupportFileAtomic(clockPath(), text)) {
    return NO;
  }
  @synchronized(clockLock()) {
    gHourCycle = cycle;
  }
  return YES;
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
  NSString *saved = checkedOrigin(warmthReadSupportFile(@"server"));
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

NSString *clockString(int minute) {
  if (minute < 0 || minute >= 1440) {
    return @"";
  }
  static NSDateFormatter *sFmt24 = nil;
  static NSDateFormatter *sFmt12 = nil;
  static NSDateFormatter *sFmtSystem = nil;
  static NSString *sLocaleID = nil;
  static NSCalendar *sCalendar = nil;
  @synchronized(clockLock()) {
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
  if (state != NULL && strcmp(state, "paused") == 0) {
    return [NSString stringWithFormat:@"Warmth is at %ld%%, ramp paused", now];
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
