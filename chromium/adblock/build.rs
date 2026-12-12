fn main() {
    // Keep this library's Rust runtime separate from Chromium's Rust toolchain.
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("macos") {
        println!("cargo:rustc-cdylib-link-arg=-Wl,-install_name,@rpath/libaven_adblock.dylib");
    }
}
