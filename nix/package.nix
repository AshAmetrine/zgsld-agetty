{
  lib,
  stdenv,
  zigPackage,
  autoPatchelfHook,
  linux-pam,
  versionCheckHook,
  embed-daemon ? true,
  x11Support ? true,
}:

zigPackage {
  pname = if embed-daemon then "zgsld-agetty" else "zgsld-agetty-greeter";
  version = "0.1.0";

  src = lib.cleanSource ../.;
  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = lib.optional embed-daemon linux-pam;

  zigBuildFlags = [
    "--release=safe"
    "-Dembed_daemon=${lib.boolToString embed-daemon}"
    "-Dx11=${lib.boolToString x11Support}"
  ];

  nativeInstallCheckInputs = [ versionCheckHook ];
  doInstallCheck = stdenv.buildPlatform.canExecute stdenv.hostPlatform;

  meta = {
    description = "Terminal greeter for zgsld";
    homepage = "https://github.com/AshAmetrine/zgsld-agetty";
    license = lib.licenses.mit;
    mainProgram = if embed-daemon then "zgsld-agetty" else "zgsld-agetty-greeter";
    platforms = lib.platforms.linux;
  };

  passthru = {
    inherit embed-daemon x11Support;
  };
}
