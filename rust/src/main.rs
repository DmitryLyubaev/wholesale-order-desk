use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::sync::Arc;

use wholesale_order_desk::{OrderStore, api, find_default_data_path, load_customers, load_products};

struct Options {
    data: Option<PathBuf>,
    products: Option<PathBuf>,
    web: Option<PathBuf>,
    db: Option<PathBuf>,
    allow_reset: bool,
    port: u16,
}

fn parse_args(args: impl Iterator<Item = String>) -> Result<Options, String> {
    let mut opts = Options {
        data: None,
        products: None,
        web: None,
        db: None,
        allow_reset: false,
        port: 5102,
    };
    let mut args = args;
    while let Some(flag) = args.next() {
        if flag == "--allow-reset" {
            opts.allow_reset = true;
            continue;
        }
        let mut value = || {
            args.next()
                .ok_or_else(|| format!("Missing value for {flag}"))
        };
        match flag.as_str() {
            "--data" => opts.data = Some(PathBuf::from(value()?)),
            "--products" => opts.products = Some(PathBuf::from(value()?)),
            "--web" => opts.web = Some(PathBuf::from(value()?)),
            "--db" => opts.db = Some(PathBuf::from(value()?)),
            "--port" => {
                let text = value()?;
                opts.port = text
                    .parse()
                    .map_err(|_| format!("Invalid port: {text}"))?;
            }
            other => return Err(format!("Unknown argument: {other}")),
        }
    }
    Ok(opts)
}

fn find_up(start: &Path, relative: &str, want_dir: bool) -> Option<PathBuf> {
    start
        .ancestors()
        .map(|dir| dir.join(relative))
        .find(|p| if want_dir { p.is_dir() } else { p.is_file() })
}

#[tokio::main]
async fn main() -> ExitCode {
    let opts = match parse_args(std::env::args().skip(1)) {
        Ok(o) => o,
        Err(e) => {
            eprintln!("{e}");
            return ExitCode::from(2);
        }
    };
    let cwd = std::env::current_dir().unwrap_or_else(|_| PathBuf::from("."));
    let data_path = opts
        .data
        .or_else(|| find_default_data_path(&cwd))
        .unwrap_or_else(|| PathBuf::from("data/customers.json"));
    let customers = match load_customers(&data_path) {
        Ok(c) => c,
        Err(e) => {
            eprintln!("{e}");
            return ExitCode::from(1);
        }
    };
    let data_absolute = std::path::absolute(&data_path).unwrap_or_else(|_| data_path.clone());
    let products_path = opts
        .products
        .unwrap_or_else(|| data_absolute.with_file_name("products.json"));
    let db_path = opts
        .db
        .unwrap_or_else(|| data_absolute.with_file_name("orders-rust.db"));
    let products = match load_products(&products_path) {
        Ok(p) => p,
        Err(e) => {
            eprintln!("{e}");
            return ExitCode::from(1);
        }
    };
    let web_dir = opts
        .web
        .or_else(|| find_up(&cwd, "web", true))
        .unwrap_or_else(|| PathBuf::from("web"));
    if !web_dir.is_dir() {
        eprintln!(
            "Warning: web directory {} not found; serving the API only.",
            web_dir.display()
        );
    }
    let store = match OrderStore::open(&db_path) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("Cannot open the order database {}: {e}", db_path.display());
            return ExitCode::from(1);
        }
    };
    let app = api::router(
        Arc::new(customers),
        Arc::new(products),
        Arc::new(store),
        opts.allow_reset,
        web_dir,
    );
    let listener = match tokio::net::TcpListener::bind(("127.0.0.1", opts.port)).await {
        Ok(l) => l,
        Err(e) => {
            eprintln!("Cannot listen on 127.0.0.1:{}: {e}", opts.port);
            return ExitCode::from(1);
        }
    };
    println!("Listening on http://localhost:{}", opts.port);
    if let Err(e) = axum::serve(listener, app).await {
        eprintln!("Server error: {e}");
        return ExitCode::from(1);
    }
    ExitCode::SUCCESS
}
