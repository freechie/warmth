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
#import <dlfcn.h>
#import <errno.h>
#import <fcntl.h>
#import <limits.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <readpassphrase.h>
#import <spawn.h>
#import <string.h>
#import <sys/socket.h>
#import <sys/stat.h>
#import <sys/un.h>
#import <unistd.h>

extern char **environ;

static NSString *appBinary(void) {
  char exe[PATH_MAX];
  uint32_t size = sizeof(exe);
  if (_NSGetExecutablePath(exe, &size) != 0) {
    return nil;
  }
  char resolved[PATH_MAX];
  if (realpath(exe, resolved) == NULL) {
    return nil;
  }
  NSString *dir = [NSString stringWithUTF8String:resolved].stringByDeletingLastPathComponent;
  NSFileManager *files = [NSFileManager defaultManager];
  NSString *const rel = @"Warmth.app/Contents/MacOS/warmth-swift";
  NSString *beside = [dir stringByAppendingPathComponent:rel];
  if ([files isExecutableFileAtPath:beside]) {
    return beside;
  }
  NSString *installed = [[dir stringByDeletingLastPathComponent]
      stringByAppendingPathComponent:rel];
  if ([files isExecutableFileAtPath:installed]) {
    return installed;
  }
  NSString *systemApp = [@"/Applications" stringByAppendingPathComponent:rel];
  if ([files isExecutableFileAtPath:systemApp]) {
    return systemApp;
  }
  NSString *userApp = [NSHomeDirectory()
      stringByAppendingPathComponent:[@"Applications" stringByAppendingPathComponent:rel]];
  if ([files isExecutableFileAtPath:userApp]) {
    return userApp;
  }
  return nil;
}

static pid_t startDaemon(void) {
  NSString *daemon = appBinary();
  if (daemon == nil) {
    return -1;
  }
  posix_spawnattr_t attr;
  posix_spawn_file_actions_t actions;
  pid_t pid = 0;
  if (posix_spawnattr_init(&attr) != 0) {
    return -1;
  }
  posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSID);
  if (posix_spawn_file_actions_init(&actions) != 0) {
    posix_spawnattr_destroy(&attr);
    return -1;
  }
  posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY,
                                   0);
  posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null",
                                   O_WRONLY, 0);
  posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null",
                                   O_WRONLY, 0);
  char *argv[] = {(char *)daemon.fileSystemRepresentation, NULL};
  int rc = posix_spawn(&pid, daemon.fileSystemRepresentation, &actions, &attr,
                       argv, environ);
  posix_spawn_file_actions_destroy(&actions);
  posix_spawnattr_destroy(&attr);
  return rc == 0 ? pid : -1;
}

static const int kReplyTimeout = 2;

static int talk(const char *line, char *reply, size_t cap) {
  if (reply == NULL || cap < 2) {
    return 1;
  }
  reply[0] = '\0';
  NSString *sock = [warmthSupportDir() stringByAppendingPathComponent:@kWarmthSocketName];
  const char *path = sock.fileSystemRepresentation;

  struct stat st;
  if (lstat(path, &st) < 0 || !S_ISSOCK(st.st_mode) || st.st_uid != getuid()) {
    return -1;
  }
  if (strlen(path) >= sizeof(((struct sockaddr_un *)0)->sun_path)) {
    snprintf(reply, cap, "socket path too long");
    return 1;
  }
  int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) {
    return -1;
  }

  int one = 1;
  setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
  struct timeval tv = {.tv_sec = 2, .tv_usec = 0};
  struct timeval replyTv = {.tv_sec = kReplyTimeout, .tv_usec = 0};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &replyTv, sizeof(replyTv));
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

  struct sockaddr_un addr;
  memset(&addr, 0, sizeof(addr));
  addr.sun_family = AF_UNIX;
  memcpy(addr.sun_path, path, strlen(path) + 1);

  while (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
    if (errno == EINTR) {
      continue;
    }
    close(fd);
    return -1;
  }
  uid_t peer = 0;
  gid_t gid = 0;
  if (getpeereid(fd, &peer, &gid) != 0 || peer != getuid()) {
    close(fd);
    return 1;
  }

  size_t len = strlen(line);
  size_t written = 0;
  while (written < len) {
    ssize_t n = write(fd, line + written, len - written);
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      close(fd);
      return 1;
    }
    if (n == 0) {
      close(fd);
      return 1;
    }
    written += (size_t)n;
  }

  size_t used = 0;
  char *nl = NULL;
  struct timespec nowTs, startTs;
  clock_gettime(CLOCK_MONOTONIC, &startTs);
  while (used < cap - 1) {
    clock_gettime(CLOCK_MONOTONIC, &nowTs);
    long long elapsedUs = (long long)(nowTs.tv_sec - startTs.tv_sec) * 1000000LL +
                          (nowTs.tv_nsec - startTs.tv_nsec) / 1000LL;
    long long remUs = (long long)kReplyTimeout * 1000000LL - elapsedUs;
    if (remUs <= 0) {
      close(fd);
      reply[0] = '\0';
      return 1;
    }
    struct timeval remTv = {.tv_sec = (time_t)(remUs / 1000000LL),
                            .tv_usec = (suseconds_t)(remUs % 1000000LL)};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &remTv, sizeof(remTv));
    ssize_t n = read(fd, reply + used, cap - 1 - used);
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      close(fd);
      reply[0] = '\0';
      return 1;
    }
    if (n == 0) {
      break;
    }
    used += (size_t)n;
    nl = memchr(reply, '\n', used);
    if (nl != NULL) {
      break;
    }
  }
  close(fd);
  if (used == 0) {
    reply[0] = '\0';
    return 1;
  }
  reply[used] = '\0';
  if (nl == NULL) {
    reply[0] = '\0';
    return 1;
  }
  if (memchr(reply, '\0', (size_t)(nl - reply)) != NULL) {
    reply[0] = '\0';
    return 1;
  }
  *nl = '\0';
  if (reply[0] == '\0' || strcmp(reply, "failed") == 0) {
    return 1;
  }
  return 0;
}

static int ask(const char *line, char *reply, size_t cap) {
  int sent = talk(line, reply, cap);
  if (sent != -1) {
    return sent;
  }
  pid_t pid = startDaemon();
  if (pid <= 0) {
    return -1;
  }
  for (int i = 0; i < 50; i++) {
    usleep(100000);
    sent = talk(line, reply, cap);
    if (sent != -1) {
      return sent;
    }
    int status = 0;
    if (waitpid(pid, &status, WNOHANG) == pid) {
      return talk(line, reply, cap);
    }
  }
  return -1;
}

static void printReply(const char *reply) {
  size_t len = strlen(reply);
  if (len > 0 && reply[len - 1] == '\n') {
    fputs(reply, stdout);
    return;
  }
  printf("%s\n", reply);
}

static int finishReply(int sent, const char *reply, const char *failText,
                       const char *unsupportedText) {
  if (sent == 0 && unsupportedText && strcmp(reply, "unsupported") == 0) {
    fprintf(stderr, "%s\n", unsupportedText);
    return 1;
  }
  if (sent == 0 && strcmp(reply, "approval") == 0) {
    fprintf(stderr, "Allow Warmth in Login Items\n");
    return 1;
  }
  if (sent == 0) {
    printReply(reply);
    return 0;
  }
  if (sent < 0) {
    fprintf(stderr, "failed to reach Warmth\n");
    return 1;
  }
  fprintf(stderr, "%s\n", failText);
  return 1;
}

static BOOL reapChild(pid_t pid) {
  int status = 0;
  while (waitpid(pid, &status, 0) < 0) {
    if (errno != EINTR) {
      return NO;
    }
  }
  return WIFEXITED(status) && WEXITSTATUS(status) == 0;
}

static int openSettings(const char *url) {
  pid_t opened = 0;
  char *argv[] = {"/usr/bin/open", (char *)url, NULL};
  if (posix_spawn(&opened, "/usr/bin/open", NULL, NULL, argv, environ) != 0) {
    fprintf(stderr, "could not open System Settings\n");
    return 1;
  }
  if (!reapChild(opened)) {
    fprintf(stderr, "could not open System Settings\n");
    return 1;
  }
  return 0;
}

static int printStatus(const char *reply) {
  long now = 0;
  long maxv = 0;
  long full = -1;
  char state[16];
  if (sscanf(reply, "%ld %ld %15s %ld", &now, &maxv, state, &full) != 4) {
    fprintf(stderr, "unexpected reply\n");
    return 1;
  }
  printf("%s\n", warmthSentence(now, maxv, state, (int)full).UTF8String);
  return 0;
}

static BOOL paidReply(const char *reply) {
  if (strcmp(reply, "locked") != 0) {
    return NO;
  }
  fprintf(stderr, "%s\n", rampOffer().UTF8String);
  return YES;
}

static void usage(void) {
  fprintf(stderr,
          "usage: warmth [0-100 | max 1-100 | ramp 8:30pm | schedule | "
          "clock | login | dark | tone | notifications | doctor | "
          "license | buy | -h]\n");
}

static void help(void) {
  printf(
      "warmth sets Night Shift warmth from the terminal and warms it up\n"
      "through the evening.\n"
      "\n"
      "Usage:\n"
      "  warmth                 Show the warmth, and when it reaches the max\n"
      "  warmth 40              Set warmth to 40 (1-100)\n"
      "  warmth 0               Turn Night Shift off\n"
      "  warmth max 60          Set the warmth the evening ramp climbs to\n"
      "  warmth ramp 8:30pm     Reach the max at 8:30 PM\n"
      "  warmth license         Show whether the ramp is unlocked\n"
      "  warmth license <code>  Redeem a 10-character join code, or save a token\n"
      "  warmth license id      Show this Mac's install ID, for support\n"
      "  warmth license secret [--replace]\n"
      "                         Enter the install secret support gave you\n"

      "  warmth buy             Buy a lifetime license for the ramp\n"
      "  warmth schedule        Show off, custom, or sunset\n"
      "  warmth schedule custom\n"
      "                         Use a Custom schedule\n"
      "  warmth clock           Show 12 or 24\n"
      "  warmth clock 24        Use 24-hour Full at\n"
      "  warmth login           Show whether Warmth opens at login\n"
      "  warmth login on        Open Warmth at login\n"
      "  warmth dark            Show whether Dark mode is on\n"
      "  warmth dark on         Turn Dark mode on\n"
      "  warmth tone            Show True Tone, or unsupported\n"
      "  warmth tone off        Turn True Tone off\n"
      "  warmth notifications\n"
      "                         Open Notification settings\n"
      "  warmth doctor          Check CoreBrightness, SkyLight, daemon, and license\n"
      "  warmth -h              Show this help\n"
      "\n"
      "License:\n"
      "  Setting a warmth is free. The evening ramp is paid: warmth max,\n"
      "  warmth ramp, and the climb to the max. warmth buy opens\n"
      "  checkout and saves the token. warmth license <code> redeems a\n"
      "  15-minute join code from another Mac (up to 2 Macs) or saves a token\n"
      "  you already have. warmth license secret reads a secret from\n"
      "  support from the keyboard (not shown) or one line of a pipe, never\n"
      "  the command line, saves it, and fetches the license. It won't\n"
      "  replace a secret this Mac already has without --replace.\n"
      "\n"
      "Evening ramp:\n"
      "  With a Custom schedule (warmth schedule custom), warmth starts\n"
      "  at 1 when the schedule begins and glides to the max. Full at is\n"
      "  the climax. With none set, the max arrives 8 hours from now, or\n"
      "  when the schedule ends if that is sooner. It then holds the max.\n"
      "  Sunset to Sunrise is left alone.\n"
      "\n"
      "  Setting a warmth below the max glides from there to the max. A\n"
      "  warmth above the max becomes the new max. With no max saved, the\n"
      "  first warmth you set becomes the max. During the schedule,\n"
      "  warmth 0 pauses the ramp until you set a warmth or the next\n"
      "  evening starts.\n"
      "\n"
      "Menu bar:\n"
      "  Warmth keeps an icon in the menu bar. Drag Color temperature\n"
      "  to adjust warmth live, or release Max to set the max. Type the Full at time, hour then minute.\n"
      "  24-hour hides AM/PM. The menu also has Dark mode, True Tone,\n"
      "  Night Shift Off, Custom, or Sunset, and Quit. Settings opens\n"
      "  Settings and About (with Warmth Pro and updates).\n"
      "  Control-Option-Command-Minus and Control-Option-Command-Equals lower\n"
      "  and raise warmth. The same controls are available from the\n"
      "  warmth command.\n"
      "\n"
      "Starting Warmth:\n"
      "  Schedule, clock, and warmth start Warmth when nothing is\n"
      "  listening. Plain warmth only reports, so it says Warmth isn't\n"
      "  running instead.\n"
      "\n"
      "Files, in ~/Library/Application Support/warmth:\n"
      "  warmthd.sock     How the command talks to Warmth\n"
      "  clock            12-hour or 24-hour for Full at\n"
      "Max, full, and menu sections live under\n"
      "  ~/Library/Application Support/io.github.freechie.warmth/\n");
}

// One line of input for `warmth license secret`: typed with echo off
// when stdin is a terminal, else the first line of the pipe. The secret is
// never an argument, which would leave it in shell history and ps.
enum {
  kSecretEmpty = 0,
  kSecretOK = 1,
  kSecretInvalid = 2,
};

static int readSecretLine(char *buf, size_t size) {
  if (isatty(STDIN_FILENO)) {
    if (readpassphrase("Install secret: ", buf, size, RPP_ECHO_OFF | RPP_REQUIRE_TTY) == NULL) {
      return kSecretEmpty;
    }
    return buf[0] != '\0' ? kSecretOK : kSecretEmpty;
  }
  size_t used = 0;
  int c;
  while ((c = getchar()) != EOF && c != '\n') {
    if (c == '\0' || used + 1 >= size) {
      return kSecretInvalid;
    }
    buf[used++] = (char)c;
  }
  buf[used] = '\0';
  return used > 0 ? kSecretOK : kSecretEmpty;
}

static void wipe(char *buf, size_t size) {
  volatile char *p = buf;
  while (size-- > 0) {
    *p++ = 0;
  }
}

static int licenseSecret(BOOL replace) {
  char line[256];
  int got = readSecretLine(line, sizeof(line));
  NSString *value = got == kSecretOK ? [NSString stringWithUTF8String:line] : nil;
  wipe(line, sizeof(line));
  if (got == kSecretInvalid) {
    fprintf(stderr, "that isn't an install secret (64 hexadecimal characters)\n");
    return 1;
  }
  if (value == nil) {
    fprintf(stderr, "no install secret was entered\n");
    return 1;
  }
  NSString *err = nil;
  if (!rampSaveInstallSecret(value, replace, &err)) {
    fprintf(stderr, "%s\n", (err != nil ? err : @"couldn't save the install secret").UTF8String);
    return 1;
  }
  printf("Saved the install secret\n");
  NSString *out = nil;
  err = nil;
  int fetched = rampTakeLicenseUpdate(&out, &err);
  if (fetched == 0) {
    if (out != nil) {
      printf("%s\n", out.UTF8String);
    }
    return 0;
  }
  if (fetched == 2) {
    fprintf(stderr, "%s\n", (err != nil ? err : @"could not save the license").UTF8String);
    return 1;
  }
  fprintf(stderr,
          "No license came with this secret yet. Check that support has this Mac's\n"
          "install ID (warmth license id), or run warmth license secret --replace\n"
          "again once support confirms.\n");
  return 1;
}

static int doctorCheckMethod(Class cls, SEL sel, const char *expected, const char *label) {
  Method method = class_getInstanceMethod(cls, sel);
  const char *actual = method != NULL ? method_getTypeEncoding(method) : NULL;
  if (actual != NULL && strcmp(actual, expected) == 0) {
    return 0;
  }
  printf("  FAIL %s (expected %s, got %s)\n", label, expected,
         actual != NULL ? actual : "missing");
  return 1;
}

static int runDoctor(void) {
  int failed = 0;
  NSString *os = NSProcessInfo.processInfo.operatingSystemVersionString;
  printf("macOS: %s (arm64)\n", os.UTF8String);

  Class cb = NSClassFromString(@"CBBlueLightClient");
  if (cb == Nil) {
    printf("CBBlueLightClient: FAIL (class missing)\n");
    failed++;
  } else {
    int bad = 0;
    bad += doctorCheckMethod(cb, @selector(setStrength:commit:), kCBSetStrengthEncoding, "setStrength:commit:");
    bad += doctorCheckMethod(cb, @selector(setEnabled:), kCBSetEnabledEncoding, "setEnabled:");
    bad += doctorCheckMethod(cb, @selector(getStrength:), kCBGetStrengthEncoding, "getStrength:");
    bad += doctorCheckMethod(cb, @selector(getBlueLightStatus:), kCBGetStatusEncoding, "getBlueLightStatus:");
    bad += doctorCheckMethod(cb, @selector(setMode:), kCBSetModeEncoding, "setMode:");
    bad += doctorCheckMethod(cb, @selector(setSchedule:), kCBSetScheduleEncoding, "setSchedule:");
    if (bad == 0) {
      printf("CBBlueLightClient: ok\n");
    } else {
      printf("CBBlueLightClient: FAIL (%d mismatch%s)\n", bad, bad == 1 ? "" : "es");
      failed++;
    }
  }

  Class tt = NSClassFromString(@"CBTrueToneClient");
  if (tt == Nil) {
    printf("CBTrueToneClient: unavailable\n");
  } else {
    int bad = 0;
    bad += doctorCheckMethod(tt, @selector(supported), kCBTrueToneBoolGetterEncoding, "supported");
    bad += doctorCheckMethod(tt, @selector(available), kCBTrueToneBoolGetterEncoding, "available");
    bad += doctorCheckMethod(tt, @selector(enabled), kCBTrueToneBoolGetterEncoding, "enabled");
    bad += doctorCheckMethod(tt, @selector(setEnabled:), kCBTrueToneSetEnabledEncoding, "setEnabled:");
    if (bad == 0) {
      printf("CBTrueToneClient: ok\n");
    } else {
      printf("CBTrueToneClient: FAIL (%d mismatch%s)\n", bad, bad == 1 ? "" : "es");
      failed++;
    }
  }

  void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
  if (sl == NULL) {
    printf("SkyLight: FAIL (framework unavailable)\n");
    failed++;
  } else {
    const char *syms[] = {
      "SLSGetAppearanceThemeLegacy",
      "SLSSetAppearanceThemeLegacy",
      "SLSSetAppearanceThemeSwitchesAutomatically",
    };
    int missing = 0;
    for (size_t i = 0; i < sizeof(syms) / sizeof(syms[0]); i++) {
      if (dlsym(sl, syms[i]) == NULL) {
        printf("  FAIL %s (missing)\n", syms[i]);
        missing++;
      }
    }
    dlclose(sl);
    if (missing == 0) {
      printf("SkyLight: ok\n");
    } else {
      printf("SkyLight: FAIL (%d missing)\n", missing);
      failed++;
    }
  }

  NSString *bin = appBinary();
  printf("app: %s\n", bin != nil ? bin.UTF8String : "not found");

  char reply[64] = {0};
  int daemonRC = talk("status\n", reply, sizeof(reply));
  if (daemonRC == 0) {
    printf("daemon: running (%s)\n", reply);
  } else if (daemonRC > 0) {
    printf("daemon: running (error: %s)\n", reply[0] ? reply : "failed");
  } else {
    printf("daemon: not running\n");
  }

  if (rampPaidLicensed()) {
    NSString *until = rampLicenseUntil();
    if ([until isEqualToString:@"9999-12-31"]) {
      printf("license: paid (lifetime)\n");
    } else {
      printf("license: paid (until %s)\n", until != nil ? until.UTF8String : "unknown");
    }
  } else if (rampTrialActive()) {
    printf("license: trial (%d days left)\n", rampTrialDaysLeft());
  } else {
    printf("license: unlicensed\n");
  }

  NSString *origin = rampServerOrigin();
  printf("server: %s\n", origin != nil ? origin.UTF8String : "not configured");

  return failed == 0 ? 0 : 1;
}

static int runOptionCommand(int argc, const char *argv[], const char *cmd,
                            const char *const *allowed, size_t allowedCount,
                            const char *usageMsg, const char *failMsg,
                            const char *unsupportedMsg) {
  if (argc == 3) {
    BOOL ok = NO;
    for (size_t i = 0; i < allowedCount; i++) {
      if (strcmp(argv[2], allowed[i]) == 0) {
        ok = YES;
        break;
      }
    }
    if (!ok) {
      fprintf(stderr, "%s\n", usageMsg);
      return 1;
    }
  }
  char line[32];
  char reply[64];
  snprintf(line, sizeof(line), "%s%s%s\n", cmd, argc == 2 ? "" : " ",
           argc == 2 ? "" : argv[2]);
  char readFail[64];
  snprintf(readFail, sizeof(readFail), "failed to read %s", cmd);
  return finishReply(ask(line, reply, sizeof(reply)), reply,
                     argc == 2 ? readFail : failMsg, unsupportedMsg);
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    readHourCycle();
    if (argc == 1) {
      char reply[64];
      int sent = talk("status\n", reply, sizeof(reply));
      if (sent == 0) {
        return printStatus(reply);
      }
      fprintf(stderr, sent < 0 ? "Warmth isn't running\n"
                                 "Open Warmth.app, or set a warmth with warmth <0-100>\n"
                               : "failed to reach Warmth\n");
      return 1;
    }

    if (argc == 2 &&
        (strcmp(argv[1], "-h") == 0 || strcmp(argv[1], "--help") == 0 ||
         strcmp(argv[1], "help") == 0)) {
      help();
      return 0;
    }

    if (argc == 3 && strcmp(argv[1], "license") == 0 && strcmp(argv[2], "id") == 0) {
      NSString *installID = rampInstallID();
      if (installID == nil) {
        fprintf(stderr, "could not read the install ID in %s; it was left as is\n",
                rampInstallIDPath().fileSystemRepresentation);
        return 1;
      }
      printf("%s\n", installID.UTF8String);
      return 0;
    }

    // A license moves to a new install ID only through support, who check
    // the purchase first: install IDs aren't secret (patch review v2, R1).
    if ((argc == 3 || argc == 4) && strcmp(argv[1], "license") == 0 &&
        strcmp(argv[2], "rebind") == 0) {
      fprintf(stderr,
              "To move a license to this Mac, contact support with the email you paid with\n"
              "and this Mac's install ID (warmth license id).\n");
      return 1;
    }

    if (argc >= 3 && strcmp(argv[1], "license") == 0 && strcmp(argv[2], "secret") == 0) {
      if (argc == 3) {
        return licenseSecret(NO);
      }
      if (argc == 4 && strcmp(argv[3], "--replace") == 0) {
        return licenseSecret(YES);
      }
      fprintf(stderr,
              "warmth license secret takes no value: it reads the secret from the\n"
              "keyboard or a pipe, so it stays out of shell history and ps.\n"
              "usage: warmth license secret [--replace] < file\n");
      return 1;
    }

    if ((argc == 2 || argc == 3) && strcmp(argv[1], "license") == 0) {
      if (argc == 3) {
        NSString *token = [@(argv[2]) stringByTrimmingCharactersInSet:
                                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        NSString *out = nil;
        NSString *err = nil;
        int saved = rampSeatCodeWellFormed(token)
                        ? (rampRedeemSeatCode(token, &out, &err) == 0 ? 0 : 1)
                        : rampInstallReported(token, &out, &err);
        if (out != nil) {
          printf("%s\n", out.UTF8String);
        }
        if (err != nil) {
          fprintf(stderr, "%s\n", err.UTF8String);
        }
        return saved;
      }
      if (rampPaidLicensed()) {
        NSString *until = rampLicenseUntil();
        if (until != nil) {
          printf("Ramp is unlocked through %s\n", until.UTF8String);
        } else {
          printf("Ramp is unlocked\n");
        }
        return 0;
      }
      NSString *until = rampTrialUntil();
      if (until != nil) {
        int days = rampTrialDaysLeft();
        if (days > 0) {
          printf("Free trial: %d %s left (through %s)\n",
                 days, days == 1 ? "day" : "days", until.UTF8String);
          return 0;
        }
      }
      fprintf(stderr, "%s\n", rampOffer().UTF8String);
      return 1;
    }

    if (argc == 2 && strcmp(argv[1], "buy") == 0) {
      NSString *url = nil;
      NSString *out = nil;
      NSString *err = nil;
      int step = rampBeginPurchase(&url, &out, &err);
      if (step == kWarmthRampOK) {
        if (out != nil) {
          printf("%s\n", out.UTF8String);
        }
        if (err != nil) {
          fprintf(stderr, "%s\n", err.UTF8String);
        }
        return 0;
      }
      if (step != kWarmthRampOpenCheckout || url == nil) {
        fprintf(stderr, "%s\n", (err != nil ? err : @"could not open checkout").UTF8String);
        return 1;
      }
      NSURL *page = rampPurchasePage(url);
      if (page == nil) {
        fprintf(stderr, "could not open checkout\n");
        return 1;
      }
      // The checked text, which page prints back exactly. It starts with
      // "https://", so open never reads it as an option. Held in a local that
      // ARC keeps to the end of the scope, so the C string stays valid
      // through printf and open.
      NS_VALID_UNTIL_END_OF_SCOPE NSString *pageString = page.absoluteString;
      const char *pageText = pageString.UTF8String;
      printf("%s\n", pageText);
      fflush(stdout);
      pid_t opened = 0;
      char *openArgv[] = {"/usr/bin/open", (char *)pageText, NULL};
      if (posix_spawn(&opened, "/usr/bin/open", NULL, NULL, openArgv, environ) != 0) {
        fprintf(stderr, "could not open checkout\n");
        return 1;
      }
      if (!reapChild(opened)) {
        fprintf(stderr, "could not open checkout\n");
        return 1;
      }
      for (int i = 0; i < 90; i++) {
        sleep(2);
        int got = rampTakeLicenseUpdate(&out, &err);
        if (got == kWarmthRampOK) {
          if (out != nil) {
            printf("%s\n", out.UTF8String);
          }
          if (err != nil) {
            fprintf(stderr, "%s\n", err.UTF8String);
          }
          return 0;
        }
        if (got == kWarmthRampError) {
          fprintf(stderr, "%s\n", (err != nil ? err : @"could not save the license").UTF8String);
          return 1;
        }
      }
      fprintf(stderr, "checkout did not finish\n");
      return 1;
    }

    if (argc == 3 && strcmp(argv[1], "max") == 0) {
      long value = 0;
      if (!parseNumber(argv[2], 1, 100, &value)) {
        usage();
        return 1;
      }
      char line[32];
      char reply[64];
      snprintf(line, sizeof(line), "max %ld\n", value);
      int sent = ask(line, reply, sizeof(reply));
      if (sent == 0 && paidReply(reply)) {
        return 1;
      }
      if (sent == 0) {
        printf("max %s\n", reply);
        return 0;
      }
      if (sent < 0) {
        fprintf(stderr, "failed to reach Warmth\n");
        return 1;
      }
      fprintf(stderr, "failed to set max\n");
      return 1;
    }

    if ((argc == 3 || argc == 4) && strcmp(argv[1], "ramp") == 0) {
      NSString *first = [NSString stringWithUTF8String:argv[2]];
      NSString *when = first;
      if (argc == 4) {
        NSString *second = [NSString stringWithUTF8String:argv[3]];
        when = first != nil && second != nil
                   ? [NSString stringWithFormat:@"%@ %@", first, second]
                   : nil;
      }
      int minute = 0;
      if (when == nil || !parseClockText(when, &minute)) {
        fprintf(stderr, "use a time like 8:30 PM\n");
        return 1;
      }
      char line[32];
      char reply[64];
      snprintf(line, sizeof(line), "ramp %d\n", minute);
      int sent = ask(line, reply, sizeof(reply));
      if (sent == 0 && paidReply(reply)) {
        return 1;
      }
      if (sent == 0) {
        long saved = 0;
        if (parseNumber(reply, 0, 1439, &saved) && saved == minute) {
          printf("Full at %s\n", clockString(minute).UTF8String);
          return 0;
        }
      }
      if (sent < 0) {
        fprintf(stderr, "failed to reach Warmth\n");
        return 1;
      }
      fprintf(stderr, "failed to set the time\n");
      return 1;
    }

    if (argc == 2 && strcmp(argv[1], "doctor") == 0) {
      return runDoctor();
    }

    if (argc == 2 && strcmp(argv[1], "notifications") == 0) {
      printf("Notifications for Warmth\n");
      return openSettings(
          "x-apple.systempreferences:com.apple.Notifications-Settings.extension");
    }

    static const char *const kScheduleArgs[] = {"off", "custom", "sunset"};
    static const char *const kClockArgs[] = {"12", "24"};
    static const char *const kOnOffArgs[] = {"on", "off"};
    if ((argc == 2 || argc == 3) && strcmp(argv[1], "schedule") == 0) {
      return runOptionCommand(argc, argv, "schedule", kScheduleArgs, 3,
                              "use off, custom, or sunset",
                              "failed to set the schedule", NULL);
    }
    if ((argc == 2 || argc == 3) && strcmp(argv[1], "clock") == 0) {
      return runOptionCommand(argc, argv, "clock", kClockArgs, 2,
                              "use 12 or 24", "failed to set the clock", NULL);
    }
    if ((argc == 2 || argc == 3) && strcmp(argv[1], "login") == 0) {
      return runOptionCommand(argc, argv, "login", kOnOffArgs, 2,
                              "use on or off", "failed to set login", NULL);
    }
    if ((argc == 2 || argc == 3) && strcmp(argv[1], "dark") == 0) {
      return runOptionCommand(argc, argv, "dark", kOnOffArgs, 2,
                              "use on or off", "failed to set Dark mode", NULL);
    }
    if ((argc == 2 || argc == 3) && strcmp(argv[1], "tone") == 0) {
      return runOptionCommand(argc, argv, "tone", kOnOffArgs, 2,
                              "use on or off", "failed to set True Tone",
                              argc == 3 ? "True Tone is unavailable" : NULL);
    }

    if (argc != 2) {
      usage();
      return 1;
    }
    long value = 0;
    if (!parseNumber(argv[1], 0, 100, &value)) {
      usage();
      return 1;
    }

    char line[16];
    char reply[64];
    snprintf(line, sizeof(line), "%ld\n", value);
    int sent = ask(line, reply, sizeof(reply));
    if (sent == 0) {
      printf("%s\n", reply);
      return 0;
    }
    fprintf(stderr, sent < 0 ? "failed to reach Warmth\n"
                             : "failed to set Night Shift\n");
    return 1;
  }
}
