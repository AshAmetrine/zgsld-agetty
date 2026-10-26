{
  lib,
  stdenv,
  zigPackage,
  autoPatchelfHook,
  linux-pam,
  versionCheckHook,
  standalone ? true,
  x11Support ? true,
}:

zigPackage {
  pname = if standalone then "zgsld-agetty" else "zgsld-agetty-greeter";
  version = "0.1.0";

  src = lib.cleanSource ../.;
  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = lib.optional standalone linux-pam;

  zigBuildFlags = [
    "--release=safe"
    "-Dstandalone=${lib.boolToString standalone}"
    "-Dx11=${lib.boolToString x11Support}"
  ];

  nativeInstallCheckInputs = [ versionCheckHook ];
  doInstallCheck = stdenv.buildPlatform.canExecute stdenv.hostPlatform;

  meta = {
    description = "Terminal greeter for zgsld";
    homepage = "https://github.com/AshAmetrine/zgsld-agetty";
    license = lib.licenses.mit;
    mainProgram = if standalone then "zgsld-agetty" else "zgsld-agetty-greeter";
    platforms = lib.platforms.linux;
  };

  passthru = {
    inherit standalone x11Support;
  };
}
