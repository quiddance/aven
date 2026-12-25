// Observe explicit removal events for this Aven-managed regular profile.
// Search results, retention lists and unloaded stores are never deletion
// events.
namespace {
using RemovedItem = void (^)(NSString*, NSString*);

// User-initiated removals remain available with autofill switched off.
autofill::PaymentsDataManager* RemovalPayments(Profile* profile) {
  if (!profile || profile->IsOffTheRecord())
    return nullptr;
  auto* manager =
      autofill::PersonalDataManagerFactory::GetForBrowserContext(profile);
  if (!manager)
    return nullptr;
  auto& data = manager->payments_data_manager();
  return data.is_payments_data_loaded() && !data.HasPendingPaymentQueries()
             ? &data
             : nullptr;
}

class AvenCardRemovals final
    : public autofill::AutofillWebDataServiceObserverOnDBSequence {
 public:
  AvenCardRemovals(scoped_refptr<autofill::AutofillWebDataService> service,
                   scoped_refptr<base::SingleThreadTaskRunner> ui,
                   RemovedItem notify);
  ~AvenCardRemovals() override;
  void CreditCardChanged(const autofill::CreditCardChange& change) override;

 private:
  scoped_refptr<autofill::AutofillWebDataService> service_;
  scoped_refptr<base::SingleThreadTaskRunner> ui_;
  RemovedItem notify_;
};

AvenCardRemovals::AvenCardRemovals(
    scoped_refptr<autofill::AutofillWebDataService> service,
    scoped_refptr<base::SingleThreadTaskRunner> ui,
    RemovedItem notify)
    : service_(std::move(service)), ui_(std::move(ui)), notify_(notify) {
  service_->AddObserver(this);
}

AvenCardRemovals::~AvenCardRemovals() {
  service_->RemoveObserver(this);
}

void AvenCardRemovals::CreditCardChanged(
    const autofill::CreditCardChange& change) {
  if (change.type() != autofill::CreditCardChange::REMOVE)
    return;
  const auto& card = change.data_model();
  if (card.record_type() != AvenCard::RecordType::kLocalCard ||
      card.guid().empty() || card.guid() != change.key())
    return;
  @autoreleasepool {
    NSString* key =
        [@"card:" stringByAppendingString:base::SysUTF8ToNSString(card.guid())];
    NSString* revision = CardRevision(card);
    RemovedItem notify = notify_;
    ui_->PostTask(FROM_HERE, base::BindOnce(^{
                    notify(key, revision);
                  }));
  }
}

class AvenRemovalMonitor final
    : public password_manager::PasswordStoreInterface::Observer,
      public autofill::PaymentsDataManager::Observer {
 public:
  AvenRemovalMonitor(Profile* profile, RemovedItem notify);
  ~AvenRemovalMonitor() override;
  void OnPaymentsDataChanged() override;
  void OnLoginsChanged(
      password_manager::PasswordStoreInterface* store,
      const password_manager::PasswordStoreChangeList& changes) override;
  void OnLoginsRetained(password_manager::PasswordStoreInterface*,
                        const AvenLogins&) override {}

 private:
  scoped_refptr<password_manager::PasswordStoreInterface> passwords_;
  base::SequenceBound<AvenCardRemovals> cards_;
  RemovedItem notify_;
  raw_ptr<autofill::PaymentsDataManager> payments_ = nullptr;
  NSMutableDictionary<NSString*, NSString*>* pending_ =
      [NSMutableDictionary dictionary];
  base::WeakPtrFactory<AvenRemovalMonitor> weak_{this};
};

AvenRemovalMonitor::AvenRemovalMonitor(Profile* profile, RemovedItem notify)
    : passwords_(ProfilePasswordStoreFactory::GetForProfile(
          profile,
          ServiceAccessType::IMPLICIT_ACCESS)),
      notify_(notify) {
  if (passwords_)
    passwords_->AddObserver(this);
  auto service = WebDataServiceFactory::GetAutofillWebDataForProfile(
      profile, ServiceAccessType::IMPLICIT_ACCESS);
  auto* manager =
      autofill::PersonalDataManagerFactory::GetForBrowserContext(profile);
  if (service && manager) {
    payments_ = &manager->payments_data_manager();
    payments_->AddObserver(this);
    auto weak = weak_.GetWeakPtr();
    cards_ = base::SequenceBound<AvenCardRemovals>(
        service->GetDBTaskRunner(), service,
        base::SingleThreadTaskRunner::GetCurrentDefault(),
        ^(NSString* key, NSString* revision) {
          if (!weak)
            return;
          weak->pending_[key] = revision;
          weak->OnPaymentsDataChanged();
        });
  }
}

void AvenRemovalMonitor::OnPaymentsDataChanged() {
  if (!payments_->is_payments_data_loaded() ||
      payments_->HasPendingPaymentQueries())
    return;
  for (NSString* key in pending_.allKeys) {
    auto* card = payments_->GetCreditCardByGUID(
        base::SysNSStringToUTF8([key substringFromIndex:5]));
    NSString* revision = pending_[key];
    // A callback can precede the model refresh. Wait for it if the old revision
    // is still cached.
    if (card && [CardRevision(*card) isEqual:revision])
      continue;
    [pending_ removeObjectForKey:key];
    if (!card)
      notify_(key, revision);
  }
}

AvenRemovalMonitor::~AvenRemovalMonitor() {
  if (payments_)
    payments_->RemoveObserver(this);
  if (passwords_)
    passwords_->RemoveObserver(this);
}

void AvenRemovalMonitor::OnLoginsChanged(
    password_manager::PasswordStoreInterface* store,
    const password_manager::PasswordStoreChangeList& changes) {
  using Change = password_manager::PasswordStoreChange;
  // An edit can be reported as removal plus insertion. Preserve local edits in
  // that case.
  if (store != passwords_.get() ||
      !std::ranges::all_of(changes, [](const auto& change) {
        return change.type() == Change::REMOVE;
      }))
    return;
  for (const auto& change : changes) {
    const auto& row = change.credential();
    if (row.primary_key && !row.blocked_by_user &&
        row.scheme == password_manager::PasswordForm::Scheme::kHtml) {
      notify_(LoginKey(row), LoginRevision(row));
    }
  }
}
}  // namespace
