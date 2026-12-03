// The Windows dev machine (windows-gnu) has no C compiler, so rusqlite's `bundled` SQLite cannot
// be built there; Cargo.toml takes `bundled` on every other target, MSVC included. Windows ships
// SQLite as System32\winsqlite3.dll instead. libsqlite3-sys asks the linker for `-lsqlite3`; an
// empty archive named libsqlite3.a satisfies that, and the DLL is linked directly.
use std::{env, fs, path::PathBuf};

fn main() {
    let windows_gnu = env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows")
        && env::var("CARGO_CFG_TARGET_ENV").as_deref() == Ok("gnu");
    if !windows_gnu {
        return;
    }
    // winsqlite3.dll exports __stdcall functions on 32-bit Windows, which libsqlite3-sys's
    // declarations (C calling convention) do not match; only x86_64 shares one convention.
    let arch = env::var("CARGO_CFG_TARGET_ARCH").unwrap_or_default();
    if arch != "x86_64" {
        panic!(
            "windows-gnu links the system winsqlite3.dll, which needs target_arch x86_64, not {arch} \
             (32-bit winsqlite3.dll is __stdcall); build for x86_64-pc-windows-gnu, or for an MSVC \
             target, which compiles the bundled SQLite"
        );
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
