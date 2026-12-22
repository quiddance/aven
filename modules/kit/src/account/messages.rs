use super::*;

#[derive(Clone, Debug, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) enum Activity {
    Inspect,
    Refresh,
    Create,
    VerifyKit,
    Recover,
    ReplaceKit,
    Rename,
    Permissions,
    Closing,
    Hosted,
}
impl Activity {
    pub(super) fn text(&self) -> &'static str {
        match self {
            Self::Inspect => "Checking this device…",
            Self::Refresh => "Verifying your account…",
            Self::Create => "Creating your account…",
            Self::VerifyKit => "Checking your recovery kit…",
            Self::Recover => "Recovering your account…",
            Self::ReplaceKit => "Replacing your recovery kit…",
            Self::Rename => "Saving the device name…",
            Self::Permissions => "Updating device access…",
            Self::Closing => "Closing your account…",
            Self::Hosted => "Requesting a secure link…",
        }
    }
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(super) enum Notice {
    CanceledInspect,
    CanceledKit,
    CanceledLink,
    CanceledRefresh,
    Stopped,
    Browser,
    AwaitingPayment,
    NameCleared,
    NameSaved,
    Created,
    Replaced,
    Recovered,
    AccessUpdated,
    InspectFailed,
    RenameFailed,
    KitFailed,
    PageFailed,
    Storage,
    Conflict,
    Refused,
    RefreshFailed,
    ChangeFailed,
}

impl Notice {
    pub(super) fn show(&self, ui: &mut Ui) {
        use Notice::*;
        let (title, detail) = match self {
            CanceledInspect => (
                "Local check canceled",
                "Check this device again to find a saved account.",
            ),
            CanceledKit => (
                "Kit check canceled",
                "No devices were changed. Refresh your account before checking the kit again.",
            ),
            CanceledLink => (
                "Link request canceled",
                "No page was opened. Refresh your account before trying again.",
            ),
            CanceledRefresh => (
                "Refresh canceled",
                "Refresh again to verify account access on this device.",
            ),
            Stopped => (
                "Stopped waiting",
                "The change may have completed. Refresh your account before trying again.",
            ),
            AwaitingPayment => (
                "Complete payment in your browser",
                "Leave this pane open. We’ll check your subscription automatically.",
            ),
            Browser => (
                "Opened in your browser",
                "When you’re done, refresh to check the latest account status.",
            ),
            NameCleared => (
                "Device name cleared",
                "This change applies only to this device.",
            ),
            NameSaved => (
                "Device name saved",
                "This change applies only to this device.",
            ),
            Created => (
                "Account created",
                "Keep your new recovery kit in a safe place offline.",
            ),
            Replaced => (
                "Recovery kit replaced",
                "Verify the new kit before discarding the old one.",
            ),
            Recovered => (
                "Account recovered",
                "Refresh, then replace your recovery kit and store it offline.",
            ),
            AccessUpdated => (
                "Device access updated",
                "Refresh to verify the latest permissions.",
            ),
            InspectFailed => (
                "Couldn’t check this device",
                "Check access to local storage, then try again.",
            ),
            RenameFailed => (
                "Couldn’t confirm the device name",
                "Refresh before editing the name again.",
            ),
            KitFailed => (
                "Couldn’t verify the kit",
                "Check the file and your connection. No devices were changed.",
            ),
            PageFailed => (
                "Couldn’t open a secure page",
                "Refresh your account before trying again.",
            ),
            Storage => (
                "Storage unavailable",
                "Check access to your credential store. When saving a kit, choose a new file.",
            ),
            Conflict => (
                "Account data changed",
                "Refresh and review the latest status before trying again.",
            ),
            Refused => (
                "Access couldn’t be verified",
                "Keep your recovery kit and refresh to check this device.",
            ),
            RefreshFailed => (
                "Couldn’t refresh your account",
                "Check your connection, then try again.",
            ),
            ChangeFailed => (
                "Couldn’t confirm the change",
                "Keep your recovery files and refresh before trying again.",
            ),
        };
        heading(ui, title, detail);
    }
}
