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

#import <Foundation/Foundation.h>
#import <time.h>

extern NSString *const kWarmthSupportEmail;

BOOL warmthEnsureSupportDir(void);
BOOL warmthWriteSupportFileAtomic(NSString *path, NSString *text);
BOOL warmthCreateSupportFileOnce(NSString *name, NSString *text, BOOL *exists);
NSString *warmthReadSupportFile(NSString *name);
NSString *warmthReadOrCreateOnce(NSString *name, BOOL (^valid)(NSString *),
                                 NSString * (^make)(void));
BOOL warmthParseUTCDay(NSString *day, time_t *out);
NSString *warmthFormatUTCDay(time_t t);
