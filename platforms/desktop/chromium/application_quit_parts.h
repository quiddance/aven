// Included inside DesktopParts. This is its sole application-close request.
struct ApplicationQuitRequest {
  enum class Phase { kConsent, kPreparing, kCommitting, kRetiring, kRestoring };
  PreparedCloseKey key;
  Phase phase = Phase::kConsent;
  bool restart = false;
  std::optional<bool> ask_again;
  std::vector<ApplicationQuitParticipant> participants;
  std::vector<bool> ready, retired;
  std::vector<std::string> stamps, drafts;
  std::unique_ptr<ScopedKeepAlive> consent_lifetime;
  base::OnceCallback<void(bool)> finished;
  size_t next = 0;
};
std::unique_ptr<ApplicationQuitRequest> application_quit_;
uint64_t application_quit_serial_ = 0, completed_application_quit_ = 0;

bool ApplicationQuitPending() const {
  return application_quit_ || completed_application_quit_;
}
bool ApplicationQuitSucceeded(uint64_t serial) const {
  return serial && completed_application_quit_ == serial;
}
bool MatchesApplicationQuit(PreparedCloseKey key) const {
  return application_quit_ && application_quit_->key == key;
}
uint64_t ApplicationQuitOwnerGeneration(const Desktop* owner) const {
  if (owner == window_.get() && !primary_closed_)
    return primary_generation_;
  for (const auto& [generation, entry] : regular_windows_)
    if (entry.published && entry.window.get() == owner)
      return generation;
  return 0;
}
std::optional<std::vector<ApplicationQuitParticipant>>
ApplicationQuitParticipants() {
  std::vector<ApplicationQuitParticipant> records;
  for (const auto& owner : ObservedRegularWindows()) {
    if (!owner || !owner->CollectApplicationQuitParticipants(records))
      return std::nullopt;
  }
  std::set<ApplicationQuitOwnerKey> keys;
  for (const auto& record : records)
    if (!record.key.identity || !record.prepare || !record.validate ||
        !record.cancel || !record.commit || !keys.insert(record.key).second)
      return std::nullopt;
  for (const auto& record : records)
    if (record.parent && !keys.contains(*record.parent))
      return std::nullopt;
  // Small bounded owner set: remove ready leaves, child before source parent.
  std::vector<ApplicationQuitParticipant> ordered;
  while (!records.empty()) {
    auto candidate = records.end();
    for (auto next = records.begin(); next != records.end(); ++next) {
      if (std::ranges::any_of(records, [&](const auto& child) {
            return child.parent == next->key;
          }))
        continue;
      if (candidate == records.end() || next->order < candidate->order)
        candidate = next;
    }
    if (candidate == records.end())
      return std::nullopt;
    ordered.push_back(std::move(*candidate));
    records.erase(candidate);
  }
  return ordered;
}
bool ApplicationQuitMembershipMatches() {
  if (!application_quit_)
    return false;
  const auto current = ApplicationQuitParticipants();
  if (!current || current->size() != application_quit_->participants.size())
    return false;
  for (size_t i = 0; i < current->size(); ++i)
    if ((*current)[i].key != application_quit_->participants[i].key ||
        (*current)[i].parent != application_quit_->participants[i].parent)
      return false;
  return true;
}
void NotifyApplicationQuitState(PreparedCloseKey key, bool pending) {
  for (const auto& owner : ObservedRegularWindows())
    if (owner)
      owner->ApplicationQuitStateChanged(key, pending);
}
void FinishApplicationQuit(PreparedCloseKey key, bool success) {
  if (!MatchesApplicationQuit(key))
    return;
  const auto parts = weak_.GetWeakPtr();
  application_quit_->phase = ApplicationQuitRequest::Phase::kRestoring;
  const auto participants = application_quit_->participants;
  if (!success)
    for (const auto& participant : participants) {
      participant.cancel.Run(key);
      if (!parts || !MatchesApplicationQuit(key))
        return;
    }
  // Restore owners/holds/prompts while the consent lease still owns process
  // lifetime. Only then clear the sole gate and resync registration/queues.
  if (!success)
    NotifyApplicationQuitState(key, false);
  if (!parts || !MatchesApplicationQuit(key))
    return;
  auto lifetime = std::move(application_quit_->consent_lifetime);
  auto finished = std::move(application_quit_->finished);
  const bool restart = application_quit_->restart;
  if (success)
    completed_application_quit_ = key.serial;
  application_quit_.reset();
  if (window_)
    window_->ApplicationQuitCompleted(key.serial, restart, success);
  if (!parts)
    return;
  if (!success) {
    NotifyApplicationQuitState(key, false);
    if (!parts)
      return;
    WakeExternal();
  }
  if (finished)
    std::move(finished).Run(success);
  // Last-lease release is after pending/Links/input restoration and completion.
  lifetime.reset();
}
bool CaptureApplicationQuitModel(PreparedCloseKey key) {
  if (!MatchesApplicationQuit(key))
    return false;
  std::set<std::string> windows;
  for (const auto& owner : ObservedRegularWindows()) {
    if (!owner)
      return false;
    const auto stamp = owner->ReadApplicationQuitStamp();
    if (!stamp)
      return false;
    const auto parsed =
        base::JSONReader::ReadDict(*stamp, base::JSON_PARSE_RFC);
    const auto* id = parsed ? parsed->FindString("window") : nullptr;
    if (!id || !windows.insert(*id).second)
      return false;
    application_quit_->stamps.push_back(*stamp);
    if (ApplicationQuitOwnerGeneration(owner.get())) {
      const auto draft = owner->CaptureApplicationQuitDraft(key);
      if (!draft || !MatchesApplicationQuit(key))
        return false;
      application_quit_->drafts.push_back(*draft);
    }
  }
  return windows.contains("");
}
bool SaveApplicationQuitModel() {
  if (!application_quit_ || !window_)
    return false;
  const auto key = application_quit_->key;
  const auto parts = weak_.GetWeakPtr();
  std::vector<std::string> current_drafts;
  for (const auto& owner : ObservedRegularWindows()) {
    if (!ApplicationQuitOwnerGeneration(owner.get()))
      continue;
    const auto draft = owner->CaptureApplicationQuitDraft(key);
    if (!parts || !MatchesApplicationQuit(key) || !draft)
      return false;
    current_drafts.push_back(*draft);
  }
  if (current_drafts.size() != application_quit_->drafts.size())
    return false;
  for (size_t i = 0; i < current_drafts.size(); ++i) {
    const auto before = base::JSONReader::Read(application_quit_->drafts[i],
                                               base::JSON_PARSE_RFC);
    const auto current =
        base::JSONReader::Read(current_drafts[i], base::JSON_PARSE_RFC);
    if (!before || !current || *before != *current)
      return false;
  }
  base::DictValue batch;
  base::ListValue stamps, drafts, windows, retired;
  for (const auto& json : application_quit_->stamps) {
    auto stamp = base::JSONReader::ReadDict(json, base::JSON_PARSE_RFC);
    if (!stamp)
      return false;
    const auto* id = stamp->FindString("window");
    if (!id)
      return false;
    if (!id->empty()) {
      const auto owner =
          std::ranges::find_if(regular_windows_, [&](const auto& entry) {
            const auto candidate =
                entry.second.window->ReadApplicationQuitStamp();
            const auto value = candidate ? base::JSONReader::ReadDict(
                                               *candidate, base::JSON_PARSE_RFC)
                                         : std::nullopt;
            return entry.second.published && value &&
                   value->FindString("window") &&
                   *value->FindString("window") == *id;
          });
      if (owner == regular_windows_.end())
        retired.Append(*id);
      else {
        base::DictValue record;
        record.Set("id", *id);
        if (owner->second.frame)
          record.Set("placement", ApplicationQuitFrame(*owner->second.frame));
        windows.Append(std::move(record));
      }
    }
    stamps.Append(std::move(*stamp));
  }
  std::map<std::string, base::DictValue> unique_drafts;
  for (const auto& json : application_quit_->drafts) {
    auto values = base::JSONReader::Read(json, base::JSON_PARSE_RFC);
    if (!values || !values->is_list())
      return false;
    for (auto& value : values->GetList()) {
      auto* draft = value.GetIfDict();
      const auto* base = draft ? draft->FindDict("base") : nullptr;
      const auto* id = base ? base->FindString("id") : nullptr;
      if (!id)
        return false;
      const auto prior = unique_drafts.find(*id);
      if (prior != unique_drafts.end()) {
        if (prior->second != *draft)
          return false;
      } else
        unique_drafts.emplace(*id, draft->Clone());
    }
  }
  for (auto& [id, draft] : unique_drafts)
    drafts.Append(std::move(draft));
  const bool layout = !primary_closed_ || !regular_windows_.empty();
  batch.Set("stamps", std::move(stamps));
  batch.Set("drafts", std::move(drafts));
  batch.Set("windows", std::move(windows));
  batch.Set("retiredWindows", std::move(retired));
  batch.Set("saveLayout", layout);
  batch.Set("primaryHidden", layout && (primary_closed_ || primary_parked_) &&
                                 !regular_windows_.empty());
  if (layout && primary_frame_)
    batch.Set("primaryFrame", ApplicationQuitFrame(*primary_frame_));
  if (application_quit_->ask_again)
    batch.Set("askAgain", *application_quit_->ask_again);
  const auto json = base::WriteJson(batch);
  std::string error;
  const auto receipt =
      json ? window_->CommitApplicationQuitBatch(*json, &error) : std::nullopt;
  if (!parts || !MatchesApplicationQuit(key))
    return false;
  if (!receipt) {
    if (window_)
      window_->ShowRegularWindowWarning(u"Could not quit Aven",
                                        base::UTF8ToUTF16(error));
    return false;
  }
  auto authorized = base::JSONReader::Read(*receipt, base::JSON_PARSE_RFC);
  if (!authorized || !authorized->is_list() ||
      authorized->GetList().size() != application_quit_->stamps.size())
    return false;
  std::map<std::string, std::string> after;
  for (const auto& value : authorized->GetList()) {
    const auto* dict = value.GetIfDict();
    const auto* id = dict ? dict->FindString("window") : nullptr;
    const auto encoded = dict ? base::WriteJson(*dict) : std::nullopt;
    if (!id || !encoded || !after.emplace(*id, *encoded).second)
      return false;
  }
  // JSON field order is not a revision. Compare parsed receipts and preserve
  // Core's canonical string for the owner ticket itself.
  for (const auto& participant : application_quit_->participants) {
    if (participant.key.kind != 0)
      continue;
    const auto owners = ObservedRegularWindows();
    const auto target = std::ranges::find_if(owners, [&](const auto& owner) {
      return reinterpret_cast<uintptr_t>(owner.get()) ==
             participant.key.identity;
    });
    if (target == owners.end() || !*target)
      return false;
    const auto current = (*target)->ReadApplicationQuitStamp();
    const auto parsed =
        current ? base::JSONReader::ReadDict(*current, base::JSON_PARSE_RFC)
                : std::nullopt;
    const auto* id = parsed ? parsed->FindString("window") : nullptr;
    if (!id || !after.contains(*id))
      return false;
    const auto expected_after =
        base::JSONReader::ReadDict(after.at(*id), base::JSON_PARSE_RFC);
    if (!expected_after || *expected_after != *parsed)
      return false;
    const auto before =
        std::ranges::find_if(application_quit_->stamps, [&](const auto& stamp) {
          const auto value =
              base::JSONReader::ReadDict(stamp, base::JSON_PARSE_RFC);
          return value && value->FindString("window") &&
                 *value->FindString("window") == *id;
        });
    if (before == application_quit_->stamps.end() ||
        !(*target)->AuthorizeApplicationCloseModel(application_quit_->key,
                                                   *before, *current))
      return false;
  }
  return true;
}
base::ListValue ApplicationQuitFrame(const PrimaryWindowPlacement& frame) {
  base::ListValue origin, size, value;
  origin.Append(frame.x);
  origin.Append(frame.y);
  size.Append(frame.width);
  size.Append(frame.height);
  value.Append(std::move(origin));
  value.Append(std::move(size));
  return value;
}
void AdvanceApplicationQuit(PreparedCloseKey key) {
  if (!MatchesApplicationQuit(key) ||
      application_quit_->phase != ApplicationQuitRequest::Phase::kPreparing)
    return;
  if (!ApplicationQuitMembershipMatches()) {
    FinishApplicationQuit(key, false);
    return;
  }
  if (application_quit_->next == application_quit_->participants.size()) {
    for (const auto& participant : application_quit_->participants)
      if (!participant.validate.Run(key)) {
        FinishApplicationQuit(key, false);
        return;
      }
    // Consent can outlive a staged update. Stop before persisting drafts
    // or retiring the first owner if the restart can no longer proceed.
    if ((application_quit_->restart &&
         (!window_ || !window_->ApplicationRestartReady())) ||
        !SaveApplicationQuitModel()) {
      FinishApplicationQuit(key, false);
      return;
    }
    if (!MatchesApplicationQuit(key))
      return;
    application_quit_->phase = ApplicationQuitRequest::Phase::kCommitting;
    application_quit_->next = 0;
    CommitNextApplicationQuit(key);
    return;
  }
  const size_t index = application_quit_->next;
  const auto prepare = application_quit_->participants[index].prepare;
  const auto parts = weak_.GetWeakPtr();
  if (!prepare.Run(key, base::BindOnce(&DesktopParts::ApplicationQuitPrepared,
                                       parts, key, index)) &&
      parts && MatchesApplicationQuit(key))
    FinishApplicationQuit(key, false);
}
void ApplicationQuitPrepared(PreparedCloseKey key, size_t index, bool ready) {
  if (!MatchesApplicationQuit(key) ||
      application_quit_->phase != ApplicationQuitRequest::Phase::kPreparing ||
      index >= application_quit_->ready.size() ||
      application_quit_->next != index || application_quit_->ready[index])
    return;
  if (!ready) {
    FinishApplicationQuit(key, false);
    return;
  }
  application_quit_->ready[index] = true;
  ++application_quit_->next;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&DesktopParts::AdvanceApplicationQuit,
                                weak_.GetWeakPtr(), key));
}
void CommitNextApplicationQuit(PreparedCloseKey key) {
  if (!MatchesApplicationQuit(key) ||
      (application_quit_->phase != ApplicationQuitRequest::Phase::kCommitting &&
       application_quit_->phase != ApplicationQuitRequest::Phase::kRetiring))
    return;
  if (application_quit_->next == application_quit_->participants.size()) {
    FinishApplicationQuit(key, true);
    return;
  }
  application_quit_->phase = ApplicationQuitRequest::Phase::kRetiring;
  const size_t index = application_quit_->next;
  const auto commit = application_quit_->participants[index].commit;
  const auto parts = weak_.GetWeakPtr();
  if (!commit.Run(key, base::BindOnce(&DesktopParts::ApplicationQuitRetired,
                                      parts, key, index)) &&
      parts && MatchesApplicationQuit(key))
    FinishApplicationQuit(key, false);
}
void ApplicationQuitRetired(PreparedCloseKey key, size_t index, bool retired) {
  if (!MatchesApplicationQuit(key) ||
      application_quit_->phase != ApplicationQuitRequest::Phase::kRetiring ||
      index >= application_quit_->retired.size() ||
      application_quit_->next != index || application_quit_->retired[index])
    return;
  if (!retired) {
    FinishApplicationQuit(key, false);
    return;
  }
  application_quit_->retired[index] = true;
  ++application_quit_->next;
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&DesktopParts::CommitNextApplicationQuit,
                                weak_.GetWeakPtr(), key));
}
bool RequestApplicationQuit(ApplicationQuitConsent consent,
                            base::OnceCallback<void(bool)> finished,
                            bool restart) {
  if (ApplicationQuitPending() || !window_ || restoring_regular_ ||
      retiring_regular_owners_ || primary_reopening_ || external_presenting_ ||
      draining_external_ || windowless_external_ ||
      application_quit_serial_ == std::numeric_limits<uint64_t>::max() ||
      std::ranges::any_of(regular_windows_, [](const auto& entry) {
        return !entry.second.published;
      }))
    return false;
  auto records = ApplicationQuitParticipants();
  if (!records || records->empty())
    return false;
  auto request = std::make_unique<ApplicationQuitRequest>();
  request->key = {reinterpret_cast<uintptr_t>(this),
                  ++application_quit_serial_};
  request->restart = restart;
  request->finished = std::move(finished);
  request->participants = std::move(*records);
  request->ready.resize(request->participants.size());
  request->retired.resize(request->participants.size());
  request->consent_lifetime = std::make_unique<ScopedKeepAlive>(
      KeepAliveOrigin::BROWSER, KeepAliveRestartOption::DISABLED);
  const auto key = request->key;
  application_quit_ = std::move(request);
  const auto parts = weak_.GetWeakPtr();
  NotifyApplicationQuitState(key, true);
  if (!parts || !MatchesApplicationQuit(key))
    return false;
  auto accepted = base::BindOnce(
      [](base::WeakPtr<DesktopParts> parts, PreparedCloseKey key, bool allow,
         std::optional<bool> ask) {
        if (!parts || !parts->MatchesApplicationQuit(key))
          return;
        if (!allow) {
          parts->FinishApplicationQuit(key, false);
          return;
        }
        parts->application_quit_->ask_again = ask;
        if (!parts->CaptureApplicationQuitModel(key)) {
          parts->FinishApplicationQuit(key, false);
          return;
        }
        parts->application_quit_->phase =
            ApplicationQuitRequest::Phase::kPreparing;
        parts->AdvanceApplicationQuit(key);
      },
      parts, key);
  if (consent)
    std::move(consent).Run(key, std::move(accepted));
  else
    std::move(accepted).Run(true, std::nullopt);
  return true;
}
