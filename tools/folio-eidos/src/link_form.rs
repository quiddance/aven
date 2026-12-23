//! Media link entry. Native FolioMedia validates services and canonical URLs.
//! Provider responses only describe the submitted draft, never replace edits.
use eidos::{effect, signal, style, Align, HostIntents, Signal, Ui};

#[derive(Clone, PartialEq, Debug)]
enum Status {
    Empty,
    Unsupported,
    TitleTooLong,
    Ready(String),
}

impl Status {
    fn supported(&self) -> bool {
        matches!(self, Self::TitleTooLong | Self::Ready(_))
    }
    fn error(&self) -> bool {
        matches!(self, Self::TitleTooLong | Self::Unsupported)
    }
    fn message(&self) -> String {
        match self {
            Self::Empty => "Supports YouTube, YouTube Music, Spotify and Apple Music.".into(),
            Self::Unsupported => {
                "Copy the full link from the video or music app’s Share menu.".into()
            }
            Self::TitleTooLong => "Shorten the title to add this link.".into(),
            Self::Ready(provider) => format!("{provider}    ·    Preview loads on the canvas."),
        }
    }
}

#[derive(Clone)]
struct Draft {
    url: Signal<String>,
    title: Signal<String>,
    status: Signal<Status>,
    intents: HostIntents,
    paste_error: Signal<Option<Status>>,
}

impl Draft {
    fn update(&self, bytes: &[u8], initial: bool) -> Result<(), String> {
        let [kind, size, rest @ ..] = bytes else {
            return Err("Missing service status".into());
        };
        let (provider, values) = rest
            .split_at_checked(*size as usize)
            .ok_or("Missing service name")?;
        let provider = std::str::from_utf8(provider).map_err(|_| "Invalid service")?;
        let (url, title) = std::str::from_utf8(values)
            .map_err(|_| "Invalid media draft")?
            .split_once('\0')
            .ok_or("Missing media title")?;
        if title.contains('\0') || provider.contains('\0') {
            return Err("Invalid media strings".into());
        }
        let status = match kind {
            0 => Status::Empty,
            1 => Status::Unsupported,
            2 => Status::TitleTooLong,
            3 if !provider.is_empty() => Status::Ready(provider.into()),
            _ => return Err("Invalid service status".into()),
        };
        if initial {
            self.url.set(url.to_owned());
            self.title.set(title.to_owned());
        } else if self.url.get() != url || self.title.get() != title {
            return Ok(());
        }
        self.status.set(status);
        Ok(())
    }

    fn send(&self, submit: bool) {
        let url = self.url.get();
        let title = self.title.get();
        // Keep a very large paste below the Eidos message limit and invalidate
        // the last accepted draft until the input fits again.
        if url.len() + title.len() > 1024 * 1024 - 512 {
            self.paste_error.set(Some(if url.len() > 4096 {
                Status::Unsupported
            } else {
                Status::TitleTooLong
            }));
            self.intents.send([2]);
            return;
        }
        self.paste_error.set(None);
        let mut bytes = vec![submit as u8];
        bytes.extend(url.as_bytes());
        bytes.push(0);
        bytes.extend(title.as_bytes());
        self.intents.send(bytes);
    }

    fn display_status(&self) -> Status {
        self.paste_error.get().unwrap_or_else(|| self.status.get())
    }

    fn field(&self, ui: &mut Ui, title: bool) {
        let (label, value) = if title {
            ("Title (optional)", self.title.clone())
        } else {
            ("Paste a video or music link", self.url.clone())
        };
        let input = ui.input(label, value);
        let owner = self.clone();
        input.on_submit(move || owner.send(true));
        input.style(|| style! {height:30,width:432,font_size:13});
        if !title {
            input.request_focus();
        }
    }

    fn render(&self, ui: &mut Ui) {
        let owner = self.clone();
        let mut first = true;
        let watch = effect(move || {
            let _ = (owner.url.get(), owner.title.get());
            if first {
                first = false;
            } else {
                owner.send(false);
            }
        });
        ui.column(style! {width:432,gap:7,align:Align::Stretch}, |ui| {
            ui.text(|| "Add media link".into()).style(move || {
                let _keep = &watch;
                style! {height:26,font_size:17,font_weight:600}
            });
            self.field(ui, false);
            let visible = self.clone();
            let title = self.clone();
            ui.show_when(
                move || visible.display_status().supported(),
                move |ui| title.field(ui, true),
            );
            let message = self.clone();
            let status = self.clone();
            ui.text(move || message.display_status().message())
                .style(move || {
                    if status.display_status().error() {
                        style! {font_size:12,height:20,foreground:0xd93737ff}
                    } else {
                        style! {font_size:12,height:20,opacity:0.76}
                    }
                });
            let error = self.clone();
            ui.show_when(
                move || error.display_status() == Status::Unsupported,
                |ui| {
                    ui.text(|| Status::Empty.message())
                        .style(|| style! {font_size:12,height:20,opacity:0.76});
                },
            );
        });
    }
}

fn form() -> Ui {
    let mut ui = Ui::new("Add media link", "dev.aven.folio.link", 432., 136.);
    let draft = Draft {
        url: signal(String::new()),
        title: signal(String::new()),
        status: signal(Status::Empty),
        intents: ui.host_intents(),
        paste_error: signal(None),
    };
    let incoming = draft.clone();
    let ready = signal(false);
    let mounted = ready.clone();
    ui.on_snapshot(move |bytes| {
        incoming.update(bytes, !mounted.get())?;
        mounted.set(true);
        Ok(())
    });
    ui.show_when(move || ready.get(), move |ui| draft.render(ui));
    ui
}

#[no_mangle]
pub extern "C" fn aven_folio_link_form_create() -> *mut Ui {
    eidos::create_app(form)
}

#[cfg(test)]
mod tests {
    use super::*;
    use eidos::{
        eidos_ui_destroy, eidos_ui_event, eidos_ui_snapshot, eidos_ui_updates, Bytes, Commands,
    };

    #[test]
    fn url_entry_and_submit_retain_edits_during_validation() {
        let app = aven_folio_link_form_create();
        let mut batch = Commands::default();
        let bytes = |s: &[u8]| Bytes {
            data: s.as_ptr(),
            len: s.len(),
        };
        // Borrow one batch at a time, retaining only control identifiers.
        unsafe {
            assert_eq!(eidos_ui_snapshot(app, bytes(b"\0\0\0")), 1);
            assert_eq!(eidos_ui_updates(app, &mut batch), 1);
            let commands = std::slice::from_raw_parts(batch.data, batch.len);
            let url = commands.iter().find(|c| c.kind == 4).unwrap().id;
            assert_eq!(eidos_ui_event(app, url, 1, bytes(b"video"), 0), 1);
            assert_eq!(eidos_ui_snapshot(app, bytes(b"\x03\x07YouTubevideo\0")), 1);
            assert_eq!(eidos_ui_updates(app, &mut batch), 1);
            let commands = std::slice::from_raw_parts(batch.data, batch.len);
            let title = commands
                .iter()
                .find(|c| c.kind == 4 && c.id != url)
                .unwrap()
                .id;
            assert_eq!(eidos_ui_event(app, title, 1, bytes(b"Song"), 0), 1);
            assert_eq!(eidos_ui_snapshot(app, bytes(b"\x01\0v\0")), 1);
            let oversized = vec![b'x'; 1024 * 1024];
            assert_eq!(eidos_ui_event(app, url, 1, bytes(&oversized), 0), 1);
            assert_eq!(eidos_ui_event(app, url, 1, bytes(b"video"), 0), 1);
            let nodes = (*app).inspect();
            assert!(nodes.iter().any(|node| node.text.contains("YouTube    ")));
            let title = nodes
                .iter()
                .find(|node| node.label == "Title (optional)")
                .unwrap()
                .id;
            assert_eq!(eidos_ui_event(app, title, 3, Bytes::default(), 0), 1);
            assert_eq!(eidos_ui_updates(app, &mut batch), 1);
            let commands = std::slice::from_raw_parts(batch.data, batch.len);
            let last = commands.iter().rev().find(|c| c.op == 30).unwrap().text;
            assert_eq!(
                std::slice::from_raw_parts(last.data, last.len),
                b"\x01video\0Song"
            );
            eidos_ui_destroy(app);
        }
    }
}
