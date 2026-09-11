use sha2::{Digest, Sha256};
use std::{fs, path::Path};

fn hash_tree(path: &Path, hash: &mut Sha256) {
    println!("cargo:rerun-if-changed={}", path.display());
    if path.is_dir() {
        let mut files: Vec<_> = fs::read_dir(path)
            .unwrap()
            .map(|e| e.unwrap().path())
            .collect();
        files.sort();
        for file in files {
            hash_tree(&file, hash);
        }
    } else {
        hash.update(path.to_string_lossy().as_bytes());
        hash.update(fs::read(path).unwrap());
    }
}
fn main() {
    let mut hash = Sha256::new();
    for path in [
        "src",
        "build.rs",
        "Cargo.toml",
        "../baka-plugin-host/src",
        "../baka-plugin-host/Cargo.toml",
        "../../Cargo.lock",
    ] {
        hash_tree(Path::new(path), &mut hash);
    }
    hash.update(std::env::var("TARGET").unwrap());
    println!(
        "cargo:rustc-env=BAKA_PLUGIN_ABI={}",
        hash.finalize()
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect::<String>()
    );
}
