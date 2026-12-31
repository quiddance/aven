//! Inactive About presentation. Native owners supply trusted release metadata
//! and recheck current admission before performing any action.
mod version;
use std::rc::Rc;
pub use version::{CopyDelivery, VersionView};

pub const COPYRIGHT: &str = "Copyright © 2026 Quiddance, LLC. All rights reserved.";
pub const CHROMIUM_URL: &str = "https://www.chromium.org/";

pub enum Architecture {
    Arm64,
    X64,
}

pub enum Host<'a> {
    Mac {
        /// BrowserDistribution.name(), never the application path or bundle filename.
        display_name: &'a str,
        version: Option<&'a str>,
        chromium: Option<&'a str>,
        /// The native owner checks both the originating and presenting stores.
        feedback: bool,
    },
    Windows {
        version: &'a str,
        chromium: &'a str,
        architecture: Architecture,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Action {
    Chromium,
    Feedback,
    Acknowledgments,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Intent {
    ChromiumInProfile,
    ChromiumInSystem,
    Feedback,
    AcknowledgmentsSheet,
    AcknowledgmentsExpander,
}

enum Controls {
    Mac {
        engine_running: bool,
        feedback: bool,
    },
    Windows,
}

pub struct Details {
    pub name: String,
    pub window_title: String,
    /// Selectable version information only, excluding the separate copyright.
    pub versions: String,
    controls: Controls,
}

impl Details {
    fn project(host: Host<'_>) -> Option<Self> {
        // Preserve the native distinction between missing and empty metadata.
        let single_line = |text: &str| {
            !text
                .chars()
                .any(|c| c.is_control() || matches!(c, '\u{2028}' | '\u{2029}'))
        };
        let (name, versions, controls) = match host {
            Host::Mac {
                display_name,
                version,
                chromium,
                feedback,
            } => {
                let version = version.unwrap_or("Development");
                if display_name.trim().is_empty()
                    || !single_line(display_name)
                    || !single_line(version)
                    || !chromium.is_none_or(single_line)
                {
                    return None;
                }
                let engine = match chromium {
                    Some(value) => format!("Chromium Engine Version {value}"),
                    None => "Chromium Engine Not Running · Interface Preview".into(),
                };
                (
                    display_name,
                    format!("Version {version}\n{engine}"),
                    Controls::Mac {
                        engine_running: chromium.is_some(),
                        feedback,
                    },
                )
            }
            Host::Windows {
                version,
                chromium,
                architecture,
            } => {
                if !single_line(version) || !single_line(chromium) {
                    return None;
                }
                let build = if version.is_empty() {
                    "Development preview"
                } else {
                    version
                };
                let cpu = match architecture {
                    Architecture::Arm64 => "ARM64",
                    Architecture::X64 => "x64",
                };
                (
                    "Aven",
                    format!("Aven {build}\nChromium {chromium}\nWindows {cpu}"),
                    Controls::Windows,
                )
            }
        };
        Some(Self {
            name: name.into(),
            window_title: format!("About {name}"),
            versions,
            controls,
        })
    }

    pub fn copy_label(&self) -> Option<&'static str> {
        matches!(self.controls, Controls::Windows).then_some("Copy version information")
    }

    pub fn label(&self, action: Action) -> Option<&'static str> {
        match self.target(action)? {
            Intent::ChromiumInProfile | Intent::ChromiumInSystem => Some("Chromium"),
            Intent::Feedback => Some("Send Feedback…"),
            Intent::AcknowledgmentsSheet => Some("Open Source Acknowledgments…"),
            Intent::AcknowledgmentsExpander => Some("Open Source Acknowledgments"),
        }
    }

    fn target(&self, action: Action) -> Option<Intent> {
        match (&self.controls, action) {
            (
                Controls::Mac {
                    engine_running: true,
                    ..
                },
                Action::Chromium,
            ) => Some(Intent::ChromiumInProfile),
            (
                Controls::Mac {
                    engine_running: false,
                    ..
                },
                Action::Chromium,
            ) => Some(Intent::ChromiumInSystem),
            (Controls::Mac { feedback: true, .. }, Action::Feedback) => Some(Intent::Feedback),
            (Controls::Mac { .. }, Action::Acknowledgments) => Some(Intent::AcknowledgmentsSheet),
            (Controls::Windows, Action::Acknowledgments) => Some(Intent::AcknowledgmentsExpander),
            _ => None,
        }
    }
}

/// Capture this exact handle when binding an action. Equal text grants no authority.
#[derive(Clone)]
pub struct Presentation(Rc<Details>);

impl Presentation {
    pub fn details(&self) -> &Details {
        &self.0
    }
}

/// Unique even when the same button is clicked again after a failure.
#[derive(Clone)]
pub struct CopyRequest(Rc<()>);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CopyOutcome {
    Copied,
    Failed,
}

impl CopyOutcome {
    pub fn status(self) -> &'static str {
        match self {
            Self::Copied => "Version information copied.",
            Self::Failed => "Couldn’t copy. Select the version text and press Ctrl+C.",
        }
    }
}

/// One native About owner on its UI thread. Activation of an already-open
/// Windows window retains the existing presentation.
#[derive(Default)]
pub struct About {
    current: Option<Presentation>,
    pending: Option<CopyRequest>,
    outcome: Option<CopyOutcome>,
}

impl About {
    pub fn present(&mut self, host: Host<'_>) -> Option<Presentation> {
        self.clear();
        let shown = Presentation(Rc::new(Details::project(host)?));
        self.current = Some(shown.clone());
        Some(shown)
    }

    pub fn clear(&mut self) {
        *self = Self::default();
    }

    pub fn is_current(&self, shown: &Presentation) -> bool {
        self.current
            .as_ref()
            .is_some_and(|live| Rc::ptr_eq(&live.0, &shown.0))
    }

    /// Check immediately before synchronous native dispatch.
    pub fn intent(&self, shown: &Presentation, action: Action) -> Option<Intent> {
        if !self.is_current(shown) {
            return None;
        }
        shown.details().target(action)
    }

    pub fn begin_copy(&mut self, shown: &Presentation) -> Option<CopyRequest> {
        if self.pending.is_some() || !self.is_current(shown) {
            return None;
        }
        shown.details().copy_label()?;
        let request = CopyRequest(Rc::new(()));
        self.pending = Some(request.clone());
        Some(request)
    }

    /// Resolve at the point of use. A retired request cannot retrieve copy text.
    pub fn copy_text(&self, request: &CopyRequest) -> Option<&str> {
        if !Rc::ptr_eq(&self.pending.as_ref()?.0, &request.0) {
            return None;
        }
        Some(&self.current.as_ref()?.details().versions)
    }

    pub fn complete_copy(&mut self, request: &CopyRequest, outcome: CopyOutcome) -> bool {
        if self.copy_text(request).is_none() {
            return false;
        }
        self.pending = None;
        self.outcome = Some(outcome);
        true
    }

    pub fn status(&self, shown: &Presentation) -> Option<&'static str> {
        if !self.is_current(shown) {
            return None;
        }
        self.outcome.map(CopyOutcome::status)
    }
}
