// The Windows dev machine has no C compiler, so rusqlite's `bundled` SQLite cannot be built there.
// Windows ships SQLite as System32\winsqlite3.dll instead. libsqlite3-sys asks the linker for
// `-lsqlite3`; an empty archive named libsqlite3.a satisfies that, and the DLL is linked directly.
use std::{env, fs, path::PathBuf};

fn main() {
    let windows_gnu = env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows")
        && env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("gnu");
    if !windows_gnu {
        return;
    }
    let dll = PathBuf::from(env::var("SystemRoot").unwrap_or_else(|_| "C:/Windows".into()))
        .join("System32")
        .join("winsqlite3.dll");
    assert!(dll.is_file(), "{} not found", dll.display());
    let out = PathBuf::from(env::var("OUT_DIR").unwrap());
    fs::write(out.join("libsqlite3.a"), b"!<arch>\n").unwrap();
    println!("cargo:rustc-link-search=native={}", out.display());
    println!("cargo:rustc-link-arg={}", dll.display());
}
