//! Five fixed synthetic exchanges with the Swift owner over stdin/stdout.
#[path = "../tests/common/mod.rs"]
mod common;
use aven_toolbar_view::Host;
use serde_json::Value;
use std::io::{self, BufRead, Read, Write};
use std::process::ExitCode;

fn line(input: &mut impl BufRead) -> Option<String> {
    let mut text = String::new();
    input.take(4097).read_line(&mut text).ok()?;
    text.pop().filter(|c| *c == '\n')?;
    Some(text)
}

fn run() -> Option<()> {
    let mut args = std::env::args_os().skip(1);
    let (host, address) = match (args.next(), args.next()) {
        (None, None) => (Host::Mac, "Address bar"),
        (Some(flag), None) if flag == "--windows" => (Host::Windows, "example.test"),
        _ => return None,
    };
    let mut input = io::stdin().lock();
    let mut output = io::stdout().lock();
    let window = line(&mut input)?;
    let (mut ui, mut view, events) = common::mount(host, &window)?;
    for (index, title) in [address, "Back", "Forward", "Stop", "Reload"]
        .iter()
        .enumerate()
    {
        let bytes = line(&mut input)?;
        let frame: Value = serde_json::from_str(&bytes).ok()?;
        let nav = &frame["navigation"];
        if frame["revision"] != index + 1
            || frame["page"] != 1
            || frame["address"]["label"] != "example.test"
            || frame["address"]["hint"] != ""
            || nav["back"] != true
            || nav["forward"] != true
            || nav["enabled"] != true
            || nav["loading"] != (index == 3)
            || !view.apply(Some(bytes.as_bytes()))
        {
            return None;
        }
        let id = ui
            .inspect()
            .into_iter()
            .find(|n| {
                if index == 0 {
                    n.label == *title
                } else {
                    n.text == *title
                }
            })?
            .id;
        common::click(&mut ui, id);
        let batch = events.take();
        let [event] = batch.as_slice() else {
            return None;
        };
        output.write_all(event).ok()?;
        output.write_all(b"\n").ok()?;
        output.flush().ok()?;
    }
    Some(())
}

fn main() -> ExitCode {
    if run().is_some() {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}
