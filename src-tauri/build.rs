fn main() {
    #[cfg(target_os = "macos")]
    {
        println!("cargo:rerun-if-changed=native/skylight_bridge.h");
        println!("cargo:rerun-if-changed=native/skylight_bridge.m");

        cc::Build::new()
            .file("native/skylight_bridge.m")
            .include("native")
            .flag("-fobjc-arc")
            .flag("-Wall")
            .flag("-Wextra")
            .compile("skylight_bridge");

        for framework in [
            "Foundation",
            "AppKit",
            "CoreGraphics",
            "ApplicationServices",
            "Carbon",
            "QuartzCore",
        ] {
            println!("cargo:rustc-link-lib=framework={framework}");
        }
    }

    tauri_build::build();
}
