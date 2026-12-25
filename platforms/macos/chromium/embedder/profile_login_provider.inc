// Included by aven_engine.mm. Only look up the committed page's own realm in
// this Aven profile. Selections retain identity metadata, never passwords.
namespace {
using AvenLogins = std::vector<password_manager::StoredCredential>;
using AvenLoginReply = void (^)(AvenLogins*);

class AvenLoginQuery final : public password_manager::PasswordStoreConsumer {
 public:
  AvenLoginQuery();
  ~AvenLoginQuery() override;
  static void Start(Profile* profile, const GURL& realm, AvenLoginReply reply) {
    auto store = ProfilePasswordStoreFactory::GetForProfile(
        profile, ServiceAccessType::EXPLICIT_ACCESS);
    if (!store) {
      reply(nullptr);
      return;
    }
    auto query = std::make_shared<AvenLoginQuery>();
    query->reply_ = reply;
    // The store can cancel a pending read during profile shutdown.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
        FROM_HERE, base::BindOnce(^{
          query->Finish(nullptr);
        }),
        base::Seconds(5));
    store->GetLogins(
        password_manager::PasswordFormDigest(
            password_manager::PasswordForm::Scheme::kHtml, realm.spec(), realm),
        query->weak_.GetWeakPtr());
  }

  void OnGetPasswordStoreResultsOrErrorFrom(
      password_manager::PasswordStoreInterface*,
      base::expected<AvenLogins, password_manager::PasswordStoreBackendError>
          result) override;

 private:
  void Finish(AvenLogins* rows) {
    AvenLoginReply reply = reply_;
    reply_ = nil;
    if (reply)
      reply(rows);
  }

  AvenLoginReply reply_ = nil;
  base::WeakPtrFactory<AvenLoginQuery> weak_{this};
};

AvenLoginQuery::AvenLoginQuery() = default;
AvenLoginQuery::~AvenLoginQuery() = default;
void AvenLoginQuery::OnGetPasswordStoreResultsOrErrorFrom(
    password_manager::PasswordStoreInterface*,
    base::expected<AvenLogins, password_manager::PasswordStoreBackendError>
        result) {
  Finish(result.has_value() ? &result.value() : nullptr);
}

bool MatchesAvenRealm(const password_manager::StoredCredential& row,
                      const GURL& realm) {
  return row.primary_key && !row.blocked_by_user &&
         row.scheme == password_manager::PasswordForm::Scheme::kHtml &&
         !row.federation_origin.IsValid() && !row.password_value.empty() &&
         row.signon_realm == realm.spec() &&
         url::Origin::Create(row.url).GetURL() == realm;
}

NSString* ItemRevision(base::Time time) {
  return @(time.ToDeltaSinceWindowsEpoch().InMicroseconds()).stringValue;
}

NSString* LoginKey(const password_manager::StoredCredential& login) {
  return [NSString stringWithFormat:@"login:%d:%@", login.primary_key->value(),
                                    ItemRevision(login.date_created)];
}

NSString* LoginRevision(const password_manager::StoredCredential& login) {
  return [NSString stringWithFormat:@"%@:%d",
                                    ItemRevision(login.date_password_modified),
                                    login.skip_zero_click ? 1 : 0];
}

using AvenCard = autofill::CreditCard;
autofill::PaymentsDataManager* ProfilePayments(Profile* profile) {
  if (!profile || profile->IsOffTheRecord() ||
      !autofill::prefs::IsAutofillPaymentMethodsEnabled(profile->GetPrefs()) ||
      autofill::prefs::IsAutofillCreditCardManaged(profile->GetPrefs()))
    return nullptr;
  auto* manager =
      autofill::PersonalDataManagerFactory::GetForBrowserContext(profile);
  return manager && manager->IsDataLoaded() ? &manager->payments_data_manager()
                                            : nullptr;
}

NSString* CardRevision(const AvenCard& card) {
  return [NSString
      stringWithFormat:@"%@:%d:%d:%@",
                       ItemRevision(card.usage_history().modification_date()),
                       card.expiration_month(), card.expiration_year(),
                       base::SysUTF16ToNSString(card.LastFourDigits())];
}

const AvenCard* CurrentCard(Profile* profile, NSString* key) {
  auto* payments = ProfilePayments(profile);
  if (!payments || ![key hasPrefix:@"card:"])
    return nullptr;
  const auto* card = payments->GetCreditCardByGUID(
      base::SysNSStringToUTF8([key substringFromIndex:5]));
  return card && card->record_type() == AvenCard::RecordType::kLocalCard
             ? card
             : nullptr;
}
}  // namespace

@interface AVLocalLogin : NSObject <AVProfileLogin>
@property(nonatomic, copy) NSString* username;
@property(nonatomic) BOOL allowsAutomaticSignIn;
@property(nonatomic) BOOL payment;
@property(nonatomic, copy) NSString* sourceKey;
@property(nonatomic, copy) NSString* sourceRevision;
@property(nonatomic, copy) void (^apply)(BOOL, BOOL (^)(void), void (^)(BOOL));
@end

@implementation AVLocalLogin
@synthesize username = _username;
@synthesize payment = _payment;
@synthesize sourceKey = _sourceKey;
@synthesize sourceRevision = _sourceRevision;
@synthesize allowsAutomaticSignIn = _allowsAutomaticSignIn;
@synthesize apply = _apply;
- (void)fillAutomatically:(BOOL)automatic
                    valid:(BOOL (^)(void))valid
               completion:(void (^)(BOOL))completion {
  auto operation = self.apply;
  self.apply = nil;
  if (operation)
    operation(automatic, valid, completion);
  else
    completion(NO);
}
@end
