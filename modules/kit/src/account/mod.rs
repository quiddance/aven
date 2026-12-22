//! Trusted identity views. Only the account host can construct these roots.
//! The ordinary module catalog receives the separate, coarse HostState projection.
use eidos::{
    signal, style, Align, Confirmation, HostIntents, Progress, Shortcut, ShortcutEditing,
    ShortcutKey, ShortcutModifiers, Signal, Ui, Wrap,
};
use serde::Deserialize;
use std::ffi::{c_char, CStr};
use std::rc::Rc;

mod checkout;
mod devices;
mod messages;
mod pairing;

/// Each bundle supplies its own visuals and service selection. No platform views cross this interface.
#[derive(Clone, Copy)]
pub struct Brand {
    pub primary: &'static CStr,
    pub checkout_host: &'static CStr,
    pub portal_host: &'static CStr,
    pub checkout_title: &'static str,
    pub loading: &'static str,
    pub active: &'static str,
    pub mark: fn(&mut Ui, f32),
    pub allows_devices: fn(bool) -> bool,
    pub position: fn(&CStr, bool) -> i32,
}

pub const INDEPENDENT: Brand = Brand {
    primary: c"",
    checkout_host: c"",
    portal_host: c"",
    checkout_title: "Checkout",
    loading: "Opening checkout…",
    active: "",
    mark: |_, _| {},
    allows_devices: |_| true,
    position: |_, _| 0,
};

#[repr(C)]
pub struct Configuration {
    pub primary: *const c_char,
    pub checkout_host: *const c_char,
    pub portal_host: *const c_char,
}

impl Brand {
    pub fn configuration(self) -> Configuration {
        Configuration {
            primary: self.primary.as_ptr(),
            checkout_host: self.checkout_host.as_ptr(),
            portal_host: self.portal_host.as_ptr(),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
enum Screen {
    Mark,
    Header,
    Devices,
    Checkout,
    Working,
    Empty,
    Saved,
    Pending,
    PendingRecovery,
    RecoveryRequired,
    Closed,
    Checked,
    Review,
    Connected,
    Failure,
    Preparing,
    Choose,
    Join,
    Connecting,
    Invitation,
    Qr,
    DisplayCode,
    EnterCode,
    Verifying,
    Waiting,
    Approve,
    Finishing,
    Paired,
    Expired,
    Failed,
    Interrupted,
    Uncertain,
}

#[derive(Clone, Debug, PartialEq, Deserialize, Default)]
#[serde(default, rename_all = "camelCase")]
struct Device {
    id: String,
    name: String,
    model: String,
    platform: String,
    rights: u8,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Snapshot {
    version: u8,
    screen: Screen,
    device: String,
    #[serde(default)]
    activity: Option<messages::Activity>,
    #[serde(default)]
    notice: Option<messages::Notice>,
    #[serde(default)]
    name: String,
    #[serde(default)]
    devices: Vec<Device>,
    #[serde(default)]
    peer: Device,
    #[serde(default)]
    can_pair: bool,
    #[serde(default)]
    recovery: bool,
    #[serde(default)]
    administer: bool,
    #[serde(default)]
    rename: bool,
    #[serde(default)]
    retry_local: bool,
    #[serde(default)]
    generation: u64,
    #[serde(default)]
    revision: u64,
    #[serde(default)]
    count: u64,
    #[serde(default)]
    seconds: u32,
    #[serde(default)]
    code: String,
    #[serde(default)]
    code_rejected: bool,
    #[serde(default)]
    qr: Vec<u8>,
    #[serde(default)]
    copied: bool,
}

fn decode(bytes: &[u8]) -> Result<Snapshot, String> {
    let s: Snapshot = serde_json::from_slice(bytes).map_err(|_| "Invalid account state")?;
    if s.version != 1
        || s.device.is_empty()
        || s.devices.iter().any(|d| d.rights > 7 || d.id.is_empty())
        || s.qr.len() > 512
        || (s.screen == Screen::DisplayCode && !pairing::valid_code(&s.code))
        || (s.screen == Screen::Devices && s.devices.is_empty())
    {
        return Err("Invalid account snapshot".into());
    }
    Ok(s)
}

pub fn create(brand: Brand) -> *mut Ui {
    eidos::create_app(|| {
        let mut ui = Ui::new("Account", "aven.identity", 480., 100.);
        // One immutable model per mount. Countdown updates never reconstruct an editor.
        let model = signal(None::<Rc<Snapshot>>);
        let clock = signal(0u32);
        let seconds = clock.clone();
        let data = model.clone();
        ui.on_snapshot(move |bytes| {
            let state = decode(bytes)?;
            let countdown = state.seconds;
            if let Some(first) = eidos::untrack(|| data.get()) {
                if first.screen != state.screen {
                    return Err("Wrong account surface".into());
                }
            } else {
                data.set(Some(Rc::new(state)))
            }
            seconds.set(countdown);
            Ok(())
        });
        let ready = model.clone();
        ui.show_when(
            move || ready.get().is_some(),
            move |ui| {
                let Some(s) = model.get() else { return };
                match s.screen {
                    Screen::Mark => (brand.mark)(ui, 19.),
                    Screen::Header => header(ui, &s, brand),
                    Screen::Devices => devices::list(ui, s),
                    Screen::Checkout => checkout::page(ui, brand),
                    Screen::Working => card(ui, |ui| {
                        ui.row(row(), |ui| {
                            busy(ui);
                            label(
                                ui,
                                s.activity
                                    .as_ref()
                                    .unwrap_or(&messages::Activity::Inspect)
                                    .text(),
                            );
                            space(ui);
                            button(ui, "Cancel", "cancel");
                        });
                    }),
                    Screen::Empty
                    | Screen::Saved
                    | Screen::Pending
                    | Screen::PendingRecovery
                    | Screen::RecoveryRequired
                    | Screen::Closed
                    | Screen::Checked
                    | Screen::Review
                    | Screen::Connected
                    | Screen::Failure => account(ui, &s, brand),
                    _ => pairing::view(ui, &s, clock.clone()),
                }
            },
        );
        ui
    })
}

fn send(host: &HostIntents, parts: &[&str]) {
    if let Ok(data) = serde_json::to_vec(&(1u8, parts)) {
        host.send(data);
    }
}
fn button(ui: &mut Ui, label: &str, action: &'static str) {
    let host = ui.host_intents();
    ui.button(label, move || send(&host, &[action]));
}
fn escape(ui: &mut Ui, action: impl FnMut() + 'static) {
    ui.shortcut(
        || Shortcut {
            key: ShortcutKey::Escape,
            modifiers: ShortcutModifiers::None,
            label: "Cancel".into(),
            enabled: true,
            editing: ShortcutEditing::AllowInTextInput,
        },
        action,
    );
}
fn prompt(
    ui: &mut Ui,
    label: &str,
    title: &'static str,
    detail: &'static str,
    accept: &'static str,
    action: &'static str,
) {
    let host = ui.host_intents();
    let system = ui.system();
    ui.button(label, move || {
        let mut question = Confirmation::new(title, detail);
        question.accept = accept.into();
        let host = host.clone();
        let _ = system.confirm(question, move |answer| {
            if matches!(answer, Ok(true)) {
                send(&host, &[action])
            }
        });
    });
}
fn row() -> eidos::Style {
    style! {gap:10,align:Align::Center,wrap:Wrap::Wrap}
}
fn space(ui: &mut Ui) {
    ui.row(style! {grow:1}, |_| {});
}
fn line(ui: &mut Ui) {
    ui.row(style! {height:1,background:0x85859538u32}, |_| {});
}
fn card(ui: &mut Ui, f: impl FnOnce(&mut Ui)) {
    ui.column(style!{gap:12,padding:15,radius:12,background:0x8585950fu32,border_width:1,border_color:0x85859532u32},f);
}
fn label(ui: &mut Ui, text: &str) {
    let text = text.to_owned();
    ui.text(move || text.clone())
        .style(|| style! {font_size:14,shrink:1});
}
fn title(ui: &mut Ui, text: &str) {
    let text = text.to_owned();
    ui.text(move || text.clone())
        .style(|| style! {font_size:19,shrink:1});
}
fn note(ui: &mut Ui, text: &str) {
    let text = text.to_owned();
    ui.text(move || text.clone())
        .style(|| style! {font_size:13,opacity:0.74,shrink:1});
}
fn heading(ui: &mut Ui, text: &str, detail: &str) {
    ui.column(style! {gap:5,grow:1,shrink:1}, |ui| {
        title(ui, text);
        if !detail.is_empty() {
            note(ui, detail)
        }
    });
}
fn busy(ui: &mut Ui) {
    ui.progress("Working", || Progress::Indeterminate)
        .style(|| style! {width:30,height:20});
}
fn header(ui: &mut Ui, s: &Snapshot, brand: Brand) {
    card(ui, |ui| {
        ui.row(row(), |ui| {
            (brand.mark)(ui, 34.);
            ui.column(style! {gap:4,grow:1,shrink:1,min_width:116}, |ui| {
                if !brand.active.is_empty() {
                    label(ui, brand.active)
                }
                ui.row(style! {gap:6,align:Align::Center}, |ui| {
                    ui.row(
                        style! {width:7,height:7,radius:4,background:0x32b165ffu32},
                        |_| {},
                    );
                    note(
                        ui,
                        &format!(
                            "Connected · {}",
                            if s.name.is_empty() {
                                &s.device
                            } else {
                                &s.name
                            }
                        ),
                    );
                });
            });
            button(ui, "Manage devices", "devices");
        });
    });
}

fn account(ui: &mut Ui, s: &Snapshot, brand: Brand) {
    let managed = !brand.primary.to_bytes().is_empty();
    ui.column(style!{gap:12},|ui|{
        if let Some(notice)=&s.notice{notice.show(ui)}
        if s.screen==Screen::Connected {maintenance(ui,s,managed);return}
        if s.screen==Screen::Empty && managed{
            ui.row(row(),|ui|{note(ui,"Already have an account?");space(ui);join(ui,s)});
            return
        }
        card(ui,|ui|{
            match s.screen{
                Screen::Empty=>heading(ui,"Your Aven account","Create an account or recover access with your kit. You can browse without an account."),
                Screen::Saved=>heading(ui,&format!("Account saved on {}",s.device),"Refresh to verify access and resume any pending changes."),
                Screen::Pending=>heading(ui,"Waiting for confirmation","Keep your recovery files. Refresh when you’re online to check the change."),
                Screen::PendingRecovery=>heading(ui,"Finish recovering your account","Use your current kit to resume the recovery you approved, or refresh to check its status."),
                Screen::RecoveryRequired=>heading(ui,"Recovery required","Another recovery changed this account. Use the current kit to reconnect this device."),
                Screen::Closed=>heading(ui,"Account closed",if managed{"Your local data stays on this device. Closing the account does not cancel billing."}else{"Your local data stays on this device."}),
                Screen::Checked=>heading(ui,"Recovery kit verified",&format!("Generation {} · Revision {}. No devices were changed.",s.generation,s.revision)),
                Screen::Review=>{
                    heading(ui,"Review account recovery","Only this device will have access after recovery. Data already downloaded stays on other devices. Replace your kit after recovery.");
                    line(ui);label(ui,&format!("Devices to disconnect: {}",s.count));
                    note(ui,&format!("Verified kit · Generation {} · Revision {}",s.generation,s.revision));
                }
                _=>{}
            }
            ui.row(row(),|ui|{
                match s.screen{
                    Screen::Closed=>{},
                    Screen::Empty=>{
                        create_button(ui,"Create account…");
                        join(ui,s);
                    }
                    Screen::Review=>{
                        button(ui,"Cancel","inspect");space(ui);
                        prompt(ui,"Recover account…","Disconnect all previous devices?","Only this device will retain access. Replace your kit after recovery.","Recover account","takeover");
                    }
                    Screen::Failure if s.retry_local=>button(ui,"Check this device again","inspect"),
                    _=>{
                        if s.screen==Screen::RecoveryRequired {join(ui,s)}
                        if s.screen==Screen::PendingRecovery && s.recovery{
                            prompt(ui,"Resume recovery…","Resume recovery?","Choose the current kit to finish the recovery you approved. This disconnects previous devices.","Choose file…","resume");
                        }
                        button(ui,"Refresh status","refresh")
                    }
                }
            });
        });
    });
}

pub fn create_button(ui: &mut Ui, label: &str) {
    prompt(ui,label,"Create an account and save a recovery kit?","Keep the kit offline. Anyone with it can restore your account. If you lose every device and the kit, support cannot restore access. Sync stays off.","Choose file…","create")
}

fn join(ui: &mut Ui, s: &Snapshot) {
    if s.can_pair {
        button(ui, "Use invitation…", "pair")
    }
    if s.recovery {
        prompt(ui,"Recover account…","Check a recovery kit?","Aven will check the selected kit against your provider’s records. The kit stays local. Checking it won’t disconnect devices.","Choose file…","preview");
    }
}

fn maintenance(ui: &mut Ui, s: &Snapshot, managed: bool) {
    let open = signal(false);
    let toggle = open.clone();
    let admin = s.administer;
    let review = s.recovery;
    let summary = format!("Generation {} · Revision {}", s.generation, s.revision);
    ui.row(row(), |ui| {
        ui.button("Account and recovery", move || toggle.set(!toggle.get()));
        space(ui);
        button(ui, "Refresh status", "refresh");
    });
    ui.show_when(move||open.get(),move|ui|{
        card(ui,|ui|{
            heading(ui,"Recovery kit",&summary);
            note(ui,"Store your kit offline. Anyone with a copy can recover your account.");
            ui.row(row(),|ui|{
                if review{prompt(ui,"Check kit…","Verify your backup?","Choose a kit to compare against your provider’s records. Checking won’t disconnect devices.","Choose file…","check")}
                if admin{
                    prompt(ui,"Replace kit…","Replace your recovery kit?","Save the replacement separately. Keep both files until you verify the new generation.","Choose file…","rotate");
                    space(ui);
                    prompt(ui,"Close account…","Permanently close this account?",if managed{"All devices will lose access. Recovery kits will stop working. Closing your account does not cancel billing or erase local data."}else{"All devices will lose access. Recovery kits will stop working. Local data stays on your devices."},"Close account","close");
                }
            });
        });
    });
}
