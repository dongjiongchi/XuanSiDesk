fn main() -> Result<(), Box<dyn std::error::Error>> {
    let proto_dir = "../../../proto";
    println!("cargo:rerun-if-changed={proto_dir}/signaling.proto");
    println!("cargo:rerun-if-changed={proto_dir}/display.proto");
    println!("cargo:rerun-if-changed={proto_dir}/control.proto");
    println!("cargo:rerun-if-changed={proto_dir}/file.proto");

    prost_build::compile_protos(
        &[
            format!("{proto_dir}/signaling.proto"),
            format!("{proto_dir}/display.proto"),
            format!("{proto_dir}/control.proto"),
            format!("{proto_dir}/file.proto"),
        ],
        &[proto_dir],
    )?;
    Ok(())
}
