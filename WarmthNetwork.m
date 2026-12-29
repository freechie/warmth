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
                             kWarmthSupportEmail];
      }
      return 2;
    }
    // The install ID is in use under another install secret, so the server
    // won't sell it from this Mac (patch review v5).
    if (stderrLine != NULL) {
      *stderrLine = [NSString
          stringWithFormat:@"this install ID already has a license under another install secret; "
                           @"contact %@ with warmth license id",
                           kWarmthSupportEmail];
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
    return @"This purchase covers 2 Macs.";
  }
  if ([error isEqual:@"grant"]) {
    return @"This license can't add a Mac.";
  }
  if ([error isEqual:@"code"]) {
    return @"That code was not accepted.";
  }
  if ([error isEqual:@"claimed"]) {
    return [NSString stringWithFormat:@"This Mac already has a license. Contact %@.", kWarmthSupportEmail];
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
