use std::{env, path::PathBuf, process::Command};

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    if env::var("CARGO_CFG_TARGET_OS").unwrap() != "macos" {
        return;
    }

    let out = PathBuf::from(env::var("OUT_DIR").unwrap()).join("mac.o");
    let arch = match env::var("CARGO_CFG_TARGET_ARCH").unwrap().as_str() {
        "aarch64" => "arm64",
        "x86_64" => "x86_64",
        _ => panic!("Unsupported Mac"),
    };
    let mut swift = Command::new("swiftc");
    if env::var("PROFILE").as_deref() == Ok("debug") {
        swift.arg("-DDEBUG");
    }
    swift
        .args([
            "-target",
            &format!("{arch}-apple-macos13.0"),
            "-parse-as-library",
            "-import-objc-header",
            "native/apple/Bridge.h",
            "-Osize",
            "-whole-module-optimization",
            "-emit-object",
            "-o",
        ])
        .arg(&out);
    for dir in ["native/mac", "native/apple"] {
        println!("cargo:rerun-if-changed={dir}");
        for f in std::fs::read_dir(dir).unwrap() {
            let p = f.unwrap().path();
            if p.extension().is_some_and(|e| e == "swift") {
                swift.arg(p);
            }
        }
    }
    assert!(swift.status().unwrap().success(), "Swift build failed");
    let path = Command::new("xcrun")
        .args(["-f", "swiftc"])
        .output()
        .unwrap();
    let bin = PathBuf::from(String::from_utf8(path.stdout).unwrap().trim());
    let lib = bin.parent().unwrap().join("../lib/swift/macosx");
    println!("cargo:rustc-link-search=native={}", lib.display());
    println!("cargo:rustc-link-search=native=/usr/lib/swift");
    println!("cargo:rustc-link-arg={}", out.display());
    println!("cargo:rustc-link-arg=-Wl,-rpath,/usr/lib/swift");
}
