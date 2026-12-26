use std::{env, path::PathBuf};

// Eidos passes the LLVM directory for WinUI and the NDK linker for Android.
// Leave explicit cc-rs tool selections in control.
fn configured(tool: &str, target: &str) -> bool {
    let mut found = false;
    for key in [
        format!("{tool}_{target}"),
        format!("{tool}_{}", target.replace('-', "_")),
        format!("TARGET_{tool}"),
        tool.to_owned(),
    ] {
        println!("cargo:rerun-if-env-changed={key}");
        found |= env::var_os(key).is_some();
    }
    found
}

fn cross_tools(build: &mut cc::Build) {
    let target = env::var("TARGET").unwrap();
    if env::var("HOST").unwrap() == target {
        return;
    }
    let (compiler, archiver) = match target.as_str() {
        "aarch64-pc-windows-msvc" => {
            println!("cargo:rerun-if-env-changed=EIDOS_LLVM_BIN");
            let Some(bin) = env::var_os("EIDOS_LLVM_BIN").map(PathBuf::from) else {
                return;
            };
            (bin.join("clang-cl"), bin.join("llvm-lib"))
        }
        "aarch64-linux-android" => {
            println!("cargo:rerun-if-env-changed=RUSTC_LINKER");
            let Some(ndk) = env::var_os("RUSTC_LINKER").map(PathBuf::from) else {
                return;
            };
            let name = ndk.file_name().and_then(|s| s.to_str()).unwrap_or_default();
            if !name.starts_with("aarch64-linux-android") || !name.ends_with("-clang") {
                return;
            }
            let archiver = ndk.with_file_name("llvm-ar");
            (ndk, archiver)
        }
        _ => return,
    };
    if !configured("CC", &target) {
        build.compiler(compiler);
    }
    if !configured("AR", &target) {
        build.archiver(archiver);
    }
}

fn main() {
    let input = "../../core/Sources/AvenPairingInput";
    println!("cargo:rerun-if-changed={input}/pairing_input.h");
    println!("cargo:rerun-if-changed=pairing_input.c");
    let mut build = cc::Build::new();
    cross_tools(&mut build);
    if env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("macos") {
        println!("cargo:rerun-if-env-changed=MACOSX_DEPLOYMENT_TARGET");
        // Match Package.swift when the host SDK is newer than Aven's minimum.
        if env::var_os("MACOSX_DEPLOYMENT_TARGET").is_none() {
            build.env("MACOSX_DEPLOYMENT_TARGET", "14.0");
        }
    }
    build
        .include(input)
        .file("pairing_input.c")
        .compile("aven_pairing_input");
}
