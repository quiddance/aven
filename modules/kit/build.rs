fn main() {
    let input = "../../core/Sources/AvenPairingInput";
    println!("cargo:rerun-if-changed={input}/pairing_input.h");
    println!("cargo:rerun-if-changed=pairing_input.c");
    let mut build = cc::Build::new();
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("macos") {
        println!("cargo:rerun-if-env-changed=MACOSX_DEPLOYMENT_TARGET");
        // Match Package.swift when the host SDK is newer than Aven's minimum.
        if std::env::var_os("MACOSX_DEPLOYMENT_TARGET").is_none() {
            build.env("MACOSX_DEPLOYMENT_TARGET", "14.0");
        }
    }
    build
        .include(input)
        .file("pairing_input.c")
        .compile("aven_pairing_input");
}
