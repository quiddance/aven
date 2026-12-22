use super::*;
use eidos::{Justify, NativeExtension};

/// The host owns an isolated web surface and its verified destination. No URL enters Eidos.
struct HostedPage;
impl NativeExtension for HostedPage {
    const NAME: &'static str = "aven.hosted-page";
    const VERSION: u32 = 1;
    type Properties = ();
    type Event = u8;
    fn encode(_: &()) -> Vec<u8> {
        Vec::new()
    }
    fn decode_event(bytes: &[u8]) -> Result<u8, String> {
        match bytes {
            [p @ 1..=3] => Ok(*p),
            _ => Err("Invalid hosted page event".into()),
        }
    }
}

pub(super) fn page(ui: &mut Ui, brand: Brand) {
    let state = signal(0u8);
    let host = ui.host_intents();
    escape(ui, move || send(&host, &["finish"]));
    let viewport = ui.viewport();
    ui.column(style!{gap:12,padding:16},|ui|{
        ui.row(row(),|ui|{
            (brand.mark)(ui,23.);
            label(ui,brand.checkout_title);
            note(ui,brand.checkout_host.to_str().unwrap_or(""));
            space(ui);
            button(ui,"Open in browser","external");
            button(ui,"Done","finish");
        });
        line(ui);
        ui.stack(style!{grow:1,min_height:180},|ui|{
            let phase=state.clone();let visible=state.clone();
            ui.native::<HostedPage>("Secure checkout",||(),move|event|phase.set(event))
                .style(move||style!{opacity:if visible.get()==1{1.}else{0.},enabled:visible.get()==1});
            let show=state.clone();
            ui.show_when(move||show.get()!=1,move|ui|{
                let phase=state.clone();let caption=state.clone();let failure=state.clone();
                ui.column(style!{gap:12,align:Align::Center,padding:14},|ui|{
                    let waiting=phase.clone();
                    ui.show_when(move||waiting.get()==0,busy);
                    ui.text(move||match phase.get(){
                        0=>brand.loading,2=>"Check your subscription",_=>"Can’t display checkout here",
                    }.into()).style(||style!{font_size:18});
                    ui.text(move||match caption.get(){
                        0=>"Review the price and renewal terms before you pay.",
                        2=>"If you finished payment, check your status. If your bank needs another step, continue in your browser.",
                        _=>"Open this checkout in your browser to continue.",
                    }.into()).style(||style!{font_size:13,opacity:0.76,max_width:360});
                    ui.show_when(move||failure.get()>1,|ui|button(ui,"Check status","finish"));
                });
            }).style(||style!{justify:Justify::Center});
        });
    }).style(move||style!{height:viewport.get().height.max(250.),gap:12,padding:16});
}
