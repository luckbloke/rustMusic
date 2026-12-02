use std::path::PathBuf;

fn main() {
    let out = std::env::args()
        .nth(1)
        .unwrap_or_else(|| "target/demo".to_string());
    let dir = PathBuf::from(&out);
    std::fs::create_dir_all(&dir).expect("create output dir");
    match melody_native::render_demo("夏夜", &out) {
        Ok(path) => println!("wrote {path}"),
        Err(e) => {
            eprintln!("demo failed: {e}");
            std::process::exit(1);
        }
    }
}
