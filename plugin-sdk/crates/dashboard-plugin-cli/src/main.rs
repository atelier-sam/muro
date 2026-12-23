//! Le binaire `dashboard-plugin`.

use std::process::ExitCode;

fn main() -> ExitCode {
    let code = dashboard_plugin_cli::cli::executer(
        std::env::args_os(),
        &mut std::io::stdout().lock(),
        &mut std::io::stderr().lock(),
    );
    ExitCode::from(u8::try_from(code).unwrap_or(2))
}
