// Included by aven_engine.mm. All operations and notifications run on the UI
// sequence. A scope binds a single host and regular Aven profile.
namespace {

NSString* ReplicaDigest(NSString* text) {
  NSData* bytes = [text dataUsingEncoding:NSUTF8StringEncoding];
  unsigned char digest[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(bytes.bytes, static_cast<CC_LONG>(bytes.length), digest);
  return base::SysUTF8ToNSString(base::HexEncode(digest));
}

bool ReplicaText(NSString* text, bool name) {
  if (!text || text.length > 4096 || (name && !text.length))
    return false;
  constexpr std::u16string_view separators = u"()<>@:/[]?={}";
  for (NSUInteger i = 0; i < text.length; ++i) {
    unichar c = [text characterAtIndex:i];
    if (c <= 32 || c >= 127 || c == '"' || c == ',' || c == ';' || c == '\\' ||
        (name && separators.find(c) != std::u16string_view::npos))
      return false;
  }
  return true;
}

using ReplicaMap = NSMutableDictionary<NSString*, NSHTTPCookie*>;
using ReplicaKeys = NSMutableSet<NSString*>;

// WebKit's public store cannot represent every Chromium cookie. Limit the
// intersection to exact-host root cookies with explicit strict/lax semantics.
// Treat unrepresentable rows as exclusions, never as evidence of a logout.
// Foundation parses version 0 and WebKit reads the same row back as version 1.
bool EligibleReplica(NSHTTPCookie* item, NSString* host) {
  if (![item.domain isEqual:host] || ![item.path isEqual:@"/"] ||
      !item.secure || !item.HTTPOnly || item.portList.count ||
      item.version > 1 || (item.sessionOnly != (item.expiresDate == nil)) ||
      (item.expiresDate && item.expiresDate.timeIntervalSinceNow <= 0) ||
      !([item.sameSitePolicy isEqual:NSHTTPCookieSameSiteLax] ||
        [item.sameSitePolicy isEqual:NSHTTPCookieSameSiteStrict]) ||
      !ReplicaText(item.name, true) || !ReplicaText(item.value, false))
    return false;
  static NSSet* fields = [NSSet setWithArray:@[
    @"Name", @"Value", @"Domain", @"Path", @"Secure", @"HttpOnly", @"SameSite",
    @"Expires", @"Discard", @"Created", @"Version"
  ]];
  for (NSString* field in item.properties) {
    if (![fields containsObject:field])
      return false;
  }
  return true;
}

std::unique_ptr<net::CanonicalCookie> ChromiumReplica(NSHTTPCookie* item,
                                                      const GURL& url) {
  const auto now = base::Time::Now();
  const auto expiry = item.expiresDate
                          ? base::Time::FromSecondsSinceUnixEpoch(
                                floor(item.expiresDate.timeIntervalSince1970))
                          : base::Time();
  auto cookie = net::CanonicalCookie::CreateSanitizedCookie(
      url, base::SysNSStringToUTF8(item.name),
      base::SysNSStringToUTF8(item.value), "", "/", now, expiry, now, true,
      true,
      [item.sameSitePolicy isEqual:NSHTTPCookieSameSiteLax]
          ? net::CookieSameSite::LAX_MODE
          : net::CookieSameSite::STRICT_MODE,
      net::COOKIE_PRIORITY_DEFAULT, std::nullopt, nullptr);
  if (!cookie || cookie->ExpiryDate() != expiry ||
      cookie->Value() != base::SysNSStringToUTF8(item.value) ||
      cookie->Name() != base::SysNSStringToUTF8(item.name))
    return nullptr;
  return cookie;
}

NSHTTPCookie* AppleReplica(const net::CanonicalCookie& cookie, NSURL* url) {
  if (!cookie.SecureAttribute() || !cookie.IsHttpOnly() ||
      cookie.IsPartitioned() ||
      cookie.SourceScheme() != net::CookieSourceScheme::kSecure ||
      cookie.SourcePort() != 443 || !cookie.IsHostCookie() ||
      cookie.Priority() != net::COOKIE_PRIORITY_DEFAULT ||
      (cookie.SameSite() != net::CookieSameSite::LAX_MODE &&
       cookie.SameSite() != net::CookieSameSite::STRICT_MODE))
    return nil;
  NSString* name = base::SysUTF8ToNSString(cookie.Name());
  NSString* value = base::SysUTF8ToNSString(cookie.Value());
  if (!ReplicaText(name, true) || !ReplicaText(value, false))
    return nil;
  NSString* policy =
      cookie.SameSite() == net::CookieSameSite::LAX_MODE ? @"Lax" : @"Strict";
  NSString* line = [NSString
      stringWithFormat:@"%@=%@; Path=/; Secure; HttpOnly; SameSite=%@", name,
                       value, policy];
  if (cookie.IsPersistent()) {
    NSDateFormatter* formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    formatter.dateFormat = @"EEE, dd MMM yyyy HH:mm:ss 'GMT'";
    NSString* expires =
        [formatter stringFromDate:cookie.ExpiryDate().ToNSDate()];
    line = [line stringByAppendingFormat:@"; Expires=%@", expires];
  }
  NSArray* rows =
      [NSHTTPCookie cookiesWithResponseHeaderFields:@{@"Set-Cookie" : line}
                                             forURL:url];
  NSHTTPCookie* item = rows.firstObject;
  if (rows.count != 1 || !EligibleReplica(item, url.host) ||
      ![item.name isEqual:name] || ![item.value isEqual:value] ||
      ![item.sameSitePolicy isEqual:policy.lowercaseString] ||
      item.sessionOnly == cookie.IsPersistent() ||
      (cookie.IsPersistent() &&
       item.expiresDate.timeIntervalSince1970 !=
           floor(cookie.ExpiryDate().InSecondsFSinceUnixEpoch())))
    return nil;
  return item;
}

NSDictionary* ReplicaVersions(ReplicaMap* rows, NSString* salt) {
  NSMutableDictionary* versions = [NSMutableDictionary dictionary];
  for (NSString* key in rows) {
    NSHTTPCookie* row = rows[key];
    versions[key] = ReplicaDigest([NSString
        stringWithFormat:@"%@:%@:%@:%.0f:%@", salt, key, row.sameSitePolicy,
                         floor(row.expiresDate.timeIntervalSince1970),
                         row.value]);
  }
  return versions;
}

class ReplicaListener final : public network::mojom::CookieChangeListener {
 public:
  explicit ReplicaListener(void (^notify)(const net::CookieChangeInfo&));
  ~ReplicaListener() override;
  void OnCookieChange(const net::CookieChangeInfo& change) override;
  mojo::Receiver<network::mojom::CookieChangeListener> receiver{this};

 private:
  void (^notify_)(const net::CookieChangeInfo&);
};

ReplicaListener::ReplicaListener(void (^notify)(const net::CookieChangeInfo&))
    : notify_(notify) {}
ReplicaListener::~ReplicaListener() = default;
void ReplicaListener::OnCookieChange(const net::CookieChangeInfo& change) {
  notify_(change);
}
}  // namespace

@interface AVLocalProfileAdapter : NSObject <AVProfileCookieReplica> {
 @protected
  NSURL* _url;
  GURL _source;
  NSUInteger _revision;
  ReplicaMap* _rows;
}
- (instancetype)initWithHost:(NSString*)host
                       scope:(NSUUID*)scope
                      policy:(BOOL (^)(void))policy
                     changed:(void (^)(NSString*))changed;
- (BOOL)active;
- (void)notify:(NSString*)key;
- (void)publish:(ReplicaMap*)rows
       excluded:(ReplicaKeys*)excluded
       revision:(NSUInteger)revision
          reply:(AVReplicaSnapshot)reply;
- (void)write:(NSHTTPCookie*)item
          key:(NSString*)key
        reply:(void (^)(BOOL))reply;
@end

@implementation AVLocalProfileAdapter {
  NSUUID* _scope;
  ReplicaKeys* _excluded;
  BOOL (^_policy)(void);
  void (^_changed)(NSString*);
}

- (instancetype)initWithHost:(NSString*)host
                       scope:(NSUUID*)scope
                      policy:(BOOL (^)(void))policy
                     changed:(void (^)(NSString*))changed {
  if ((self = [super init])) {
    _url =
        [NSURL URLWithString:[NSString stringWithFormat:@"https://%@/", host]];
    _source = GURL(base::SysNSStringToUTF8(_url.absoluteString));
    _scope = scope;
    _policy = policy;
    _changed = changed;
    _revision = 1;
  }
  return self;
}

- (void)notify:(NSString*)key {
  ++_revision;
  if (_changed)
    _changed(key);
}

- (void)discardSnapshot {
  ++_revision;
  _rows = nil;
  _excluded = nil;
}

- (void)invalidate {
  _changed = nil;
  _policy = nil;
  [self discardSnapshot];
}

- (BOOL)active {
  return _policy && _policy();
}

- (void)scan:(AVReplicaSnapshot)reply {
  reply(0, @{}, @{}, @[]);
}

- (void)publish:(ReplicaMap*)rows
       excluded:(ReplicaKeys*)excluded
       revision:(NSUInteger)revision
          reply:(AVReplicaSnapshot)reply {
  if (![self active] || revision != _revision) {
    reply(0, @{}, @{}, @[]);
    return;
  }
  [rows removeObjectsForKeys:excluded.allObjects];
  NSMutableDictionary* policies = [NSMutableDictionary dictionary];
  for (NSString* key in rows) {
    NSHTTPCookie* item = rows[key];
    policies[key] = [NSString
        stringWithFormat:@"%@:%d", item.sameSitePolicy, item.sessionOnly];
  }
  _rows = rows;
  _excluded = excluded;
  reply(revision, ReplicaVersions(rows, _scope.UUIDString), policies,
        excluded.allObjects);
}

- (void)applyKey:(NSString*)key
          revision:(NSUInteger)revision
            source:(id<AVProfileCookieReplica>)source
    sourceRevision:(NSUInteger)sourceRevision
             reply:(void (^)(BOOL))reply {
  CHECK([NSThread isMainThread]);
  if (revision != _revision || ![self active] || !_rows ||
      [_excluded containsObject:key]) {
    reply(NO);
    return;
  }
  NSHTTPCookie* item = nil;
  if (source) {
    if (![source isKindOfClass:AVLocalProfileAdapter.class]) {
      reply(NO);
      return;
    }
    AVLocalProfileAdapter* origin = (AVLocalProfileAdapter*)source;
    if (origin == self || origin->_scope != _scope ||
        sourceRevision != origin->_revision || ![origin active] ||
        !(item = origin->_rows[key]) || !EligibleReplica(item, _url.host)) {
      reply(NO);
      return;
    }
    NSHTTPCookie* existing = _rows[key];
    if (existing && (existing.sessionOnly != item.sessionOnly ||
                     ![existing.sameSitePolicy isEqual:item.sameSitePolicy])) {
      reply(NO);
      return;
    }
  } else if (!_rows[key] || sourceRevision) {
    reply(NO);
    return;
  }
  ++_revision;
  [self write:item key:key reply:reply];
}

- (void)write:(NSHTTPCookie*)item
          key:(NSString*)key
        reply:(void (^)(BOOL))reply {
  reply(NO);
}
@end

@interface AVWebKitProfileAdapter
    : AVLocalProfileAdapter <WKHTTPCookieStoreObserver>
- (void)attach:(WKWebsiteDataStore*)store;
@end

@implementation AVWebKitProfileAdapter {
  WKWebsiteDataStore* _dataStore;
  WKHTTPCookieStore* _store;
}

- (void)attach:(WKWebsiteDataStore*)store {
  _dataStore = store;
  _store = store.httpCookieStore;
  [_store addObserver:self];
}

- (void)cookiesDidChangeInCookieStore:(WKHTTPCookieStore*)store {
  [self notify:nil];
}

- (void)invalidate {
  [super invalidate];
  [_store removeObserver:self];
  _store = nil;
  _dataStore = nil;
}

- (void)scan:(AVReplicaSnapshot)reply {
  CHECK([NSThread isMainThread]);
  if (![self active]) {
    reply(0, @{}, @{}, @[]);
    return;
  }
  NSUInteger revision = ++_revision;
  [_store getAllCookies:^(NSArray<NSHTTPCookie*>* cookies) {
    ReplicaMap* rows = [NSMutableDictionary dictionary];
    ReplicaKeys* excluded = [NSMutableSet set];
    for (NSHTTPCookie* item in cookies) {
      if (![item.domain isEqual:self->_url.host] &&
          !([item.domain hasPrefix:@"."] &&
            [[@"." stringByAppendingString:self->_url.host]
                hasSuffix:item.domain]))
        continue;
      NSString* key = ReplicaDigest(item.name);
      if (rows[key] || !EligibleReplica(item, self->_url.host) ||
          !ChromiumReplica(item, self->_source))
        [excluded addObject:key];
      else
        rows[key] = item;
    }
    [self publish:rows excluded:excluded revision:revision reply:reply];
  }];
}

- (void)write:(NSHTTPCookie*)item
          key:(NSString*)key
        reply:(void (^)(BOOL))reply {
  if (item)
    [_store setCookie:item
        completionHandler:^{
          reply(YES);
        }];
  else
    [_store deleteCookie:_rows[key]
        completionHandler:^{
          reply(YES);
        }];
}
@end

@interface AVChromiumProfileAdapter : AVLocalProfileAdapter
- (void)attach:(network::mojom::CookieManager*)manager;
@end

@implementation AVChromiumProfileAdapter {
  mojo::Remote<network::mojom::CookieManager> _manager;
  std::unique_ptr<ReplicaListener> _listener;
  BOOL _disconnected;
  std::map<std::string, net::CanonicalCookie> _originals;
}

- (void)attach:(network::mojom::CookieManager*)manager {
  manager->CloneInterface(_manager.BindNewPipeAndPassReceiver());
  __weak AVChromiumProfileAdapter* weak = self;
  std::string host(_source.host());
  _listener =
      std::make_unique<ReplicaListener>(^(const net::CookieChangeInfo& info) {
        if (info.cookie.IsPartitioned() || !info.cookie.IsDomainMatch(host))
          return;
        const bool removal = info.cookie.IsHostCookie() &&
                             info.cookie.Path() == "/" &&
                             net::CookieChangeCauseIsDeletion(info.cause) &&
                             info.cause != net::CookieChangeCause::OVERWRITE;
        [weak notify:removal ? ReplicaDigest(
                                   base::SysUTF8ToNSString(info.cookie.Name()))
                             : nil];
      });
  _manager->AddCookieChangeListener(
      _source, std::nullopt, _listener->receiver.BindNewPipeAndPassRemote());
  _listener->receiver.set_disconnect_handler(base::BindOnce(^{
    [weak disconnect];
  }));
  _manager.set_disconnect_handler(base::BindOnce(^{
    [weak disconnect];
  }));
}

- (void)disconnect {
  _disconnected = YES;
  [self notify:nil];
}

- (void)discardSnapshot {
  [super discardSnapshot];
  _originals.clear();
}

- (void)invalidate {
  [super invalidate];
  _listener.reset();
  _manager.reset();
}

- (BOOL)active {
  return [super active] && _manager.is_connected() &&
         _listener->receiver.is_bound() && !_disconnected;
}

- (void)scan:(AVReplicaSnapshot)reply {
  CHECK([NSThread isMainThread]);
  if (![self active]) {
    reply(0, @{}, @{}, @[]);
    return;
  }
  NSUInteger revision = ++_revision;
  auto options = net::CookieOptions::MakeAllInclusive();
  options.set_return_excluded_cookies();
  _manager->GetCookieList(
      _source, options, net::CookiePartitionKeyCollection(),
      mojo::WrapCallbackWithDropHandler(
          base::BindOnce(^(const net::CookieAccessResultList& included,
                           const net::CookieAccessResultList& blocked) {
            if (![self active] || self->_revision != revision) {
              reply(0, @{}, @{}, @[]);
              return;
            }
            ReplicaMap* rows = [NSMutableDictionary dictionary];
            ReplicaKeys* excluded = [NSMutableSet set];
            for (const auto* list : {&included, &blocked}) {
              for (const auto& entry : *list) {
                const auto& cookie = entry.cookie;
                if (!cookie.IsDomainMatch(self->_source.host()) ||
                    cookie.IsPartitioned())
                  continue;
                NSString* key =
                    ReplicaDigest(base::SysUTF8ToNSString(cookie.Name()));
                if (!cookie.IsHostCookie() || cookie.Path() != "/" ||
                    list == &blocked || rows[key]) {
                  [excluded addObject:key];
                  continue;
                }
                NSHTTPCookie* item = AppleReplica(cookie, self->_url);
                if (!item) {
                  [excluded addObject:key];
                  continue;
                }
                rows[key] = item;
                self->_originals.emplace(base::SysNSStringToUTF8(key), cookie);
              }
            }
            [self publish:rows excluded:excluded revision:revision reply:reply];
          }),
          base::BindOnce(^{
            reply(0, @{}, @{}, @[]);
          })));
}

- (void)write:(NSHTTPCookie*)item
          key:(NSString*)key
        reply:(void (^)(BOOL))reply {
  if (item) {
    auto cookie = ChromiumReplica(item, _source);
    if (!cookie) {
      reply(NO);
      return;
    }
    _manager->SetCanonicalCookie(
        *cookie, _source, net::CookieOptions::MakeAllInclusive(),
        mojo::WrapCallbackWithDropHandler(
            base::BindOnce(^(net::CookieAccessResult result) {
              reply(result.status.IsInclude());
            }),
            base::BindOnce(^{
              reply(NO);
            })));
  } else {
    _manager->DeleteCanonicalCookie(
        _originals.at(base::SysNSStringToUTF8(key)),
        mojo::WrapCallbackWithDropHandler(base::BindOnce(^(bool success) {
                                            reply(success);
                                          }),
                                          base::BindOnce(^{
                                            reply(NO);
                                          })));
  }
}
@end
