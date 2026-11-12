fn main() {
    // Keep this library's Rust runtime separate from Chromium's Rust toolchain.
    println!("cargo:rustc-cdylib-link-arg=-Wl,-install_name,@rpath/libaven_adblock.dylib");
}
