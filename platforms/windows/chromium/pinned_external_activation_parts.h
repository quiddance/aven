// Included inside the qualified Windows DesktopParts owner.
// shortcut: regular-tab routing only; replace with the shared external-link
// policy when the Links/Traffic Control settings are qualified for this client.
std::deque<GURL> external_links_;
base::WeakPtr<Desktop> external_owner_;
bool external_ready_ = false;
bool external_assigned_ = false;
bool external_activated_ = false;
base::OneShotTimer external_retry_;

void QueueExternal(const GURL& url) {
  if (!url.is_valid() || !url.SchemeIsHTTPOrHTTPS())
    return;
  external_links_.push_back(url);
  WakeExternal();
}

// Ready work runs on the next UI turn. Only blocked requests need polling.
void WakeExternal(bool retry = false) {
  if (!external_ready_ || external_links_.empty() ||
      external_retry_.IsRunning())
    return;
  external_retry_.Start(
      FROM_HERE, base::Milliseconds(retry ? 100 : 0),
      base::BindOnce(&DesktopParts::DrainExternal, weak_.GetWeakPtr()));
}

void DrainExternal() {
  if (!external_ready_ || external_links_.empty())
    return;
  if (ApplicationQuitPending()) {
    WakeExternal(/*retry=*/true);
    return;
  }
  if (!external_assigned_) {
    for (const auto& owner : Windows()) {
      if (!owner || !RetainRegisteredWindow(owner.get()) ||
          owner->WindowClosePending())
        continue;
      if (!external_owner_ || owner->OwnsExternalActivation())
        external_owner_ = owner;
      if (owner->OwnsExternalActivation())
        break;
    }
    if (!external_owner_) {
      WakeExternal(/*retry=*/true);
      return;
    }
    external_assigned_ = true;
  }
  const auto parts = weak_.GetWeakPtr();
  const auto owner = external_owner_;
  if (owner && RetainRegisteredWindow(owner.get())) {
    if (!owner->CanReceiveExternalLinks()) {
      WakeExternal(/*retry=*/true);
      return;
    }
    if (!external_activated_) {
      external_activated_ = true;
      owner->ActivateExternalLink();
      if (!parts)
        return;
    }
    if (owner && !owner->RegularWindowHasForeground()) {
      WakeExternal(/*retry=*/true);
      return;
    }
  }
  // Consume before native navigation: renderer callbacks may reenter the owner.
  const auto url = external_links_.front();
  external_links_.pop_front();
  external_owner_.reset();
  external_assigned_ = external_activated_ = false;
  if (owner && RetainRegisteredWindow(owner.get()) &&
      !owner->Submit(url, true) && owner) {
    owner->ShowRegularWindowWarning(
        u"Open link",
        u"The link could not be opened in this Space. "
        u"Choose or unlock its Space and open the link again.");
  }
  if (parts)
    WakeExternal();
}
