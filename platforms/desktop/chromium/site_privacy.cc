#include "aven_embedder/site_privacy.h"

#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/memory/weak_ptr.h"
#include "base/supports_user_data.h"
#include "base/task/sequenced_task_runner.h"
#include "chrome/browser/content_settings/host_content_settings_map_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "components/content_settings/core/browser/cookie_settings.h"
#include "components/content_settings/core/browser/host_content_settings_map.h"
#include "components/content_settings/core/common/pref_names.h"
#include "components/prefs/pref_service.h"
#include "components/prefs/scoped_user_pref_update.h"
#include "content/public/browser/browsing_data_filter_builder.h"
#include "content/public/browser/browsing_data_remover.h"
#include "net/base/registry_controlled_domains/registry_controlled_domain.h"
#include "url/gurl.h"

namespace aven::privacy {
namespace {

// Register this dictionary in each embedding browser's profile registry.
// Keys are literal, including any dots in a host. Never use dotted paths.
constexpr char kSettings[] = "aven.site_privacy";

std::string Domain(const GURL& url) {
  if (!url.SchemeIsHTTPOrHTTPS() || url.host().ends_with('.'))
    return {};
  namespace domains = net::registry_controlled_domains;
  return domains::GetDomainAndRegistry(url,
                                       domains::INCLUDE_PRIVATE_REGISTRIES);
}

// One ledger per regular BrowserContext. Spaces and windows are not storage
// boundaries. Navigation reservations overlap the live page until commit.
class Visits final : public base::SupportsUserData::Data,
                     public content::BrowsingDataRemover::Observer {
 public:
  static Visits* Get(Profile* profile) {
    if (!profile || profile->IsOffTheRecord() || profile->ShutdownStarted())
      return nullptr;
    static const char key = 0;
    auto* existing = static_cast<Visits*>(profile->GetUserData(&key));
    if (existing)
      return existing;
    auto owned = std::make_unique<Visits>(profile);
    auto* visits = owned.get();
    profile->SetUserData(&key, std::move(owned));
    visits->Recover();
    return visits;
  }

  explicit Visits(Profile* profile);
  ~Visits() override;

  // Reserve even when forgetting is currently off. A sibling may opt in later.
  base::ScopedClosureRunner Enter(const GURL& url) {
    const auto domain = Domain(url);
    if (domain.empty())
      return {};
    ++live_[domain];
    // Even an uncommitted response (redirect, download or 204) can write
    // cookies. Reserve only after the previous removal has completed.
    if (Enabled(domain))
      Mark(domain);
    return base::ScopedClosureRunner(
        base::BindOnce(&Visits::Leave, weak_.GetWeakPtr(), domain));
  }

  base::ScopedClosureRunner Draining(const GURL& url) {
    const auto domain = Domain(url);
    if (domain.empty())
      return {};
    ++draining_[domain];
    return base::ScopedClosureRunner(
        base::BindOnce(&Visits::Drained, weak_.GetWeakPtr(), domain));
  }

  bool Wait(const GURL& url, base::OnceClosure resume) {
    const auto domain = Domain(url);
    if (auto it = closing_.find(domain); it != closing_.end()) {
      it->second.push_back(std::move(resume));
      return true;
    }
    auto it = clearing_.find(domain);
    if (it == clearing_.end())
      return false;
    it->second.push_back(std::move(resume));
    return true;
  }

  bool Enabled(const std::string& domain) const {
    return Read("forget:", domain);
  }

  bool Failed(const std::string& domain) const {
    return Read("failed:", domain);
  }

  bool SetForget(const GURL& url, bool on) {
    const auto domain = Domain(url);
    if (domain.empty() || clearing_.contains(domain) || !live_.contains(domain))
      return false;
    {
      ScopedDictPrefUpdate data(profile_->GetPrefs(), kSettings);
      if (on) {
        data->Set("forget:" + domain, true);
        data->Set("pending:" + domain, true);
      } else {
        data->Remove("forget:" + domain);
        data->Remove("pending:" + domain);
        data->Remove("failed:" + domain);
      }
    }
    profile_->GetPrefs()->CommitPendingWrite();
    return Enabled(domain) == on;
  }

 private:
  using Remover = content::BrowsingDataRemover;
  using Filter = content::BrowsingDataFilterBuilder;

  bool Read(const char* prefix, const std::string& domain) const {
    return profile_->GetPrefs()
        ->GetDict(kSettings)
        .FindBool(prefix + domain)
        .value_or(false);
  }

  void Mark(const std::string& domain) {
    if (Read("pending:", domain))
      return;
    {
      ScopedDictPrefUpdate data(profile_->GetPrefs(), kSettings);
      data->Set("pending:" + domain, true);
    }
    profile_->GetPrefs()->CommitPendingWrite();
  }

  void Recover() {
    std::vector<std::string> pending;
    for (const auto [key, value] : profile_->GetPrefs()->GetDict(kSettings)) {
      if (!key.starts_with("pending:") || !value.is_bool() || !value.GetBool())
        continue;
      const std::string domain(key.substr(8));
      // Revalidate stored names with the current public and private suffix
      // list.
      if (!domain.empty() &&
          Domain(GURL("https://" + domain + "/")) == domain && Enabled(domain))
        pending.push_back(domain);
    }
    for (const auto& domain : pending)
      Clear(domain);
  }

  void Leave(const std::string& domain) {
    auto it = live_.find(domain);
    if (it == live_.end() || --it->second)
      return;
    live_.erase(it);
    if (profile_ && !profile_->ShutdownStarted() && Enabled(domain) &&
        Read("pending:", domain))
      Clear(domain);
  }

  void Drained(const std::string& domain) {
    auto it = draining_.find(domain);
    if (it == draining_.end() || --it->second)
      return;
    draining_.erase(it);
    if (!closing_.contains(domain))
      return;
    // An inherited document can arrive without a network request.
    if (!profile_ || profile_->ShutdownStarted() || live_.contains(domain) ||
        !Enabled(domain) || !Read("pending:", domain)) {
      auto done = closing_.extract(domain);
      if (profile_ && !profile_->ShutdownStarted())
        Release(done.mapped());
      return;
    }
    Clear(domain);
  }

  static void Release(std::vector<base::OnceClosure>& waiters) {
    for (auto& resume : waiters)
      base::SequencedTaskRunner::GetCurrentDefault()->PostTask(
          FROM_HERE, std::move(resume));
  }

  void Clear(const std::string& domain) {
    // The last close is final before Chromium dispatches unload. Queue new
    // requests now, and start removal only after the last writer is gone.
    if (draining_.contains(domain)) {
      closing_.try_emplace(domain);
      return;
    }
    if (domain.empty() || !clearing_.try_emplace(domain).second)
      return;
    if (auto waiters = closing_.extract(domain); !waiters.empty())
      clearing_.at(domain) = std::move(waiters.mapped());
    if (clearing_.size() == 1)
      StartRemoval();
  }

  void StartRemoval() {
    if (!profile_ || profile_->ShutdownStarted())
      return;
    current_ = clearing_.begin()->first;
    auto filter = Filter::Create(Filter::Mode::kDelete);
    filter->AddRegisterableDomain(current_);
    auto* remover = profile_->GetBrowsingDataRemover();
    remover->AddObserver(this);
    remover->RemoveWithFilterAndReply(
        base::Time(), base::Time::Max(),
        Remover::DATA_TYPE_COOKIES | Remover::DATA_TYPE_DOM_STORAGE |
            Remover::DATA_TYPE_CACHE,
        Remover::ORIGIN_TYPE_UNPROTECTED_WEB, std::move(filter), this);
  }

  void OnBrowsingDataRemoverDone(uint64_t failed) override;

  base::WeakPtr<Profile> profile_;
  std::map<std::string, size_t> live_;
  std::map<std::string, size_t> draining_;
  std::map<std::string, std::vector<base::OnceClosure>> closing_;
  std::map<std::string, std::vector<base::OnceClosure>> clearing_;
  std::string current_;
  base::WeakPtrFactory<Visits> weak_{this};
};

Visits::Visits(Profile* profile) : profile_(profile->GetWeakPtr()) {}
Visits::~Visits() = default;

void Visits::OnBrowsingDataRemoverDone(uint64_t failed) {
  if (!profile_)
    return;
  profile_->GetBrowsingDataRemover()->RemoveObserver(this);
  if (profile_->ShutdownStarted())
    return;
  {
    ScopedDictPrefUpdate data(profile_->GetPrefs(), kSettings);
    if (failed) {
      data->Set("failed:" + current_, true);
    } else {
      data->Remove("failed:" + current_);
      data->Remove("pending:" + current_);
    }
  }
  auto done = clearing_.extract(current_);
  Release(done.mapped());
  if (!clearing_.empty())
    StartRemoval();
}

// Native content settings already implement precedence, renderer updates,
// persistence, managed preferences and the network service cookie policy.
struct Rule {
  bool blocked;
  bool exact;
};

std::optional<Rule> ReadRule(HostContentSettingsMap* settings,
                             const GURL& url,
                             ContentSettingsType type) {
  if (url.is_empty()) {
    HostContentSettingsMap::ProviderType provider;
    auto value = settings->GetDefaultContentSetting(type, &provider);
    if (provider != HostContentSettingsMap::ProviderType::kDefaultProvider &&
        provider != HostContentSettingsMap::ProviderType::kPrefProvider)
      return std::nullopt;
    return Rule{value == CONTENT_SETTING_BLOCK, false};
  }
  content_settings::SettingInfo info;
  auto value = settings->GetContentSetting(url, url, type, &info);
  if (info.source != content_settings::SettingSource::kUser ||
      value == CONTENT_SETTING_SESSION_ONLY ||
      info.secondary_pattern != ContentSettingsPattern::Wildcard())
    return std::nullopt;
  return Rule{
      value == CONTENT_SETTING_BLOCK,
      info.primary_pattern == ContentSettingsPattern::FromURLNoWildcard(url)};
}

}  // namespace

bool Upgrade(Profile* profile, const GURL& url) {
  if (profile->IsOffTheRecord() || profile->ShutdownStarted())
    return false;
  const auto& data = profile->GetPrefs()->GetDict(kSettings);
  return data.FindBool("https:" + url.GetHost())
      .value_or(data.FindBool("upgrade").value_or(false));
}

void Recover(Profile* profile) {
  Visits::Get(profile);
}

base::ScopedClosureRunner Enter(Profile* profile, const GURL& url) {
  if (auto* visits = Visits::Get(profile))
    return visits->Enter(url);
  return {};
}

base::ScopedClosureRunner Draining(Profile* profile, const GURL& url) {
  if (auto* visits = Visits::Get(profile))
    return visits->Draining(url);
  return {};
}

bool Wait(Profile* profile, const GURL& url, base::OnceClosure resume) {
  auto* visits = Visits::Get(profile);
  return visits && visits->Wait(url, std::move(resume));
}

Permissions Read(Profile* profile, const GURL& url) {
  Permissions result;
  auto* visits = Visits::Get(profile);
  if (!visits || (!url.is_empty() && !url.SchemeIsHTTPOrHTTPS()))
    return result;
  auto* prefs = profile->GetPrefs();
  auto* settings = HostContentSettingsMapFactory::GetForProfile(profile);
  if (auto js = ReadRule(settings, url, ContentSettingsType::JAVASCRIPT)) {
    result.scripts = js->blocked;
    result.custom = js->exact;
  }
  if (url.is_empty()) {
    if (prefs->IsUserModifiablePreference(prefs::kCookieControlsMode)) {
      result.third_party_cookies =
          prefs->GetInteger(prefs::kCookieControlsMode) ==
          static_cast<int>(
              content_settings::CookieControlsMode::kBlockThirdParty);
    }
    result.upgrade =
        prefs->GetDict(kSettings).FindBool("upgrade").value_or(false);
  } else {
    if (auto cookies = ReadRule(settings, url, ContentSettingsType::COOKIES)) {
      if (!cookies->blocked || cookies->exact)
        result.site_cookies = cookies->blocked;
      result.custom |= cookies->exact;
    }
    result.domain = Domain(url);
    if (!result.domain.empty()) {
      result.forget = visits->Enabled(result.domain);
      result.failed = visits->Failed(result.domain);
    }
    if (!url.HostIsIPAddress() && url.host().contains('.') &&
        !url.DomainIs("local") && !url.DomainIs("localhost") &&
        !url.host().ends_with('.')) {
      result.upgrade = Upgrade(profile, url);
      result.custom |=
          prefs->GetDict(kSettings).contains("https:" + url.GetHost());
    }
  }
  return result;
}

bool Change(Profile* profile,
            const GURL& url,
            const std::string& op,
            bool value) {
  auto* visits = Visits::Get(profile);
  if (!visits || (!url.is_empty() && !url.SchemeIsHTTPOrHTTPS()))
    return false;
  const auto state = Read(profile, url);
  auto* prefs = profile->GetPrefs();
  auto* settings = HostContentSettingsMapFactory::GetForProfile(profile);
  if (op == "forget" && state.forget)
    return visits->SetForget(url, value);
  if (op == "thirdPartyCookies" && state.third_party_cookies) {
    using Mode = content_settings::CookieControlsMode;
    prefs->SetInteger(prefs::kCookieControlsMode,
                      static_cast<int>(value ? Mode::kBlockThirdParty
                                             : Mode::kIncognitoOnly));
    return Read(profile, url).third_party_cookies == value;
  }
  if (op == "upgrade" && state.upgrade) {
    {
      ScopedDictPrefUpdate data(prefs, kSettings);
      data->Set(url.is_empty() ? "upgrade" : "https:" + url.GetHost(), value);
    }
    return Read(profile, url).upgrade == value;
  }
  const bool reset = op == "inherit" && !url.is_empty() && state.custom;
  if (reset) {
    ScopedDictPrefUpdate data(prefs, kSettings);
    data->Remove("https:" + url.GetHost());
  }
  for (auto type :
       {ContentSettingsType::COOKIES, ContentSettingsType::JAVASCRIPT}) {
    const bool script = type == ContentSettingsType::JAVASCRIPT;
    if (!reset && op != (script ? "scripts" : "siteCookies"))
      continue;
    if (!script && url.is_empty())
      continue;
    const auto before = ReadRule(settings, url, type);
    if (!before || (reset && !before->exact))
      continue;
    // An explicit cookie ALLOW with a wildcard secondary pattern would
    // exempt this origin when embedded on unrelated sites. Only add or
    // remove exact blocks. Never relax an inherited block.
    if (!script && !reset && (!state.site_cookies || before->blocked == value))
      return state.site_cookies && before->blocked == value;
    const auto setting = (reset || (!script && !value))
                             ? CONTENT_SETTING_DEFAULT
                         : value ? CONTENT_SETTING_BLOCK
                                 : CONTENT_SETTING_ALLOW;
    if (url.is_empty())
      settings->SetDefaultContentSetting(type, setting);
    else
      settings->SetContentSettingCustomScope(
          ContentSettingsPattern::FromURLNoWildcard(url),
          ContentSettingsPattern::Wildcard(), type, setting);
    if (!reset) {
      const auto after = ReadRule(settings, url, type);
      return after && after->blocked == value;
    }
  }
  return reset && !Read(profile, url).custom;
}

}  // namespace aven::privacy
