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

#import "../Warmth.h"
#import "CNightshift/MenuBridge.h"

#import <dlfcn.h>
#import <objc/runtime.h>
#import <string.h>

static BOOL (*sGetAppearanceTheme)(void);
static void (*sSetAppearanceTheme)(BOOL theme);
static void (*sSetAppearanceAuto)(BOOL automatic);

static void loadSkyLightSymbols(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    sGetAppearanceTheme = (BOOL (*)(void))dlsym(RTLD_DEFAULT, "SLSGetAppearanceThemeLegacy");
    sSetAppearanceTheme = (void (*)(BOOL))dlsym(RTLD_DEFAULT, "SLSSetAppearanceThemeLegacy");
    sSetAppearanceAuto =
        (void (*)(BOOL))dlsym(RTLD_DEFAULT, "SLSSetAppearanceThemeSwitchesAutomatically");
  });
}

@interface CBBlueLightClient (NightshiftMenu)
- (BOOL)setMode:(int)mode;
- (BOOL)setSchedule:(const BLSchedule *)schedule;
@end

@interface CBTrueToneClient : NSObject
- (BOOL)supported;
- (BOOL)available;
- (BOOL)enabled;
- (BOOL)setEnabled:(BOOL)enabled;
@end

static BOOL encodingMatches(id object, SEL sel, const char *expected) {
  if (object == nil || sel == NULL || expected == NULL) {
    return NO;
  }
  Method method = class_getInstanceMethod([object class], sel);
  const char *encoding = method == NULL ? NULL : method_getTypeEncoding(method);
  return encoding != NULL && strcmp(encoding, expected) == 0;
}

BOOL nsSwiftSetMode(CBBlueLightClient *client, int mode) {
  if (client == nil || (mode != 0 && mode != 1 && mode != 2)) {
    return NO;
  }
  if (!encodingMatches(client, @selector(setMode:), kCBSetModeEncoding)) {
    return NO;
  }
  return [client setMode:mode];
}

// The runtime method takes a pointer to { {int,int} from; {int,int} to }.
// The encoding is checked so a different layout is refused instead of written.
BOOL nsSwiftSetSchedule(CBBlueLightClient *client, int fromMinute, int toMinute) {
  if (client == nil || fromMinute < 0 || fromMinute >= 1440 || toMinute < 0 || toMinute >= 1440) {
    return NO;
  }
  if (!encodingMatches(client, @selector(setSchedule:), kCBSetScheduleEncoding)) {
    return NO;
  }
  BLSchedule schedule = {
    .from = { fromMinute / 60, fromMinute % 60 },
    .to = { toMinute / 60, toMinute % 60 },
  };
  return [client setSchedule:&schedule];
}

static CBTrueToneClient *toneClient(void) {
  static CBTrueToneClient *client = nil;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    Class cls = NSClassFromString(@"CBTrueToneClient");
    if (cls == Nil) {
      return;
    }
    CBTrueToneClient *candidate = [[cls alloc] init];
    if (candidate != nil &&
        encodingMatches(candidate, @selector(supported), kCBTrueToneBoolGetterEncoding) &&
        encodingMatches(candidate, @selector(available), kCBTrueToneBoolGetterEncoding) &&
        encodingMatches(candidate, @selector(enabled), kCBTrueToneBoolGetterEncoding) &&
        encodingMatches(candidate, @selector(setEnabled:), kCBTrueToneSetEnabledEncoding)) {
      client = candidate;
    }
  });
  return client;
}

BOOL nsSwiftReadTrueTone(BOOL *enabled) {
  CBTrueToneClient *client = toneClient();
  if (client == nil || ![client supported] || ![client available]) {
    return NO;
  }
  if (enabled != NULL) {
    *enabled = [client enabled];
  }
  return YES;
}

BOOL nsSwiftSetTrueTone(BOOL on) {
  CBTrueToneClient *client = toneClient();
  if (client == nil || ![client supported] || ![client available]) {
    return NO;
  }
  return [client setEnabled:on];
}

BOOL nsSwiftDarkMode(void) {
  loadSkyLightSymbols();
  return sGetAppearanceTheme != NULL && sGetAppearanceTheme();
}

void nsSwiftSetDarkMode(BOOL on) {
  loadSkyLightSymbols();
  if (sSetAppearanceTheme == NULL) {
    return;
  }
  if (sSetAppearanceAuto != NULL) {
    sSetAppearanceAuto(NO);
  }
  sSetAppearanceTheme(on);
}
